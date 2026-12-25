#!/usr/bin/env python3
"""Fetch a subset of ChineseFoodNet from Kaggle WITHOUT downloading the 19.4 GB zip.

Kaggle's public dataset download endpoint answers HTTP ``206 Partial Content``
requests on the underlying zip. This script reads only the trailing ZIP64
central directory (~28 MB once, then cached locally) to learn exact byte offsets
of all 185,628 images, then fetches just the byte ranges belonging to the
classes and image counts you ask for. No Kaggle account or ``kaggle.json`` is
required for this public dataset (override ``--zip-url`` for mirrors).

The class id (``000``..``207``) -> Chinese name table ships in
``chinesefoodnet_classes.json`` (from ChineseFoodNet's ``class_names.xlsx``).
Note that ChineseFoodNet is a *category* dataset and contains label noise and
mostly single-dish photos; passing the generated ``image_hints.json`` to
``auto_label.py --image-hints`` lets the teacher verify each photo visually.

Outputs in ``--out-dir``:
* ``images/NNN/xxxxxx.jpg`` -- downloaded original JPEG files
* ``image_hints.json``      -- ``{relative_path: zh_class_name}`` for auto_label
* ``fetch_report.json``     -- per-class counts, errors, source class names
* ``index_cache.json``      -- cached ZIP64 central directory index (reusable)

Re-running against the same ``--out-dir`` keeps the selected class folders in
sync with the current plan: existing planned files are skipped, while stale
files from an older plan (e.g. after changing ``--per-class``) are removed so
they cannot leak into labeling. Class folders not selected in this run are
left untouched and still receive hints in ``image_hints.json``.

Examples::

    # 59 classes that match seed_foods.json, 20 images each (about 1180 images)
    python tools/food_lora/fetch_chinesefoodnet.py \
        --out-dir build/cfn_subset --only-seed-matched --per-class 20

    # Specific classes: 15 images each
    python tools/food_lora/fetch_chinesefoodnet.py \
        --out-dir build/cfn_subset --classes 0,5,71,77,97 --per-class 15

Only the Python standard library is used.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import http.client
import io
import json
import random
import re
import struct
import sys
import time
import urllib.error
import urllib.request
import zlib
from collections import Counter
from pathlib import Path
from typing import Any, Iterable, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))

import auto_label as al  # noqa: E402
import build_dataset as bd  # noqa: E402

DEFAULT_ZIP_URL = (
    "https://www.kaggle.com/api/v1/datasets/download/yihfeng/chinesefoodnet"
)
USER_AGENT = "qingka-food-labeler/1.0"
EOCD64_SIG = b"PK\x06\x06"
CDIR_SIG = b"PK\x01\x02"
LHDR_SIG = b"PK\x03\x04"
DEFAULT_PER_CLASS_BATCH_BYTES = 24 * 1024 * 1024  # 24 MiB per contiguous Range


class FetchError(RuntimeError):
    """Raised when zip indexing or byte-range downloads fail."""


MIN_JPEG_BYTES = 64


def is_valid_jpeg_file(path: Path) -> bool:
    """Cheap integrity check: non-trivial size plus SOI/EOI markers."""

    try:
        size = path.stat().st_size
        if size < MIN_JPEG_BYTES:
            return False
        with open(path, "rb") as handle:
            head = handle.read(2)
            handle.seek(-8, 2)
            tail = handle.read()
    except OSError:
        return False
    return head == b"\xff\xd8" and tail.rstrip(b"\x00").endswith(b"\xff\xd9")


def atomic_write_bytes(path: Path, data: bytes) -> None:
    """Write via a sibling .part file so a crash never leaves a half JPEG."""

    tmp = path.with_name(path.name + ".part")
    tmp.write_bytes(data)
    tmp.replace(path)


def _read_range_body(resp, start: int, end: int) -> bytes:
    """Validate a 206 response and read at most the requested byte count."""

    content_range = (resp.headers.get("Content-Range") or "").strip()
    expected = end - start + 1
    if content_range:
        match = re.match(r"bytes (\d+)-(\d+)/(\d+|\*)", content_range)
        if not match:
            raise FetchError(f"无法解析 Content-Range: {content_range}")
        actual_start = int(match.group(1))
        actual_end = int(match.group(2))
        total_raw = match.group(3)
        clamped_at_eof = (
            total_raw != "*"
            and actual_start == start
            and actual_end < end
            and actual_end + 1 == int(total_raw)
        )
        if (
            actual_start != start
            or actual_end > end
            or (actual_end < end and not clamped_at_eof)
        ):
            raise FetchError(
                f"Range 响应区间不符（期望 {start}-{end}，收到 {content_range}）"
            )
        expected = actual_end - actual_start + 1
    body = resp.read(expected + 1)
    if len(body) != expected:
        raise FetchError(
            f"Range 响应长度不符（期望 {expected} 字节，实际 {len(body)} 字节）"
        )
    return body


def http_range(
    zip_url: str,
    start: int,
    end: int,
    *,
    retries: int = 4,
    timeout: float = 180.0,
    user_agent: str = USER_AGENT,
) -> bytes:
    """GET ``bytes=start-end`` inclusive; requires the server to answer 206."""

    if start < 0 or end < start:
        raise ValueError(f"非法的字节区间: {start}-{end}")
    last_error = ""
    for attempt in range(max(0, retries) + 1):
        try:
            req = urllib.request.Request(
                zip_url,
                headers={"Range": f"bytes={start}-{end}", "User-Agent": user_agent},
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                if resp.status == 206:
                    return _read_range_body(resp, start, end)
                # Never read the body here: a server ignoring Range would send
                # the whole 19 GB archive on an HTTP 200 response.
                last_error = f"服务器未按 Range 返回（HTTP {resp.status}，可能开启了整包下载）"
        except urllib.error.HTTPError as exc:
            last_error = f"HTTP {exc.code}"
            try:
                exc.close()
            except Exception:  # noqa: BLE001
                pass
        except FetchError as exc:
            last_error = str(exc)
        except (
            urllib.error.URLError,
            TimeoutError,
            OSError,
            http.client.HTTPException,
        ) as exc:
            last_error = f"请求失败: {exc}"
        if attempt < retries:
            time.sleep(min(2.0 * (2**attempt), 20.0))
    raise FetchError(f"Range {start}-{end} 获取失败: {last_error}")


def zip_total_size(
    zip_url: str, *, timeout: float = 60.0, user_agent: str = USER_AGENT
) -> int:
    req = urllib.request.Request(
        zip_url,
        headers={"Range": "bytes=0-0", "User-Agent": user_agent},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        status = resp.status
        content_range = resp.headers.get("Content-Range") or ""
        if status != 206 or "/" not in content_range:
            # Do not call resp.read(): an HTTP 200 body is the full archive.
            raise FetchError(
                f"下载端点不支持 Range（HTTP {status}）: {zip_url}"
            )
        try:
            return int(content_range.rsplit("/", 1)[1])
        except ValueError as exc:
            raise FetchError(f"无法解析 Content-Range: {content_range}") from exc


def parse_zip64_index(
    tail: bytes, cd_reader
) -> dict[str, list[tuple[str, int, int, int, int]]]:
    """Extract ``{class_id: [(name, method, csize, usize, local_header_offset)]}``."""

    z64 = tail.rfind(EOCD64_SIG)
    if z64 < 0 or z64 + 56 > len(tail):
        raise FetchError("未找到 ZIP64 EOCD 记录（不是预期的 zip64 包）")
    (_, _, _, _, _, _, entries_total, cd_size, cd_offset) = struct.unpack_from(
        "<QHHIIQQQQ", tail, z64 + 4
    )
    if cd_size > 512 * 1024 * 1024:
        raise FetchError(f"中央目录异常过大: {cd_size} 字节")
    if entries_total <= 0:
        raise FetchError("ZIP64 记录显示条目数为 0，包结构不符合预期")
    cd = cd_reader(cd_offset, cd_offset + cd_size - 1)
    if len(cd) != cd_size:
        raise FetchError(
            f"中央目录长度不符（期望 {cd_size} 字节，实际 {len(cd)} 字节）"
        )

    classes: dict[str, list[tuple[str, int, int, int, int]]] = {}
    pos = 0
    count = 0
    while pos + 46 <= len(cd) and cd[pos : pos + 4] == CDIR_SIG:
        method = struct.unpack_from("<H", cd, pos + 10)[0]
        csize = struct.unpack_from("<I", cd, pos + 20)[0]
        usize = struct.unpack_from("<I", cd, pos + 24)[0]
        nlen = struct.unpack_from("<H", cd, pos + 28)[0]
        elen = struct.unpack_from("<H", cd, pos + 30)[0]
        clen = struct.unpack_from("<H", cd, pos + 32)[0]
        lho = struct.unpack_from("<I", cd, pos + 42)[0]
        name = cd[pos + 46 : pos + 46 + nlen].decode("utf-8")
        extra = cd[pos + 46 + nlen : pos + 46 + nlen + elen]
        if (
            usize == 0xFFFFFFFF
            or csize == 0xFFFFFFFF
            or lho == 0xFFFFFFFF
        ):
            p = 0
            while p + 4 <= len(extra):
                tag, dsz = struct.unpack_from("<HH", extra, p)
                body = extra[p + 4 : p + 4 + dsz]
                if tag == 0x0001:
                    q = 0
                    if usize == 0xFFFFFFFF:
                        usize = struct.unpack_from("<Q", body, q)[0]
                        q += 8
                    if csize == 0xFFFFFFFF:
                        csize = struct.unpack_from("<Q", body, q)[0]
                        q += 8
                    if lho == 0xFFFFFFFF:
                        lho = struct.unpack_from("<Q", body, q)[0]
                        q += 8
                    break
                p += 4 + dsz
        count += 1
        if name.lower().endswith((".jpg", ".jpeg")):
            parts = name.split("/")
            class_id = parts[-2]
            classes.setdefault(class_id, []).append(
                (name, method, csize, usize, lho)
            )
        pos += 46 + nlen + elen + clen

    if count != entries_total:
        raise FetchError(
            f"中央目录条目数不符（期望 {entries_total}，解析到 {count}；可能被截断）"
        )
    for key in classes:
        classes[key].sort(key=lambda item: (item[4], item[0]))
    if not classes:
        raise FetchError("中央目录中未找到 jpg 图片，包结构不符合预期")
    return classes


def load_or_build_index(
    zip_url: str,
    cache_path: Path | None,
    *,
    quiet: bool = False,
) -> dict[str, list[tuple[str, int, int, int, int]]]:
    total = zip_total_size(zip_url)
    if cache_path is not None and cache_path.is_file():
        try:
            raw = json.loads(cache_path.read_text(encoding="utf-8"))
            if (
                isinstance(raw, dict)
                and raw.get("source_url") == zip_url
                and raw.get("zip_size") == total
            ):
                cached = {
                    str(k): [tuple(e) for e in v]
                    for k, v in (raw.get("classes") or {}).items()
                }
                if cached:
                    return cached
        except (OSError, ValueError, TypeError):
            pass

    tail_size = min(total, 256 * 1024)
    tail = http_range(zip_url, total - tail_size, total - 1)
    if not quiet:
        print(f"读取中央目录索引（包总大小 {total / 1e9:.2f} GB）...", flush=True)
    classes = parse_zip64_index(
        tail, lambda s, e: http_range(zip_url, s, e)
    )
    if cache_path is not None:
        cache_path.parent.mkdir(parents=True, exist_ok=True)
        cache_path.write_text(
            json.dumps(
                {"source_url": zip_url, "zip_size": total, "classes": classes},
                ensure_ascii=False,
            ),
            encoding="utf-8",
        )
    if not quiet:
        print(
            f"索引完成：{len(classes)} 个类别，共 "
            f"{sum(len(v) for v in classes.values())} 张图",
            flush=True,
        )
    return classes


def extract_from_span(
    span: bytes,
    span_start: int,
    items: Sequence[tuple[str, int, int, int, int]],
) -> dict[str, bytes]:
    """Pull individual JPEG members out of one contiguous byte span."""

    result: dict[str, bytes] = {}
    for name, method, csize, _usize, lho in items:
        off = lho - span_start
        if off < 0 or off + 30 > len(span):
            continue
        if span[off : off + 4] != LHDR_SIG:
            continue
        local_method = struct.unpack_from("<H", span, off + 8)[0]
        local_csize = struct.unpack_from("<I", span, off + 18)[0]
        nlen, elen = struct.unpack_from("<HH", span, off + 26)
        data_start = off + 30 + nlen + elen
        use_csize = csize or local_csize
        data = span[data_start : data_start + use_csize]
        if len(data) != use_csize or use_csize == 0:
            continue
        try:
            raw = zlib.decompress(data, -15) if (local_method or method) == 8 else data
        except zlib.error:
            continue
        if raw[:2] != b"\xff\xd8":
            continue
        result[name] = raw
    return result


def load_classes_table(path: Path) -> dict[str, dict[str, Any]]:
    rows = json.loads(Path(path).read_text(encoding="utf-8"))
    return {
        f"{int(row['id']):03d}": {
            "id": int(row["id"]),
            "zh": str(row["zh"]),
            "en": str(row.get("en") or ""),
        }
        for row in rows
    }


def select_class_ids(
    table: dict[str, dict[str, Any]],
    available_ids: Iterable[str],
    *,
    classes_arg: str = "",
    only_seed_matched: bool = False,
    seed_foods_path: Path | None = None,
) -> list[str]:
    available = set(available_ids)
    if classes_arg.strip():
        picked = []
        for token in classes_arg.split(","):
            token = token.strip()
            if not token:
                continue
            key = f"{int(token):03d}"
            if key not in table:
                raise FetchError(f"类别 {token} 不在 0-207 范围内")
            if key in available:
                picked.append(key)
        return sorted(dict.fromkeys(picked))

    keys = sorted(k for k in available if k in table)
    if only_seed_matched:
        repo_root = Path(__file__).resolve().parents[2]
        seed_path = seed_foods_path or repo_root / "assets" / "seed_foods.json"
        foods, _ = bd.load_foods(seed_path)
        seed_names = {food.name for food in foods}
        alias_map, _ = al.build_alias_map(foods, {})
        keys = [
            k
            for k in keys
            if alias_map.get(table[k]["zh"], table[k]["zh"]) in seed_names
        ]
    return keys


def fetch_subset(
    *,
    zip_url: str,
    out_dir: Path,
    per_class: int = 20,
    classes_arg: str = "",
    only_seed_matched: bool = False,
    classes_json: Path | None = None,
    seed_foods_path: Path | None = None,
    concurrency: int = 4,
    seed: int = 2026,
    skip_existing: bool = True,
    quiet: bool = False,
) -> dict[str, Any]:
    out_dir = Path(out_dir)
    images_dir = out_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)
    if per_class < 1:
        raise FetchError("--per-class 必须 >= 1")

    table = load_classes_table(
        classes_json
        or Path(__file__).resolve().parent / "chinesefoodnet_classes.json"
    )
    index = load_or_build_index(
        zip_url, out_dir / "index_cache.json", quiet=quiet
    )
    class_ids = select_class_ids(
        table,
        index.keys(),
        classes_arg=classes_arg,
        only_seed_matched=only_seed_matched,
        seed_foods_path=seed_foods_path,
    )
    if not class_ids:
        raise FetchError("没有匹配到任何可下载的类别")

    rng = random.Random(seed)
    planned: dict[str, list[tuple[str, int, int, int, int]]] = {}
    for cid in class_ids:
        entries = index[cid]
        if per_class >= len(entries):
            chosen = list(entries)
        else:
            # Sample from a few tight windows so the chosen entries stay close
            # in zip byte order (merges into 1-2 HTTP Range calls per class).
            window = min(len(entries), max(per_class * 3, 30))
            chosen_set: dict[str, tuple[str, int, int, int, int]] = {}
            tries = 0
            while len(chosen_set) < per_class and tries < 50:
                tries += 1
                start_idx = rng.randrange(0, len(entries) - window + 1)
                sub = entries[start_idx : start_idx + window]
                for entry in rng.sample(sub, min(per_class - len(chosen_set), len(sub))):
                    chosen_set[entry[0]] = entry
            chosen = list(chosen_set.values())
        # Sort by byte offset so contiguous batching is efficient.
        chosen.sort(key=lambda e: e[4])
        planned[cid] = chosen

    def fetch_class(cid: str) -> tuple[str, int, list[str], int]:
        items = planned[cid]
        dest_dir = images_dir / cid
        dest_dir.mkdir(parents=True, exist_ok=True)
        written = 0
        removed = 0
        errors: list[str] = []

        # Group nearby offsets into spans whose real byte distance stays under
        # the cap (member sizes alone don't bound the gap between offsets).
        batches: list[list[tuple[str, int, int, int, int]]] = []
        current: list[tuple[str, int, int, int, int]] = []
        for entry in items:
            rel_local = f"{cid}/{entry[0].split('/')[-1]}"
            if skip_existing and is_valid_jpeg_file(images_dir / rel_local):
                continue
            span_end = entry[4] + entry[2] + 4096
            if current and span_end - current[0][4] > DEFAULT_PER_CLASS_BATCH_BYTES:
                batches.append(current)
                current = []
            current.append(entry)
        if current:
            batches.append(current)

        for batch in batches:
            # Pull generous trailing slack for local-header extra fields; we
            # slice each member by its real header length inside extract_from_span.
            start = batch[0][4]
            end = batch[-1][4] + batch[-1][2] + 4096 - 1
            try:
                span = http_range(zip_url, start, end)
                extracted = extract_from_span(span, start, batch)
            except (FetchError, OSError, http.client.HTTPException) as exc:
                extracted = {}
                errors.append(f"批次下载失败: {exc}")
            for entry in batch:
                name = entry[0]
                rel_local = f"{cid}/{name.split('/')[-1]}"
                target = images_dir / rel_local
                if name in extracted:
                    atomic_write_bytes(target, extracted[name])
                    written += 1
                elif skip_existing and is_valid_jpeg_file(target):
                    written += 1
                else:
                    errors.append(f"缺失成员: {rel_local}")
                    if target.is_file() and not is_valid_jpeg_file(target):
                        try:
                            target.unlink()
                        except OSError:
                            pass
        # Keep the selected class directory in sync with this run's plan:
        # stale files from an older sampling plan (e.g. PER_CLASS=4 -> 10)
        # would otherwise be picked up by auto_label without matching hints.
        planned_names = {entry[0].split("/")[-1] for entry in items}
        for stale in dest_dir.iterdir():
            if not stale.is_file():
                continue
            if stale.suffix == ".part":
                try:
                    stale.unlink()
                except OSError:
                    pass
                continue
            if stale.suffix.lower() != ".jpg" or stale.name in planned_names:
                continue
            try:
                stale.unlink()
                removed += 1
            except OSError as exc:
                errors.append(f"清理旧图失败 {stale.name}: {exc}")
        return cid, written, errors, removed

    results: dict[str, Any] = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=concurrency) as pool:
        futures = {pool.submit(fetch_class, cid): cid for cid in class_ids}
        done = 0
        for future in concurrent.futures.as_completed(futures):
            cid = futures[future]
            try:
                cid, written, errors, removed = future.result()
            except Exception as exc:  # noqa: BLE001
                written, errors, removed = 0, [str(exc)], 0
            results[cid] = {
                "zh": table[cid]["zh"],
                "en": table[cid]["en"],
                "written": written,
                "removed_stale": removed,
                "requested": len(planned[cid]),
                "errors": errors[:5],
            }
            done += 1
            if not quiet:
                note = f"（{len(errors)} 个失败）" if errors else ""
                removed_note = f"，清理旧图 {removed} 张" if removed else ""
                print(
                    f"[{done}/{len(class_ids)}] {cid} {table[cid]['zh']}: "
                    f"{written} 张{removed_note}{note}",
                    flush=True,
                )

    # Hints cover every JPEG left under images/ (including classes that were
    # not selected in this run), so auto_label never labels an unhinted image.
    final_hints: dict[str, str] = {}
    for cid_dir in sorted(p for p in images_dir.iterdir() if p.is_dir()):
        cid = cid_dir.name
        if cid not in table:
            continue
        for img in sorted(cid_dir.glob("*.jpg")):
            if is_valid_jpeg_file(img):
                final_hints[f"{cid}/{img.name}"] = table[cid]["zh"]
    (out_dir / "image_hints.json").write_text(
        json.dumps(final_hints, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    total_bytes = sum(
        p.stat().st_size for p in images_dir.rglob("*.jpg") if p.is_file()
    )
    report = {
        "zip_url": zip_url,
        "classes_selected": len(class_ids),
        "images_downloaded": sum(r["written"] for r in results.values()),
        "images_removed": sum(r["removed_stale"] for r in results.values()),
        "images_with_hints": len(final_hints),
        "disk_bytes": total_bytes,
        "per_class": results,
    }
    (out_dir / "fetch_report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return report


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    repo_root = Path(__file__).resolve().parents[2]
    p = argparse.ArgumentParser(
        description="免 Kaggle 账号按类别从 ChineseFoodNet 抽取子集图片（HTTP Range）。",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    p.add_argument("--out-dir", type=Path, required=True, help="输出目录（图片在 images/ 下）")
    p.add_argument("--per-class", type=int, default=20, help="每个类别随机抽取张数（默认 20）")
    p.add_argument(
        "--classes",
        default="",
        help="指定类别编号（0-207），逗号分隔，例如 0,5,71,77；默认全部 208 类",
    )
    p.add_argument(
        "--only-seed-matched",
        action="store_true",
        help="只抽取能命中本地 seed_foods.json（含别名）的类别（当前 59 个）",
    )
    p.add_argument("--zip-url", default=DEFAULT_ZIP_URL, help="Kaggle 数据集 zip 下载地址")
    p.add_argument("--seed-foods", type=Path, default=repo_root / "assets" / "seed_foods.json")
    p.add_argument("--classes-json", type=Path, default=None, help="208 类名称表 JSON")
    p.add_argument("--concurrency", type=int, default=4, help="并发下载类别数（默认 4）")
    p.add_argument("--seed", type=int, default=2026, help="抽样随机种子")
    p.add_argument(
        "--no-skip-existing",
        action="store_true",
        help="重新下载已存在的图片（默认跳过；所选类别里不在本次抽样计划的旧图始终会被清理）",
    )
    p.add_argument("--quiet", action="store_true", help="不打印进度")
    return p.parse_args(argv)


def main(argv: Sequence[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        report = fetch_subset(
            zip_url=args.zip_url,
            out_dir=args.out_dir,
            per_class=args.per_class,
            classes_arg=args.classes,
            only_seed_matched=args.only_seed_matched,
            classes_json=args.classes_json,
            seed_foods_path=args.seed_foods,
            concurrency=args.concurrency,
            seed=args.seed,
            skip_existing=not args.no_skip_existing,
            quiet=args.quiet,
        )
    except (
        FetchError,
        bd.DatasetError,
        OSError,
        ValueError,
        http.client.HTTPException,
    ) as exc:
        print(f"下载失败: {exc}", file=sys.stderr)
        return 1
    removed = report.get("images_removed", 0)
    removed_note = f"，清理旧图 {removed} 张" if removed else ""
    print(
        f"完成：{report['classes_selected']} 个类别，"
        f"{report['images_downloaded']} 张图{removed_note}"
        f"（占用 {report['disk_bytes'] / 1e6:.1f} MB）-> {args.out_dir / 'images'}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
