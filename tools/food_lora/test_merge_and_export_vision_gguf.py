#!/usr/bin/env python3
"""Unit tests for merge_and_export_vision_gguf.py (numpy only, no torch required)."""

from __future__ import annotations

import json
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import numpy as np

import merge_and_export_vision_gguf as mge


def write_safetensors_test(path: Path, tensors: dict[str, np.ndarray], dtypes: dict[str, str] | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    header = {}
    blobs = []
    offset = 0
    for name in sorted(tensors):
        arr = tensors[name]
        dtype = (dtypes or {}).get(name)
        if dtype is None:
            dt_str = str(arr.dtype)
            dtype = {"float32": "F32", "float16": "F16", "uint16": "BF16", "int64": "I64"}[dt_str]
        raw = arr.astype("<u2").tobytes(order="C") if dtype == "BF16" else mge.encode_tensor_array(arr, dtype)
        header[name] = {"dtype": dtype, "shape": list(arr.shape), "data_offsets": [offset, offset + len(raw)]}
        blobs.append(raw)
        offset += len(raw)
    hb = json.dumps(header, separators=(",", ":")).encode("utf-8")
    hb += b" " * ((-len(hb)) % 8)
    with path.open("wb") as fh:
        fh.write(struct.pack("<Q", len(hb)))
        fh.write(hb)
        for b in blobs:
            fh.write(b)


def to_bf16_u16(arr: np.ndarray) -> np.ndarray:
    return (arr.astype(np.float32).view(np.uint32) >> np.uint32(16)).astype("<u2")


def from_bf16_u16(u16: np.ndarray) -> np.ndarray:
    return (u16.astype(np.uint32) << np.uint32(16)).view(np.float32)


class FakeHfApi:
    def __init__(self, private: bool = False, refuse_public: bool = False):
        self.private = private
        self.refuse_public = refuse_public
        self.create_calls: list[dict] = []
        self.update_calls: list[dict] = []
        self.upload_calls: list[dict] = []

    def create_repo(self, repo_id, repo_type="model", private=None, exist_ok=True, token=None):
        self.create_calls.append({"repo_id": repo_id, "private": private, "token": token})
        if not self.refuse_public:
            self.private = bool(private)

    def update_repo_settings(self, repo_id, repo_type="model", private=None, token=None):
        self.update_calls.append({"repo_id": repo_id, "private": private})
        if not self.refuse_public:
            self.private = bool(private)

    def repo_info(self, repo_id, repo_type="model", token=None):
        return SimpleNamespace(private=self.private, sha="0123456789abcdef0123456789abcdef01234567")

    def upload_file(self, **kwargs):
        self.upload_calls.append(kwargs)


class PureCpuMergeTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_merge_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)
        self.base_dir = self.tmp / "base"
        self.base_dir.mkdir()

        # Base weights: 2 vision modules (BF16), 2 language modules (BF16 + F16),
        # plus an untouched layernorm (BF16).
        rng = np.random.default_rng(42)
        self.w_vis = rng.normal(size=(8, 12)).astype(np.float32)
        self.w_lang = rng.normal(size=(10, 6)).astype(np.float32)
        self.w_lang16 = rng.normal(size=(6, 6)).astype(np.float16)
        self.w_ln = rng.normal(size=(8,)).astype(np.float32) + 5.0

        self.base_tensors = {
            "model.visual.blocks.0.attn.qkv.weight": to_bf16_u16(self.w_vis),
            "model.language_model.layers.0.mlp.down_proj.weight": to_bf16_u16(self.w_lang),
            "model.language_model.layers.0.mlp.gate_proj.weight": self.w_lang16,
            "model.visual.blocks.0.norm1.weight": to_bf16_u16(self.w_ln),
        }
        self.base_dtypes = {
            "model.visual.blocks.0.attn.qkv.weight": "BF16",
            "model.language_model.layers.0.mlp.down_proj.weight": "BF16",
            "model.language_model.layers.0.mlp.gate_proj.weight": "F16",
            "model.visual.blocks.0.norm1.weight": "BF16",
        }
        self.a_vis = rng.normal(size=(4, 12)).astype(np.float32) * 0.2
        self.b_vis = rng.normal(size=(8, 4)).astype(np.float32) * 0.2
        self.a_lang = rng.normal(size=(4, 6)).astype(np.float32) * 0.2
        self.b_lang = rng.normal(size=(10, 4)).astype(np.float32) * 0.2
        self.a_lang16 = rng.normal(size=(4, 6)).astype(np.float32) * 0.2
        self.b_lang16 = rng.normal(size=(6, 4)).astype(np.float32) * 0.2

        self.adapter_dir = self.tmp / "adapter"
        self.adapter_dir.mkdir()
        (self.adapter_dir / "adapter_config.json").write_text(
            json.dumps({"r": 4, "lora_alpha": 8}), encoding="utf-8"
        )
        # Use realistic PEFT key prefixes: base_model.model.model.visual... etc.
        self.ad_tensors = {
            "base_model.model.model.visual.blocks.0.attn.qkv.lora_A.weight": to_bf16_u16(self.a_vis),
            "base_model.model.model.visual.blocks.0.attn.qkv.lora_B.weight": to_bf16_u16(self.b_vis),
            "base_model.model.model.language_model.layers.0.mlp.down_proj.lora_A.weight": self.a_lang,
            "base_model.model.model.language_model.layers.0.mlp.down_proj.lora_B.weight": self.b_lang,
            "model.language_model.layers.0.mlp.gate_proj.lora_A.default.weight": self.a_lang16,
            "model.language_model.layers.0.mlp.gate_proj.lora_B.default.weight": self.b_lang16,
        }
        ad_dtypes = {
            k: ("BF16" if "qkv" in k else "F32") for k in self.ad_tensors
        }
        write_safetensors_test(
            self.adapter_dir / "adapter_model.safetensors", self.ad_tensors, ad_dtypes
        )

    def _write_sharded_base(self):
        write_safetensors_test(
            self.base_dir / "model-00001-of-00002.safetensors",
            {k: self.base_tensors[k] for k in ("model.visual.blocks.0.attn.qkv.weight", "model.visual.blocks.0.norm1.weight")},
            self.base_dtypes,
        )
        write_safetensors_test(
            self.base_dir / "model-00002-of-00002.safetensors",
            {k: self.base_tensors[k] for k in ("model.language_model.layers.0.mlp.down_proj.weight", "model.language_model.layers.0.mlp.gate_proj.weight")},
            self.base_dtypes,
        )
        (self.base_dir / "model.safetensors.index.json").write_text(
            json.dumps(
                {
                    "metadata": {"total_size": 1},
                    "weight_map": {
                        "model.visual.blocks.0.attn.qkv.weight": "model-00001-of-00002.safetensors",
                        "model.visual.blocks.0.norm1.weight": "model-00001-of-00002.safetensors",
                        "model.language_model.layers.0.mlp.down_proj.weight": "model-00002-of-00002.safetensors",
                        "model.language_model.layers.0.mlp.gate_proj.weight": "model-00002-of-00002.safetensors",
                    },
                }
            ),
            encoding="utf-8",
        )

    def test_merge_single_file_math_dtype_and_untouched_weights(self):
        write_safetensors_test(self.base_dir / "model.safetensors", self.base_tensors, self.base_dtypes)
        (self.base_dir / "config.json").write_text('{"model_type":"qwen3_5"}', encoding="utf-8")
        (self.base_dir / "chat_template.jinja").write_text("{% for m in messages %}{% endfor %}", encoding="utf-8")

        out = self.tmp / "merged_single"
        summary = mge.merge_lora_into_base(base_dir=self.base_dir, adapter_path=self.adapter_dir, out_dir=out)

        self.assertEqual(summary["lora_modules_total"], 3)
        self.assertEqual(summary["vision_modules_merged"], 1)
        self.assertEqual(summary["language_modules_merged"], 2)
        self.assertIn("config.json", summary["copied_config_files"])
        self.assertIn("chat_template.jinja", summary["copied_config_files"])

        header, data_start = mge.read_safetensors_header(out / "model.safetensors")
        self.assertEqual(header["model.visual.blocks.0.attn.qkv.weight"]["dtype"], "BF16")
        self.assertEqual(header["model.language_model.layers.0.mlp.gate_proj.weight"]["dtype"], "F16")

        idx = mge.BaseWeightIndex(out)
        # Expected: W + (B @ A) * (alpha / r), alpha/r = 8/4 = 2.0
        exp_vis = from_bf16_u16(self.base_tensors["model.visual.blocks.0.attn.qkv.weight"]) + (self.b_vis @ self.a_vis) * 2.0
        got_vis = idx.read_tensor("model.visual.blocks.0.attn.qkv.weight")
        np.testing.assert_allclose(got_vis, exp_vis, rtol=0, atol=2e-2)

        exp_lang = from_bf16_u16(self.base_tensors["model.language_model.layers.0.mlp.down_proj.weight"]) + (self.b_lang @ self.a_lang) * 2.0
        got_lang = idx.read_tensor("model.language_model.layers.0.mlp.down_proj.weight")
        np.testing.assert_allclose(got_lang, exp_lang, rtol=0, atol=2e-2)

        exp_lang16 = self.w_lang16.astype(np.float32) + (self.b_lang16 @ self.a_lang16) * 2.0
        got_lang16 = idx.read_tensor("model.language_model.layers.0.mlp.gate_proj.weight").astype(np.float32)
        np.testing.assert_allclose(got_lang16, exp_lang16.astype(np.float16).astype(np.float32), rtol=1e-3, atol=1e-3)

        # Untouched tensor preserved bit-for-bit.
        raw_u16 = idx.read_tensor("model.visual.blocks.0.norm1.weight")
        np.testing.assert_allclose(raw_u16, from_bf16_u16(self.base_tensors["model.visual.blocks.0.norm1.weight"]), atol=1e-6)

    def test_merge_sharded_base(self):
        self._write_sharded_base()
        out = self.tmp / "merged_sharded"
        summary = mge.merge_lora_into_base(base_dir=self.base_dir, adapter_path=self.adapter_dir, out_dir=out)
        self.assertEqual(summary["base_tensor_count"], 4)
        idx = mge.BaseWeightIndex(out)
        self.assertTrue((out / "model.safetensors").is_file())
        got = idx.read_tensor("model.visual.blocks.0.attn.qkv.weight")
        np.testing.assert_allclose(got, self.w_vis + (self.b_vis @ self.a_vis) * 2.0, atol=2e-2, rtol=0)

    def test_missing_base_module_raises(self):
        bad_ad = self.tmp / "bad_adapter"
        bad_ad.mkdir()
        (bad_ad / "adapter_config.json").write_text('{"r": 4, "lora_alpha": 4}', encoding="utf-8")
        write_safetensors_test(
            bad_ad / "adapter_model.safetensors",
            {
                "base_model.model.model.visual.nonexistent.lora_A.weight": np.ones((2, 4), dtype=np.float32),
                "base_model.model.model.visual.nonexistent.lora_B.weight": np.ones((4, 2), dtype=np.float32),
            },
        )
        write_safetensors_test(self.base_dir / "model.safetensors", self.base_tensors, self.base_dtypes)
        with self.assertRaises(ValueError):
            mge.merge_lora_into_base(base_dir=self.base_dir, adapter_path=bad_ad, out_dir=self.tmp / "bad_out")


class GgufExportAndUploadTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_gguf_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)

    def test_build_gguf_commands_and_mock_run_export(self):
        llama = self.tmp / "llama.cpp"
        llama.mkdir()
        (llama / "convert_hf_to_gguf.py").write_text("# stub", encoding="utf-8")
        quant_bin = llama / "llama-quantize-fake"
        quant_bin.write_text("# stub", encoding="utf-8")

        out_dir = self.tmp / "gguf_out"
        merged = self.tmp / "merged_16bit"
        merged.mkdir()

        def fake_runner(cmd, **kwargs):
            # Write fake GGUF files with valid 24-byte GGUF v3 headers.
            # Commands: convert main (--outfile <bf16_tmp>), convert mmproj (--outfile <mmproj>), quantize (<bf16_tmp> <main> Q4_K_M)
            if cmd[1].endswith("convert_hf_to_gguf.py"):
                outfile = Path(cmd[cmd.index("--outfile") + 1])
            else:
                outfile = Path(cmd[-2])
            data = b"GGUF" + struct.pack("<IQQ", 3, 10, 5) + b"\x00" * 64
            outfile.parent.mkdir(parents=True, exist_ok=True)
            outfile.write_bytes(data)
            return subprocess.CompletedProcess(cmd, 0, stdout="ok", stderr="")

        info = mge.run_gguf_export(
            merged_dir=merged,
            out_dir=out_dir,
            llama_cpp_dir=llama,
            converter_python="python",
            llama_quantize_bin=str(quant_bin),
            main_file_name="Main-Q4_K_M.gguf",
            mmproj_file_name="Main-mmproj-F16.gguf",
            runner=fake_runner,
        )
        self.assertEqual(info["files"]["main"]["fileName"], "Main-Q4_K_M.gguf")
        self.assertEqual(info["files"]["mmproj"]["fileName"], "Main-mmproj-F16.gguf")
        self.assertEqual(info["files"]["main"]["version"], 3)
        self.assertEqual(info["files"]["main"]["tensor_count"], 10)
        self.assertEqual(len(info["files"]["main"]["sha256"]), 64)

    def test_private_false_enforced_and_token_never_leaks(self):
        api = FakeHfApi(private=True)
        main_f = self.tmp / "m.gguf"
        mm_f = self.tmp / "mm.gguf"
        main_f.write_bytes(b"m")
        mm_f.write_bytes(b"mm")

        info = mge.push_gguf_to_hf_public(
            repo_id="ns/repo",
            main_file=main_f,
            mmproj_file=mm_f,
            token="hf_supersecret1234567890",
            api=api,
        )
        self.assertFalse(info["private"])
        self.assertEqual(info["revision"], "0123456789abcdef0123456789abcdef01234567")
        self.assertTrue(all(c["private"] is False for c in api.create_calls))
        self.assertTrue(all(u["path_in_repo"] in ("m.gguf", "mm.gguf") for u in api.upload_calls))

        # Refuse upload when repo stays private.
        stubborn = FakeHfApi(private=True, refuse_public=True)
        with self.assertRaises(RuntimeError) as ctx:
            mge.push_gguf_to_hf_public(
                repo_id="ns/private-repo",
                main_file=main_f,
                mmproj_file=mm_f,
                token="hf_supersecret1234567890",
                api=stubborn,
            )
        self.assertNotIn("hf_supersecret1234567890", str(ctx.exception))
        self.assertEqual(len(stubborn.upload_calls), 0)

    def test_dart_catalog_summary_fields(self):
        files = {
            "main": {"fileName": "M.gguf", "sizeBytes": 12345, "sha256": "a" * 64},
            "mmproj": {"fileName": "MM.gguf", "sizeBytes": 2345, "sha256": "b" * 64},
        }
        s = mge.build_dart_catalog_summary(repo_id="ns/repo", revision="c" * 40, files=files)
        self.assertEqual(s["dartConstants"]["_visionRepo"], "ns/repo")
        self.assertIn("12345", s["dartSnippet"])
        self.assertIn("hf-mirror.com/ns/repo/resolve/", s["LocalModelCatalog.vision"]["files"][1]["mirrorUrl"])


if __name__ == "__main__":
    unittest.main()
