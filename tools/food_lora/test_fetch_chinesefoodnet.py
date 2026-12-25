#!/usr/bin/env python3
"""Tests for fetch_chinesefoodnet.py (no network required)."""

from __future__ import annotations

import http.client
import io
import json
import random
import struct
import sys
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import fetch_chinesefoodnet as fc  # noqa: E402

TINY_JPEG = bytes.fromhex(
    "ffd8ffe000104a46494600010100000100010000ffdb004300"
    + "08" * 64
    + "ffc00011080001000103012200021101031101ffc40014000100000000000000000000000000000000000000"
    + "ffc40014100100000000000000000000000000000000000000"
    + "ffda000c03010002110311003f00d2cf20ffd9"
)


def build_fake_zip(entries: list[tuple[str, bytes]]) -> bytes:
    """Build an in-memory zip using Python's zipfile (with ZIP64 end records)."""

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for name, data in entries:
            zf.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)
    # Append ZIP64 EOCD + locator so parse_zip64_index has a real record to read.
    raw = bytearray(buf.getvalue())
    z64_offset = len(raw)
    # Read EOCD to get the exact CD size/offset/entry count.
    eocd = raw.rfind(b"PK\x05\x06")
    entries_total, cd_size, cd_offset = struct.unpack_from("<HII", raw, eocd + 10)
    z64_body = struct.pack(
        "<QHHIIQQQQ",
        44,
        45,
        45,
        0,
        0,
        entries_total,
        entries_total,
        cd_size,
        cd_offset,
    )
    locator = struct.pack("<IIQI", 0x07064B50, 0, z64_offset, 1)
    raw.extend(b"PK\x06\x06" + z64_body)
    raw.extend(locator)
    raw.extend(buf.getvalue()[eocd : eocd + 22])
    return bytes(raw)


def fake_http_range_from_bytes(data: bytes):
    def _range(_url: str, start: int, end: int, **_kwargs) -> bytes:
        if start < 0:
            start = max(0, len(data) + start)
        if end < 0:
            end = len(data) + end
        if start > end or start >= len(data):
            raise AssertionError(f"bad range {start}-{end} for len {len(data)}")
        return data[start : end + 1]

    return _range


class FetchChineseFoodNetTests(unittest.TestCase):
    def _make_zip(self):
        entries = [
            (f"ChineseFoodNetDataset/home/u/all/{cls:03d}/{i:06d}.jpg", TINY_JPEG)
            for cls, count in ((0, 4), (5, 3), (71, 2))
            for i in range(count)
        ]
        entries.append(("ChineseFoodNetDataset/readme.txt", b"not an image"))
        return entries, build_fake_zip(entries)

    def test_http_range_and_index(self) -> None:
        _, data = self._make_zip()
        fake_range = fake_http_range_from_bytes(data)
        with mock.patch.object(fc, "http_range", side_effect=fake_range):
            with mock.patch.object(fc, "zip_total_size", return_value=len(data)):
                with tempfile.TemporaryDirectory() as tmp:
                    cache = Path(tmp) / "index_cache.json"
                    index = fc.load_or_build_index("http://zip", cache, quiet=True)
                    self.assertEqual(set(index), {"000", "005", "071"})
                    self.assertEqual(len(index["000"]), 4)
                    self.assertTrue(cache.is_file())

                    # Cache hit does not call http_range again.
                    with mock.patch.object(
                        fc, "http_range", side_effect=AssertionError("no net")
                    ):
                        cached = fc.load_or_build_index("http://zip", cache, quiet=True)
                    self.assertEqual(cached, index)

    def test_extract_and_fetch_subset(self) -> None:
        entries, data = self._make_zip()
        with mock.patch.object(fc, "http_range", side_effect=fake_http_range_from_bytes(data)):
            with mock.patch.object(fc, "zip_total_size", return_value=len(data)):
                with tempfile.TemporaryDirectory() as tmp:
                    out_dir = Path(tmp) / "subset"
                    report = fc.fetch_subset(
                        zip_url="http://zip",
                        out_dir=out_dir,
                        per_class=2,
                        classes_arg="0,71",
                        concurrency=2,
                        seed=1,
                        quiet=True,
                    )
                    self.assertEqual(report["classes_selected"], 2)
                    self.assertEqual(report["images_downloaded"], 4)
                    self.assertEqual(report["images_with_hints"], 4)
                    hints = json.loads(
                        (out_dir / "image_hints.json").read_text(encoding="utf-8")
                    )
                    self.assertEqual(len(hints), 4)
                    for rel, zh in hints.items():
                        self.assertTrue((out_dir / "images" / rel).is_file())
                        self.assertIn(zh, ("麻婆豆腐", "宫保鸡丁"))

                    # Second run skips already-downloaded files without errors.
                    report2 = fc.fetch_subset(
                        zip_url="http://zip",
                        out_dir=out_dir,
                        per_class=2,
                        classes_arg="0,71",
                        concurrency=2,
                        seed=1,
                        quiet=True,
                    )
                    self.assertEqual(report2["images_with_hints"], 4)

    def test_rerun_prunes_stale_files_and_hints_all_existing(self) -> None:
        entries, data = self._make_zip()
        with mock.patch.object(fc, "http_range", side_effect=fake_http_range_from_bytes(data)):
            with mock.patch.object(fc, "zip_total_size", return_value=len(data)):
                with tempfile.TemporaryDirectory() as tmp:
                    out_dir = Path(tmp) / "subset"
                    common = dict(
                        zip_url="http://zip",
                        out_dir=out_dir,
                        concurrency=2,
                        seed=1,
                        quiet=True,
                    )
                    fc.fetch_subset(per_class=3, classes_arg="0,71", **common)
                    self.assertEqual(len(list((out_dir / "images" / "000").glob("*.jpg"))), 3)
                    self.assertEqual(len(list((out_dir / "images" / "071").glob("*.jpg"))), 2)

                    # Re-run only class 000 with a smaller plan: stale files in
                    # 000 are pruned, 071 stays untouched, and every remaining
                    # file (including 071) still has a hint.
                    report = fc.fetch_subset(per_class=1, classes_arg="0", **common)
                    self.assertEqual(report["images_removed"], 2)
                    self.assertEqual(len(list((out_dir / "images" / "000").glob("*.jpg"))), 1)
                    self.assertEqual(len(list((out_dir / "images" / "071").glob("*.jpg"))), 2)
                    hints = json.loads(
                        (out_dir / "image_hints.json").read_text(encoding="utf-8")
                    )
                    self.assertEqual(len(hints), 3)
                    self.assertEqual(sum(1 for rel in hints if rel.startswith("071/")), 2)
                    for rel in hints:
                        self.assertTrue((out_dir / "images" / rel).is_file())

    def test_http_200_response_is_rejected_without_reading_body(self) -> None:
        class FakeResponse:
            def __init__(self, status: int, headers: dict[str, str] | None = None):
                self.status = status
                self.headers = headers or {}

            def read(self, *_args) -> bytes:
                raise AssertionError("full body must not be read on HTTP 200")

            def close(self) -> None:
                pass

            def __enter__(self):
                return self

            def __exit__(self, *_exc) -> None:
                self.close()

        with mock.patch.object(
            fc.urllib.request, "urlopen", return_value=FakeResponse(200)
        ):
            with self.assertRaises(fc.FetchError):
                fc.http_range("http://zip", 0, 10, retries=0)
            with self.assertRaises(fc.FetchError):
                fc.zip_total_size("http://zip")

        # 206 without a usable Content-Range is rejected as well.
        with mock.patch.object(
            fc.urllib.request,
            "urlopen",
            return_value=FakeResponse(206, {"Content-Range": "bytes 0-0/"}),
        ):
            with self.assertRaises(fc.FetchError):
                fc.zip_total_size("http://zip")

    def test_index_cache_invalidated_when_archive_size_changes(self) -> None:
        _, data = self._make_zip()
        fake_range = fake_http_range_from_bytes(data)
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "index_cache.json"
            with (
                mock.patch.object(fc, "http_range", side_effect=fake_range),
                mock.patch.object(fc, "zip_total_size", return_value=len(data)),
            ):
                fc.load_or_build_index("http://zip", cache, quiet=True)
            raw = json.loads(cache.read_text(encoding="utf-8"))
            self.assertEqual(raw["zip_size"], len(data))
            raw["zip_size"] = len(data) + 1
            cache.write_text(json.dumps(raw), encoding="utf-8")
            with (
                mock.patch.object(fc, "http_range", side_effect=fake_range) as hr,
                mock.patch.object(fc, "zip_total_size", return_value=len(data)),
            ):
                rebuilt = fc.load_or_build_index("http://zip", cache, quiet=True)
                self.assertGreater(hr.call_count, 0)
            self.assertEqual(len(rebuilt["000"]), 4)

    def test_parse_zip64_validates_cd_length_and_entry_count(self) -> None:
        _, data = self._make_zip()
        z64 = data.rfind(fc.EOCD64_SIG)
        (
            _,
            _,
            _,
            _,
            _,
            _,
            entries_total,
            cd_size,
            cd_offset,
        ) = struct.unpack_from("<QHHIIQQQQ", data, z64 + 4)
        cd = data[cd_offset : cd_offset + cd_size]
        self.assertGreater(entries_total, 0)
        with self.assertRaises(fc.FetchError):
            fc.parse_zip64_index(data, lambda s, e: cd[:-10])
        with self.assertRaises(fc.FetchError):
            fc.parse_zip64_index(data, lambda s, e: b"XXXX" + cd[4:])
        with self.assertRaises(fc.FetchError):
            fc.parse_zip64_index(data, lambda s, e: b"")

    def test_http_range_validates_content_range_and_length(self) -> None:
        class FakeResponse:
            def __init__(self, status: int, headers=None, body: bytes = b""):
                self.status = status
                self.headers = headers or {}
                self._body = body

            def read(self, amt: int = -1) -> bytes:
                return self._body if amt is None or amt < 0 else self._body[:amt]

            def close(self) -> None:
                pass

            def __enter__(self):
                return self

            def __exit__(self, *_exc) -> None:
                self.close()

        good = FakeResponse(206, {"Content-Range": "bytes 10-14/100"}, b"hello")
        with mock.patch.object(fc.urllib.request, "urlopen", return_value=good):
            self.assertEqual(fc.http_range("http://zip", 10, 14, retries=0), b"hello")

        wrong_start = FakeResponse(
            206, {"Content-Range": "bytes 0-4/100"}, b"hello"
        )
        with mock.patch.object(fc.urllib.request, "urlopen", return_value=wrong_start):
            with self.assertRaises(fc.FetchError):
                fc.http_range("http://zip", 10, 14, retries=0)

        short = FakeResponse(206, {"Content-Range": "bytes 10-14/100"}, b"hel")
        with mock.patch.object(fc.urllib.request, "urlopen", return_value=short):
            with self.assertRaises(fc.FetchError):
                fc.http_range("http://zip", 10, 14, retries=0)

        # A server clamping the end at EOF is fine when Content-Range says so.
        clamped = FakeResponse(206, {"Content-Range": "bytes 96-99/100"}, b"abcd")
        with mock.patch.object(fc.urllib.request, "urlopen", return_value=clamped):
            self.assertEqual(fc.http_range("http://zip", 96, 120, retries=0), b"abcd")

        # IncompleteRead must be retried, then wrapped as FetchError.
        with (
            mock.patch.object(
                fc.urllib.request,
                "urlopen",
                side_effect=http.client.IncompleteRead(b"x"),
            ) as opener,
            mock.patch.object(fc.time, "sleep"),
        ):
            with self.assertRaises(fc.FetchError):
                fc.http_range("http://zip", 0, 9, retries=1)
            self.assertEqual(opener.call_count, 2)

    def test_zero_byte_existing_image_is_redownloaded(self) -> None:
        _, data = self._make_zip()
        with (
            mock.patch.object(fc, "http_range", side_effect=fake_http_range_from_bytes(data)),
            mock.patch.object(fc, "zip_total_size", return_value=len(data)),
        ):
            with tempfile.TemporaryDirectory() as tmp:
                out_dir = Path(tmp) / "subset"
                common = dict(
                    zip_url="http://zip",
                    out_dir=out_dir,
                    per_class=2,
                    classes_arg="0",
                    concurrency=1,
                    seed=1,
                    quiet=True,
                )
                fc.fetch_subset(**common)
                victim = sorted((out_dir / "images" / "000").glob("*.jpg"))[0]
                victim.write_bytes(b"")
                report = fc.fetch_subset(**common)
                self.assertEqual(report["images_downloaded"], 1)
                self.assertTrue(fc.is_valid_jpeg_file(victim))
                self.assertEqual(
                    len(list((out_dir / "images" / "000").glob("*.jpg"))), 2
                )

    def test_batch_span_bounded_by_real_byte_distance(self) -> None:
        filler = random.Random(3).randbytes(600_000)
        entries = [
            ("all/000/a.jpg", TINY_JPEG),
            ("all/000/b.jpg", TINY_JPEG),
            ("all/000/filler.bin", filler),
            ("all/000/c.jpg", TINY_JPEG),
        ]
        data = build_fake_zip(entries)
        ranges: list[tuple[int, int]] = []
        base = fake_http_range_from_bytes(data)

        def recording_range(_url: str, start: int, end: int, **kwargs) -> bytes:
            ranges.append((start, end))
            return base(_url, start, end, **kwargs)

        with (
            mock.patch.object(fc, "http_range", side_effect=recording_range),
            mock.patch.object(fc, "zip_total_size", return_value=len(data)),
            mock.patch.object(fc, "DEFAULT_PER_CLASS_BATCH_BYTES", 300_000),
        ):
            with tempfile.TemporaryDirectory() as tmp:
                report = fc.fetch_subset(
                    zip_url="http://zip",
                    out_dir=Path(tmp),
                    per_class=3,
                    classes_arg="0",
                    concurrency=1,
                    seed=1,
                    quiet=True,
                )
                self.assertEqual(report["images_downloaded"], 3)
        spans = [end - start + 1 for start, end in ranges]
        self.assertGreaterEqual(len(spans), 2)
        self.assertTrue(all(span <= 300_000 for span in spans), spans)

    def test_select_seed_matched_and_classes_table(self) -> None:
        table = fc.load_classes_table(
            Path(__file__).resolve().parent / "chinesefoodnet_classes.json"
        )
        self.assertEqual(len(table), 208)
        self.assertEqual(table["071"]["zh"], "宫保鸡丁")
        self.assertEqual(
            fc.select_class_ids(table, table.keys(), classes_arg="5, 0,71,71"),
            ["000", "005", "071"],
        )
        matched = fc.select_class_ids(
            table,
            table.keys(),
            only_seed_matched=True,
        )
        self.assertGreater(len(matched), 40)
        self.assertIn("071", matched)  # 宫保鸡丁
        self.assertIn("000", matched)  # 麻婆豆腐
        with self.assertRaises(fc.FetchError):
            fc.select_class_ids(table, table.keys(), classes_arg="999")

    def test_extract_from_span_skips_corrupt(self) -> None:
        data = fc.zlib.compress(b"not jpeg", 6)
        raw_deflate = zlib.compressobj(6, zlib.DEFLATED, -15)
        comp = raw_deflate.compress(b"\xff\xd8fake") + raw_deflate.flush()
        name = "x/all/000/000001.jpg"
        # local header (30 bytes) + name + data
        local = b"PK\x03\x04" + struct.pack(
            "<HHHHHIIIHH",
            20,
            0,
            8,
            0,
            0,
            0,
            len(comp),
            len(comp) + 10,
            len(name.encode()),
            0,
        ) + name.encode() + comp
        got = fc.extract_from_span(
            local, 0, [(name, 8, len(comp), len(comp) + 10, 0)]
        )
        self.assertEqual(got[name], b"\xff\xd8fake")
        self.assertEqual(
            fc.extract_from_span(b"bad header" + b"\x00" * 60, 0, [(name, 8, len(comp), 100, 0)]),
            {},
        )


if __name__ == "__main__":
    unittest.main()
