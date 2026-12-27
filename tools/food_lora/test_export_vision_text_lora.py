#!/usr/bin/env python3
"""Tests for export_vision_text_lora.py (run: python -m unittest discover -s tools/food_lora)."""

from __future__ import annotations

import json
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import export_vision_text_lora as ev  # noqa: E402

LANG_A = "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight"
LANG_B = "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight"
VIS_A = "base_model.model.model.visual.blocks.0.attn.qkv.lora_A.weight"
VIS_B = "base_model.model.model.visual.blocks.0.attn.qkv.lora_B.weight"


def make_safetensors(tensors: dict[str, bytes], metadata: dict | None = None) -> bytes:
    header: dict = {}
    if metadata:
        header["__metadata__"] = metadata
    offset = 0
    for name in sorted(tensors):
        raw = tensors[name]
        header[name] = {
            "dtype": "F16",
            "shape": [1, max(1, len(raw) // 2)],
            "data_offsets": [offset, offset + len(raw)],
        }
        offset += len(raw)
    header_bytes = json.dumps(header, separators=(",", ":")).encode("utf-8")
    header_bytes += b" " * ((-len(header_bytes)) % 8)
    body = b"".join(tensors[name] for name in sorted(tensors))
    return struct.pack("<Q", len(header_bytes)) + header_bytes + body


def write_fake_converter(llama_dir: Path, *, tensor_count=2, kv_count=8) -> None:
    script = llama_dir / "convert_lora_to_gguf.py"
    script.write_text(
        "import argparse, struct\n"
        "p = argparse.ArgumentParser()\n"
        "p.add_argument('adapter_dir')\n"
        "p.add_argument('--base')\n"
        "p.add_argument('--outfile')\n"
        "p.add_argument('--outtype')\n"
        "a = p.parse_args()\n"
        f"open(a.outfile, 'wb').write(b'GGUF' + struct.pack('<IQQ', 3, {tensor_count}, {kv_count}))\n",
        encoding="utf-8",
    )


class TensorFilterTests(unittest.TestCase):
    def test_language_tensor_detection(self) -> None:
        self.assertTrue(ev.is_language_tensor(LANG_A))
        self.assertTrue(ev.is_language_tensor(LANG_B))
        self.assertTrue(ev.is_language_tensor("language_model.layers.0.mlp.lora_A.weight"))
        self.assertFalse(ev.is_language_tensor(VIS_A))
        self.assertFalse(ev.is_language_tensor(VIS_B))
        self.assertFalse(ev.is_language_tensor("base_model.model.lm_head.lora_A.weight"))
        self.assertFalse(ev.is_language_tensor(""))
        self.assertFalse(
            ev.is_language_tensor(
                "base_model.model.model.vision_tower.layers.0.lora_A.weight"
            )
        )

    def test_filter_keeps_language_payloads_bit_for_bit(self) -> None:
        lang_a = b"\x01\x02\x03\x04"
        lang_b = b"\x05\x06\x07\x08"
        source = make_safetensors(
            {
                LANG_A: lang_a,
                LANG_B: lang_b,
                VIS_A: b"\xaa\xbb\xcc\xdd",
                VIS_B: b"\xee\xff\x11\x22",
            },
            metadata={"format": "pt", "base_model": "unsloth/test"},
        )

        filtered, kept, skipped = ev.filter_safetensors_bytes(
            source, ev.is_language_tensor
        )

        self.assertEqual(kept, sorted([LANG_A, LANG_B]))
        self.assertEqual(skipped, sorted([VIS_A, VIS_B]))
        header, data_start = ev.read_safetensors_header(filtered)
        self.assertEqual(header["__metadata__"]["format"], "pt")
        self.assertEqual(
            header["__metadata__"]["base_model"], "unsloth/test"
        )
        self.assertNotIn(VIS_A, header)
        self.assertNotIn(VIS_B, header)
        self.assertEqual(header[LANG_A]["data_offsets"], [0, 4])
        self.assertEqual(header[LANG_B]["data_offsets"], [4, 8])
        self.assertEqual(filtered[data_start:], lang_a + lang_b)

    def test_rejects_malformed_safetensors(self) -> None:
        with self.assertRaises(ValueError):
            ev.read_safetensors_header(b"\x00\x00")
        with self.assertRaises(ValueError):
            ev.read_safetensors_header(struct.pack("<Q", 100) + b"{}")
        bad_json = struct.pack("<Q", 2) + b"[]"
        with self.assertRaises(ValueError):
            ev.read_safetensors_header(bad_json)
        bad_offsets = make_safetensors({LANG_A: b"1234"})
        # Patch the header offsets past the payload end.
        header, data_start = ev.read_safetensors_header(bad_offsets)
        header[LANG_A]["data_offsets"] = [0, 999]
        header_bytes = json.dumps(header, separators=(",", ":")).encode()
        broken = (
            struct.pack("<Q", len(header_bytes))
            + header_bytes
            + bad_offsets[data_start:]
        )
        with self.assertRaises(ValueError):
            ev.filter_safetensors_bytes(broken, ev.is_language_tensor)


class GgufAndConfigTests(unittest.TestCase):
    def test_verify_gguf_header(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "ok.gguf"
            path.write_bytes(b"GGUF" + struct.pack("<IQQ", 3, 372, 8))
            header = ev.verify_gguf_header(path)
            self.assertEqual(
                header, {"version": 3, "tensor_count": 372, "kv_count": 8}
            )

            bad_magic = Path(tmp) / "bad.gguf"
            bad_magic.write_bytes(b"NOPE" + struct.pack("<IQQ", 3, 1, 1))
            with self.assertRaises(ValueError):
                ev.verify_gguf_header(bad_magic)

            bad_version = Path(tmp) / "v1.gguf"
            bad_version.write_bytes(b"GGUF" + struct.pack("<IQQ", 1, 1, 1))
            with self.assertRaises(ValueError):
                ev.verify_gguf_header(bad_version)

            short = Path(tmp) / "short.gguf"
            short.write_bytes(b"GGUF")
            with self.assertRaises(ValueError):
                ev.verify_gguf_header(short)

    def test_resolve_base_config_accepts_file_or_directory(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            config = root / "config.json"
            config.write_text("{}", encoding="utf-8")
            self.assertEqual(ev.resolve_base_config(root), root)
            self.assertEqual(ev.resolve_base_config(config), root)
            other = root / "other.json"
            other.write_text("{}", encoding="utf-8")
            with self.assertRaises(ValueError):
                ev.resolve_base_config(other)
            with self.assertRaises(FileNotFoundError):
                ev.resolve_base_config(root / "missing.json")
            empty = root / "empty"
            empty.mkdir()
            with self.assertRaises(FileNotFoundError):
                ev.resolve_base_config(empty)

    def test_build_converter_command_uses_absolute_paths(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            command = ev.build_converter_command(
                converter_python=sys.executable,
                llama_cpp_dir=root / "llama",
                filtered_dir=root / "work",
                base_config_dir=root / "base",
                output=root / "out" / "lora.gguf",
                outtype="f16",
            )
            self.assertEqual(command[0], sys.executable)
            self.assertEqual(command[1], str((root / "llama" / "convert_lora_to_gguf.py").resolve()))
            self.assertEqual(command[2], str((root / "work").resolve()))
            self.assertIn("--base", command)
            self.assertIn(str((root / "base").resolve()), command)
            self.assertIn("--outtype", command)
            self.assertIn("f16", command)


class MainTests(unittest.TestCase):
    def _adapter(self, root: Path) -> tuple[Path, Path, Path]:
        adapter_dir = root / "adapter"
        adapter_dir.mkdir()
        (adapter_dir / "adapter_config.json").write_text(
            json.dumps({"r": 16, "lora_alpha": 16}), encoding="utf-8"
        )
        (adapter_dir / "adapter_model.safetensors").write_bytes(
            make_safetensors(
                {
                    LANG_A: b"\x01\x02\x03\x04",
                    LANG_B: b"\x05\x06\x07\x08",
                    VIS_A: b"\xaa\xbb\xcc\xdd",
                    VIS_B: b"\xee\xff\x11\x22",
                }
            )
        )
        base_dir = root / "base"
        base_dir.mkdir()
        (base_dir / "config.json").write_text("{}", encoding="utf-8")
        llama_dir = root / "llama"
        llama_dir.mkdir()
        write_fake_converter(llama_dir)
        return adapter_dir, base_dir, llama_dir

    def test_dry_run_reports_counts_without_converting(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            adapter_dir, base_dir, llama_dir = self._adapter(root)
            output = root / "out.gguf"
            code = ev.main(
                [
                    "--adapter-dir",
                    str(adapter_dir),
                    "--base-config",
                    str(base_dir),
                    "--llama-cpp-dir",
                    str(llama_dir),
                    "--output",
                    str(output),
                    "--dry-run",
                ]
            )
            self.assertEqual(code, 0)
            self.assertFalse(output.exists())

    def test_main_filters_converts_and_writes_manifest(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            adapter_dir, base_dir, llama_dir = self._adapter(root)
            output = root / "out" / "lora.gguf"
            manifest_path = root / "out" / "manifest.json"
            keep_dir = root / "work"
            code = ev.main(
                [
                    "--adapter-dir",
                    str(adapter_dir),
                    "--base-config",
                    str(base_dir / "config.json"),
                    "--llama-cpp-dir",
                    str(llama_dir),
                    "--converter-python",
                    sys.executable,
                    "--output",
                    str(output),
                    "--manifest",
                    str(manifest_path),
                    "--keep-work-dir",
                    str(keep_dir),
                ]
            )
            self.assertEqual(code, 0)
            self.assertTrue(output.is_file())
            filtered = (
                keep_dir / "QingKa-Food-Vision-Text-LoRA" / "adapter_model.safetensors"
            )
            header, _ = ev.read_safetensors_header(filtered.read_bytes())
            self.assertIn(LANG_A, header)
            self.assertIn(LANG_B, header)
            self.assertNotIn(VIS_A, header)
            self.assertNotIn(VIS_B, header)
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["language_tensors"], 2)
            self.assertEqual(manifest["skipped_visual_tensors"], 2)
            self.assertEqual(manifest["language_modules"], 1)
            self.assertEqual(manifest["tensor_count"], 2)
            self.assertEqual(manifest["kv_count"], 8)
            self.assertEqual(manifest["version"], 3)
            self.assertEqual(manifest["size_bytes"], 24)
            self.assertEqual(manifest["sha256"], ev.sha256_file(output))
            self.assertEqual(manifest["file_name"], "lora.gguf")

    def test_missing_inputs_fail_before_converting(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            adapter_dir, base_dir, llama_dir = self._adapter(root)
            (adapter_dir / "adapter_model.safetensors").unlink()
            with self.assertRaises(FileNotFoundError):
                ev.main(
                    [
                        "--adapter-dir",
                        str(adapter_dir),
                        "--base-config",
                        str(base_dir),
                        "--llama-cpp-dir",
                        str(llama_dir),
                        "--output",
                        str(root / "out.gguf"),
                    ]
                )
            with self.assertRaises(FileNotFoundError):
                ev.main(
                    [
                        "--adapter-dir",
                        str(adapter_dir),
                        "--base-config",
                        str(base_dir),
                        "--llama-cpp-dir",
                        str(root / "missing-llama"),
                        "--output",
                        str(root / "out.gguf"),
                    ]
                )


if __name__ == "__main__":
    unittest.main()
