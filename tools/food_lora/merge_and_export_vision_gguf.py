#!/usr/bin/env python3
"""Merge a full-modality (vision + language) LoRA into a base model on CPU and
export GGUF Q4_K_M + F16 mmproj for QingKa's「视觉微调 2B」tier.

Pure CPU safetensors merge (no torch / PEFT model instantiation):
    W' = W + (B @ A) * (lora_alpha / r)
computed in float32 and cast back to the original tensor dtype (BF16 / F16 / F32),
supporting both `model.visual.*` (vision tower -> new mmproj) and
`model.language_model.*` (language model -> Q4_K_M main GGUF).

GGUF export (llama.cpp `convert_hf_to_gguf.py` + `llama-quantize`):
    1) mmproj (F16) with fine-tuned vision tower weights;
    2) main language GGUF quantized to Q4_K_M;
    3) GGUF header verification + exact byte size + SHA-256.

Publishing (`--push-hf-repo`): always creates/verifies a PUBLIC repo
(`private=False`), redacts HF tokens in all logs/errors, uploads under the exact
`LocalModelCatalog.vision` filenames parsed from `local_model.dart`, and prints
the fixed commit revision SHA plus the Dart catalog snippet.

Example:
    python tools/food_lora/merge_and_export_vision_gguf.py \
        --adapter build/vision_full_run/lora_adapter \
        --base unsloth/Qwen3.5-2B \
        --out-dir build/vision_gguf_full \
        --llama-cpp-dir build/llama.cpp \
        --push-hf-repo yhuis777/qingka-food-vision-2b-gguf
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Callable, Iterable

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))

from export_vision_text_lora import verify_gguf_header  # noqa: E402

DEFAULT_BASE_MODEL = "unsloth/Qwen3.5-2B"
DEFAULT_BASE_REVISION = "fffbc0d8711cf87df6d1f97938c5e50ef94aadc7"
DEFAULT_VISION_GGUF_REPO = "yousa0624/qingka-food-vision-2b-gguf"
DEFAULT_LLAMA_CPP_COMMIT = "0376b39f91ade6d482b3a863771cb18114c6fa9e"

DTYPE_TO_NP = {
    "F64": np.dtype("<f8"),
    "F32": np.dtype("<f4"),
    "F16": np.dtype("<f2"),
    "BF16": np.dtype("<u2"),
    "I64": np.dtype("<i8"),
    "I32": np.dtype("<i4"),
    "I16": np.dtype("<i2"),
    "I8": np.dtype("i1"),
    "U8": np.dtype("u1"),
    "BOOL": np.dtype("u1"),
}


# ---------------------------------------------------------------------------
# Secrets / public HF helpers
# ---------------------------------------------------------------------------


def hf_token(explicit: str | None = None) -> str:
    if explicit:
        return explicit
    return os.environ.get("HF_TOKEN", "").strip()


def redact_secret(text: Any, token: str | None = None) -> str:
    out = str(text)
    tok = token if token is not None else hf_token()
    if tok:
        out = out.replace(tok, "***REDACTED***")
    # Also strip generic hf_... style tokens if echoed by a remote traceback.
    out = re.sub(r"hf_[A-Za-z0-9]{16,}", "***REDACTED***", out)
    return out


def ensure_public_hf_repo(api: Any, repo_id: str, token: str | None = None) -> None:
    """Create or flip ``repo_id`` to public (``private=False``); raise otherwise."""

    tok = token or None
    api.create_repo(repo_id=repo_id, repo_type="model", private=False, exist_ok=True, token=tok)
    try:
        api.update_repo_settings(repo_id=repo_id, repo_type="model", private=False, token=tok)
    except Exception as exc:
        print(f"[warn] HF update_repo_settings failed: {redact_secret(exc, tok)}", flush=True)
    info = api.repo_info(repo_id=repo_id, repo_type="model", token=tok)
    if getattr(info, "private", False):
        try:
            api.update_repo_settings(repo_id=repo_id, repo_type="model", private=False, token=tok)
            info = api.repo_info(repo_id=repo_id, repo_type="model", token=tok)
        except Exception as exc:
            raise RuntimeError(
                redact_secret(f"HF repo {repo_id} 仍为私有，拒绝上传: {exc}", tok)
            ) from exc
    if getattr(info, "private", False):
        raise RuntimeError(f"HF repo {repo_id} is still private; refusing to upload (private=False required)")


# ---------------------------------------------------------------------------
# Pure safetensors reader / writer (numpy, zero torch dependency)
# ---------------------------------------------------------------------------


def read_safetensors_header(path: Path) -> tuple[dict[str, Any], int]:
    """Read safetensors header from a file, returning `(header, data_start_offset)`."""

    with path.open("rb") as fh:
        raw_len = fh.read(8)
        if len(raw_len) < 8:
            raise ValueError(f"safetensors file too small: {path}")
        (header_len,) = struct.unpack("<Q", raw_len)
        header_bytes = fh.read(header_len)
        if len(header_bytes) != header_len:
            raise ValueError(f"truncated safetensors header in {path}")
    header = json.loads(header_bytes.decode("utf-8"))
    if not isinstance(header, dict):
        raise ValueError(f"safetensors header is not a JSON object in {path}")
    return header, 8 + header_len


def decode_tensor_bytes(raw: bytes, dtype: str, shape: list[int]) -> np.ndarray:
    if dtype not in DTYPE_TO_NP:
        raise ValueError(f"unsupported safetensors dtype: {dtype}")
    dt = DTYPE_TO_NP[dtype]
    arr = np.frombuffer(raw, dtype=dt)
    expected = 1
    for dim in shape:
        expected *= int(dim)
    if arr.size != expected:
        raise ValueError(f"tensor size mismatch: expected {expected} got {arr.size} ({shape})")
    reshaped = np.array(arr.reshape(tuple(shape)), copy=True)
    if dtype == "BF16":
        return (reshaped.astype(np.uint32) << np.uint32(16)).view(np.float32)
    return reshaped


def encode_tensor_array(arr: np.ndarray, dtype: str) -> bytes:
    """Encode an array back to raw little-endian bytes of ``dtype``.

    BF16 uses round-to-nearest-even so rounding error stays <= 1 ULP.
    """

    if dtype == "BF16":
        f32 = np.ascontiguousarray(arr, dtype=np.float32)
        u32 = f32.view(np.uint32)
        rounded = (u32 + np.uint32(0x7FFF) + ((u32 >> np.uint32(16)) & np.uint32(1))) & np.uint32(0xFFFF0000)
        return (rounded >> np.uint32(16)).astype("<u2").tobytes(order="C")
    if dtype not in DTYPE_TO_NP:
        raise ValueError(f"unsupported safetensors dtype: {dtype}")
    return np.ascontiguousarray(arr, dtype=DTYPE_TO_NP[dtype]).tobytes(order="C")


def write_safetensors_from_staged(
    dest: Path,
    staged: dict[str, tuple[str, list[int], Path]],
) -> dict[str, Any]:
    """Assemble staged `(dtype, shape, part_path)` entries into one safetensors file."""

    dest.parent.mkdir(parents=True, exist_ok=True)
    header: dict[str, Any] = {}
    offset = 0
    ordered = sorted(staged.items(), key=lambda kv: kv[0])
    for name, (dtype, shape, part_path) in ordered:
        size = part_path.stat().st_size
        header[name] = {
            "dtype": dtype,
            "shape": list(shape),
            "data_offsets": [offset, offset + size],
        }
        offset += size
    header["__metadata__"] = {"format": "pt"}
    header_bytes = json.dumps(header, separators=(",", ":")).encode("utf-8")
    header_bytes += b" " * ((-len(header_bytes)) % 8)

    with dest.open("wb") as out:
        out.write(struct.pack("<Q", len(header_bytes)))
        out.write(header_bytes)
        for _, (_, _, part_path) in ordered:
            with part_path.open("rb") as fh:
                shutil.copyfileobj(fh, out, length=1024 * 1024)
    return {
        "tensor_count": len(staged),
        "size_bytes": dest.stat().st_size,
        "sha256": sha256_file(dest),
    }


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with Path(path).open("rb") as fh:
        for chunk in iter(lambda: fh.read(4 * 1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


# ---------------------------------------------------------------------------
# LoRA key mapping & base weight location
# ---------------------------------------------------------------------------


def strip_lora_suffix(name: str) -> tuple[str, str] | None:
    """Return `(module_key, side)` where side is 'A' or 'B' for a PEFT tensor key."""

    m = re.match(r"^(?P<mod>.+)\.lora_(?P<side>[AB])(?:\.[^.]+)?\.weight$", name)
    if not m:
        return None
    return m.group("mod"), m.group("side")


def normalize_module_key(peft_module: str) -> str:
    mod = peft_module
    while mod.startswith("base_model.model."):
        mod = mod[len("base_model.model.") :]
    return mod


def candidate_base_weight_names(peft_module: str) -> list[str]:
    mod = normalize_module_key(peft_module)
    cands = [mod + ".weight"]
    if mod.startswith("model."):
        cands.append(mod[len("model.") :] + ".weight")
    else:
        cands.append("model." + mod + ".weight")
    # Also handle PEFT wrapper paths like `base_model.model.model.language_model...`
    # which after strip become `model.language_model...` (already covered).
    out: list[str] = []
    for c in cands:
        if c not in out:
            out.append(c)
    return out


def is_vision_key(key: str) -> bool:
    return ".visual." in key or key.startswith("visual.") or "vision_tower" in key or "visual" in key.split(".")


def is_language_key(key: str) -> bool:
    return ".language_model." in key or "language_model" in key or key.startswith("model.layers.")


class BaseWeightIndex:
    """Locate tensors in a single-file or sharded HF safetensors directory."""

    def __init__(self, base_dir: Path) -> None:
        self.base_dir = Path(base_dir)
        index_json = self.base_dir / "model.safetensors.index.json"
        single = self.base_dir / "model.safetensors"
        self.weight_to_shard: dict[str, str] = {}
        self.shard_paths: dict[str, Path] = {}
        if index_json.is_file():
            data = json.loads(index_json.read_text(encoding="utf-8"))
            wmap = data.get("weight_map") or {}
            for k, shard_name in wmap.items():
                self.weight_to_shard[k] = shard_name
            for shard_name in sorted(set(wmap.values())):
                self.shard_paths[shard_name] = self.base_dir / shard_name
        elif single.is_file():
            header, _ = read_safetensors_header(single)
            for k in header:
                if k == "__metadata__":
                    continue
                self.weight_to_shard[k] = "model.safetensors"
            self.shard_paths["model.safetensors"] = single
        else:
            shards = sorted(self.base_dir.glob("model-*.safetensors")) or sorted(
                self.base_dir.glob("*.safetensors")
            )
            if not shards:
                raise FileNotFoundError(f"no safetensors weights found in {self.base_dir}")
            for shard in shards:
                rel = shard.relative_to(self.base_dir).as_posix()
                header, _ = read_safetensors_header(shard)
                for k in header:
                    if k != "__metadata__":
                        self.weight_to_shard.setdefault(k, rel)
                        self.shard_paths[rel] = shard
        self._headers: dict[str, tuple[dict[str, Any], int]] = {}

    def names(self) -> set[str]:
        return set(self.weight_to_shard)

    def _header_for(self, shard_name: str) -> tuple[dict[str, Any], int]:
        if shard_name not in self._headers:
            self._headers[shard_name] = read_safetensors_header(self.shard_paths[shard_name])
        return self._headers[shard_name]

    def tensor_meta(self, name: str) -> tuple[str, str, list[int], int, int]:
        """Return `(shard_name, dtype, shape, abs_start, abs_end)` for ``name``."""

        shard_name = self.weight_to_shard[name]
        header, data_start = self._header_for(shard_name)
        info = header[name]
        start, end = info["data_offsets"]
        return shard_name, str(info["dtype"]), list(info["shape"]), data_start + start, data_start + end

    def read_tensor(self, name: str) -> np.ndarray:
        _, dtype, shape, abs_start, abs_end = self.tensor_meta(name)
        with self.shard_paths[self.weight_to_shard[name]].open("rb") as fh:
            fh.seek(abs_start)
            raw = fh.read(abs_end - abs_start)
        return decode_tensor_bytes(raw, dtype, shape)

    def copy_tensor_raw(self, name: str, dest: Path) -> None:
        _, _, _, abs_start, abs_end = self.tensor_meta(name)
        dest.parent.mkdir(parents=True, exist_ok=True)
        with self.shard_paths[self.weight_to_shard[name]].open("rb") as fh:
            fh.seek(abs_start)
            remaining = abs_end - abs_start
            with dest.open("wb") as out:
                while remaining > 0:
                    chunk = fh.read(min(remaining, 4 * 1024 * 1024))
                    if not chunk:
                        raise RuntimeError(f"unexpected EOF reading {name}")
                    out.write(chunk)
                    remaining -= len(chunk)


# ---------------------------------------------------------------------------
# Pure CPU LoRA merge
# ---------------------------------------------------------------------------


def load_adapter_lora_pairs(
    adapter_path: Path,
) -> tuple[dict[str, tuple[str, str]], dict[str, Any]]:
    """Return `({module_key: (A_tensor_name, B_tensor_name)}, config_dict)`."""

    adapter_path = Path(adapter_path)
    if adapter_path.is_dir():
        st_path = adapter_path / "adapter_model.safetensors"
        cfg_path = adapter_path / "adapter_config.json"
    else:
        st_path = adapter_path
        cfg_path = adapter_path.parent / "adapter_config.json"
    if not st_path.is_file():
        raise FileNotFoundError(f"adapter safetensors not found: {st_path}")
    config: dict[str, Any] = {}
    if cfg_path.is_file():
        config = json.loads(cfg_path.read_text(encoding="utf-8"))

    header, _ = read_safetensors_header(st_path)
    pairs: dict[str, dict[str, str]] = defaultdict(dict)
    for name in header:
        if name == "__metadata__":
            continue
        parsed = strip_lora_suffix(name)
        if parsed is None:
            continue
        mod, side = parsed
        key = normalize_module_key(mod)
        pairs[key][side] = name

    complete: dict[str, tuple[str, str]] = {}
    incomplete: list[str] = []
    for mod in sorted(pairs):
        entry = pairs[mod]
        if "A" in entry and "B" in entry:
            complete[mod] = (entry["A"], entry["B"])
        else:
            incomplete.append(mod)
    if incomplete:
        raise ValueError(f"adapter 存在不完整的 lora_A/lora_B 对: {incomplete[:5]}")
    if not complete:
        raise ValueError(f"adapter 中未找到 lora_A/lora_B 权重: {st_path}")
    return complete, config


def merge_lora_into_base(
    *,
    base_dir: Path,
    adapter_path: Path,
    out_dir: Path,
) -> dict[str, Any]:
    """Pure CPU safetensors merge into ``out_dir/model.safetensors`` (+ config files)."""

    import time

    t0 = time.time()
    base_dir = Path(base_dir)
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    base_index = BaseWeightIndex(base_dir)
    base_names = base_index.names()
    pairs, config = load_adapter_lora_pairs(adapter_path)

    r = int(config.get("r") or 16)
    alpha = float(config.get("lora_alpha") if config.get("lora_alpha") is not None else r)
    scale = alpha / r

    # Map adapter module -> base weight tensor name.
    module_to_base: dict[str, str] = {}
    missing: list[str] = []
    for mod in sorted(pairs):
        matched = next((c for c in candidate_base_weight_names(mod) if c in base_names), None)
        if matched is None:
            missing.append(mod)
        else:
            module_to_base[mod] = matched
    if missing:
        raise ValueError(f"{len(missing)} 个 LoRA 模块在基座 safetensors 中找不到对应权重: {missing[:8]}")
    if len(set(module_to_base.values())) != len(module_to_base):
        raise ValueError("多个 LoRA 模块映射到了同一个基座权重，请检查键名前缀")

    # Read adapter tensors once (adapter file is small, ~100-300 MB).
    adapter_st = Path(adapter_path) / "adapter_model.safetensors" if Path(adapter_path).is_dir() else Path(adapter_path)
    ad_header, ad_data_start = read_safetensors_header(adapter_st)
    with adapter_st.open("rb") as fh:
        fh.seek(ad_data_start)
        ad_payload = fh.read()

    def read_ad(name: str) -> np.ndarray:
        info = ad_header[name]
        s, e = info["data_offsets"]
        return decode_tensor_bytes(ad_payload[s:e], str(info["dtype"]), list(info["shape"]))

    merged_by_base: dict[str, bytes] = {}
    merged_meta_by_base: dict[str, tuple[str, list[int]]] = {}
    dtype_counts: Counter[str] = Counter()
    stats_cat: Counter[str] = Counter()
    per_module_report: dict[str, float] = {}

    for mod, base_name in sorted(module_to_base.items()):
        a_name, b_name = pairs[mod]
        A = read_ad(a_name).astype(np.float32)
        B = read_ad(b_name).astype(np.float32)
        _, dtype, shape, _, _ = base_index.tensor_meta(base_name)
        W = base_index.read_tensor(base_name).astype(np.float32)
        if A.ndim != 2 or B.ndim != 2:
            raise ValueError(f"LoRA A/B 必须为 2D 矩阵: {mod} A{A.shape} B{B.shape}")
        delta = (B @ A) * scale
        if delta.shape != W.shape:
            # Sometimes PEFT uses fan_in_fan_out / transpose conv; for Qwen3.5 linear it must match.
            raise ValueError(f"LoRA delta 形状 {delta.shape} 与基座权重 {W.shape} 不一致: {base_name}")
        merged = W + delta
        raw_merged = encode_tensor_array(merged, dtype)
        merged_by_base[base_name] = raw_merged
        merged_meta_by_base[base_name] = (dtype, shape)
        dtype_counts[dtype] += 1
        if is_vision_key(base_name):
            stats_cat["vision"] += 1
        elif is_language_key(base_name):
            stats_cat["language"] += 1
        else:
            stats_cat["other"] += 1
        base_norm = float(np.linalg.norm(W))
        rel = float(np.linalg.norm(delta) / base_norm) if base_norm > 0 else 0.0
        per_module_report[base_name] = round(rel, 6)
        del A, B, W, delta, merged

    # Stream all base tensors (modified from memory, untouched byte-for-byte from shard)
    # into per-tensor staged files so we never hold the 4.5GB model in RAM at once.
    with tempfile.TemporaryDirectory(prefix="qk_merged_parts_") as tmp_dir:
        tmp_path = Path(tmp_dir)
        staged: dict[str, tuple[str, list[int], Path]] = {}
        for idx, name in enumerate(sorted(base_names)):
            if name in merged_by_base:
                dtype, shape = merged_meta_by_base[name]
                part = tmp_path / f"t{idx:05d}.part"
                part.write_bytes(merged_by_base[name])
            else:
                _, dtype, shape, _, _ = base_index.tensor_meta(name)
                part = tmp_path / f"t{idx:05d}.part"
                base_index.copy_tensor_raw(name, part)
            staged[name] = (dtype, shape, part)
        dest_st = out_dir / "model.safetensors"
        write_info = write_safetensors_from_staged(dest_st, staged)

    # Copy base config / tokenizer / chat_template / processor files (not old weight shards).
    copied_configs: list[str] = []
    for item in sorted(base_dir.iterdir()):
        if not item.is_file():
            continue
        if item.suffix == ".safetensors" or item.name.endswith(".safetensors.index.json"):
            continue
        if item.name in ("pytorch_model.bin", "training_args.bin"):
            continue
        shutil.copyfile(item, out_dir / item.name)
        copied_configs.append(item.name)

    vision_pairs = stats_cat["vision"]
    lang_pairs = stats_cat["language"]
    summary = {
        "base_dir": str(base_dir),
        "adapter_path": str(adapter_path),
        "output_dir": str(out_dir),
        "r": r,
        "lora_alpha": alpha,
        "scale": scale,
        "lora_modules_total": len(module_to_base),
        "vision_modules_merged": vision_pairs,
        "language_modules_merged": lang_pairs,
        "other_modules_merged": stats_cat["other"],
        "base_tensor_count": write_info["tensor_count"],
        "merged_output_dtype_counts": dict(dtype_counts),
        "merged_16bit_file": str(out_dir / "model.safetensors"),
        "merged_16bit_bytes": write_info["size_bytes"],
        "merged_16bit_sha256": write_info["sha256"],
        "copied_config_files": copied_configs,
        "merge_seconds": round(time.time() - t0, 2),
        "max_relative_l2_change": max(per_module_report.values()) if per_module_report else 0.0,
    }
    (out_dir / "merge_summary.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return summary


# ---------------------------------------------------------------------------
# Dart LocalModelCatalog.vision names & GGUF export
# ---------------------------------------------------------------------------


def dart_vision_file_names(dart_path: Path | None = None) -> tuple[str, str]:
    """Return `(main_file_name, mmproj_file_name)` from `local_model.dart` vision spec."""

    root = Path(__file__).resolve().parents[2]
    path = dart_path or (root / "lib" / "core" / "models" / "local_model.dart")
    fallback = ("QingKa-Food-2B-Q4_K_M.gguf", "QingKa-Food-2B-mmproj-F16.gguf")
    if not path.is_file():
        return fallback
    text = path.read_text(encoding="utf-8")
    idx = text.find("tier: LocalModelTier.vision,")
    if idx < 0:
        return fallback
    segment = text[idx : idx + 1500]
    names = re.findall(r"fileName:\s*'([^']+)'", segment)
    if len(names) >= 2:
        return names[0], names[1]
    return fallback


def find_llama_quantize(llama_cpp_dir: Path, explicit: str | Path | None = None) -> list[str]:
    if explicit:
        cmd = shutil.which(str(explicit)) or str(Path(explicit).resolve())
        if not Path(cmd).is_file() and not shutil.which(str(explicit)):
            raise FileNotFoundError(f"llama-quantize 不存在: {explicit}")
        return [cmd]
    candidates = [
        llama_cpp_dir / "build" / "bin" / "llama-quantize",
        llama_cpp_dir / "build" / "bin" / "llama-quantize.exe",
        llama_cpp_dir / "build" / "bin" / "Release" / "llama-quantize.exe",
        llama_cpp_dir / "build" / "bin" / "Release" / "llama-quantize",
    ]
    for c in candidates:
        if c.is_file():
            return [str(c)]
    on_path = shutil.which("llama-quantize") or shutil.which("llama-quantize.exe")
    if on_path:
        return [on_path]
    raise FileNotFoundError(f"未在 {llama_cpp_dir} 找到 llama-quantize，请先 cmake 编译或用 --llama-quantize 指定路径")


def build_gguf_commands(
    *,
    merged_dir: Path,
    out_dir: Path,
    work_dir: Path,
    llama_cpp_dir: Path,
    converter_python: str,
    llama_quantize_bin: str | Path | None,
    main_file_name: str,
    mmproj_file_name: str,
    outtype: str = "bf16",
) -> dict[str, list[str]]:
    converter = (llama_cpp_dir / "convert_hf_to_gguf.py").resolve()
    main_gguf = (out_dir / main_file_name).resolve()
    mmproj_gguf = (out_dir / mmproj_file_name).resolve()
    bf16_tmp = (work_dir / "model-bf16.gguf").resolve()
    quant_cmd = find_llama_quantize(llama_cpp_dir, llama_quantize_bin)
    py = shutil.which(converter_python) or str(Path(converter_python).resolve())

    return {
        "convert_main_bf16": [
            py,
            str(converter),
            str(merged_dir.resolve()),
            "--outtype",
            outtype,
            "--outfile",
            str(bf16_tmp),
        ],
        "convert_mmproj": [
            py,
            str(converter),
            str(merged_dir.resolve()),
            "--mmproj",
            "--outtype",
            "f16",
            "--outfile",
            str(mmproj_gguf),
        ],
        "quantize_q4_k_m": [*quant_cmd, str(bf16_tmp), str(main_gguf), "Q4_K_M"],
    }


def run_gguf_export(
    *,
    merged_dir: Path,
    out_dir: Path,
    llama_cpp_dir: Path,
    converter_python: str = sys.executable,
    llama_quantize_bin: str | Path | None = None,
    main_file_name: str | None = None,
    mmproj_file_name: str | None = None,
    outtype: str = "bf16",
    runner: Callable[..., Any] = subprocess.run,
) -> dict[str, Any]:
    """Run llama.cpp conversion + quantization and verify GGUF outputs."""

    default_main, default_mmproj = dart_vision_file_names()
    main_file_name = main_file_name or default_main
    mmproj_file_name = mmproj_file_name or default_mmproj
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    llama_cpp_dir = Path(llama_cpp_dir)
    if not (llama_cpp_dir / "convert_hf_to_gguf.py").is_file():
        raise FileNotFoundError(f"convert_hf_to_gguf.py 不存在: {llama_cpp_dir}")

    with tempfile.TemporaryDirectory(prefix="qk_gguf_work_") as tmp:
        commands = build_gguf_commands(
            merged_dir=Path(merged_dir),
            out_dir=out_dir,
            work_dir=Path(tmp),
            llama_cpp_dir=llama_cpp_dir,
            converter_python=converter_python,
            llama_quantize_bin=llama_quantize_bin,
            main_file_name=main_file_name,
            mmproj_file_name=mmproj_file_name,
            outtype=outtype,
        )
        executed: list[dict[str, Any]] = []
        for step_name, cmd in commands.items():
            print(f"[gguf] {step_name}: {' '.join(cmd[:2])} ...", flush=True)
            res = runner(cmd, cwd=str(llama_cpp_dir), capture_output=True, text=True, encoding="utf-8", errors="replace")
            if res.returncode != 0:
                raise RuntimeError(
                    f"{step_name} 失败 (rc={res.returncode}): {(res.stderr or res.stdout or '')[-600:]}"
                )
            executed.append({"step": step_name, "returncode": res.returncode})

    files: dict[str, Any] = {}
    for label, fname in (("main", main_file_name), ("mmproj", mmproj_file_name)):
        path = out_dir / fname
        if not path.is_file():
            raise FileNotFoundError(f"GGUF 产物缺失: {path}")
        header_info = verify_gguf_header(path)
        files[label] = {
            "fileName": fname,
            "sizeBytes": path.stat().st_size,
            "sha256": sha256_file(path),
            **header_info,
        }
    return {"out_dir": str(out_dir), "main_outtype": outtype, "files": files, "steps": executed}


# ---------------------------------------------------------------------------
# Hugging Face public upload + LocalModelCatalog.vision Dart summary
# ---------------------------------------------------------------------------


def push_gguf_to_hf_public(
    *,
    repo_id: str,
    main_file: Path,
    mmproj_file: Path,
    token: str | None = None,
    api: Any | None = None,
    commit_message_prefix: str = "Update vision GGUF",
) -> dict[str, Any]:
    """Upload main + mmproj to a PUBLIC HF model repo and return fixed revision."""

    tok = token if token is not None else hf_token()
    if api is None:
        from huggingface_hub import HfApi

        api = HfApi(token=tok or None)
    try:
        ensure_public_hf_repo(api, repo_id, tok)
        uploads = []
        for label, local, msg in (
            ("main", Path(main_file), f"{commit_message_prefix}: main Q4_K_M"),
            ("mmproj", Path(mmproj_file), f"{commit_message_prefix}: mmproj F16"),
        ):
            api.upload_file(
                path_or_fileobj=str(local),
                path_in_repo=local.name,
                repo_id=repo_id,
                repo_type="model",
                token=tok or None,
                commit_message=msg,
            )
            uploads.append({"role": label, "fileName": local.name, "sizeBytes": local.stat().st_size, "sha256": sha256_file(local)})
        info = api.repo_info(repo_id=repo_id, repo_type="model", token=tok or None)
        if getattr(info, "private", False):
            raise RuntimeError(f"HF repo {repo_id} became private after upload; refusing")
        revision = getattr(info, "sha", None)
        if not revision:
            raise RuntimeError("HF repo_info did not return commit sha")
    except Exception as exc:
        raise RuntimeError(redact_secret(exc, tok)) from exc

    return {
        "repo_id": repo_id,
        "revision": revision,
        "private": False,
        "files": {u["role"]: u for u in uploads},
    }


def build_dart_catalog_summary(
    *,
    repo_id: str,
    revision: str,
    files: dict[str, dict[str, Any]],
) -> dict[str, Any]:
    main = files["main"]
    mmproj = files["mmproj"]
    dart_snippet = (
        "static const _visionRepo = '" + repo_id + "';\n"
        "static const _visionRevision = '" + revision + "';\n"
        "static final LocalModelSpec vision = LocalModelSpec(\n"
        "  tier: LocalModelTier.vision,\n"
        "  files: [\n"
        "    LocalModelFileSpec(\n"
        f"      fileName: '{main['fileName']}',\n"
        "      url: _hfUrl(_visionRepo, _visionRevision, '" + main["fileName"] + "'),\n"
        "      mirrorUrl: _mirrorUrl(_visionRepo, _visionRevision, '" + main["fileName"] + "'),\n"
        f"      sizeBytes: {main['sizeBytes']},\n"
        f"      sha256: '{main['sha256']}',\n"
        "    ),\n"
        "    LocalModelFileSpec(\n"
        f"      fileName: '{mmproj['fileName']}',\n"
        "      url: _hfUrl(_visionRepo, _visionRevision, '" + mmproj["fileName"] + "'),\n"
        "      mirrorUrl: _mirrorUrl(_visionRepo, _visionRevision, '" + mmproj["fileName"] + "'),\n"
        f"      sizeBytes: {mmproj['sizeBytes']},\n"
        f"      sha256: '{mmproj['sha256']}',\n"
        "    ),\n"
        "  ],\n"
        ");"
    )
    return {
        "dartConstants": {"_visionRepo": repo_id, "_visionRevision": revision},
        "LocalModelCatalog.vision": {
            "tier": "LocalModelTier.vision",
            "files": [
                {
                    "fileName": main["fileName"],
                    "sizeBytes": main["sizeBytes"],
                    "sha256": main["sha256"],
                    "url": f"https://huggingface.co/{repo_id}/resolve/{revision}/{main['fileName']}",
                    "mirrorUrl": f"https://hf-mirror.com/{repo_id}/resolve/{revision}/{main['fileName']}",
                },
                {
                    "fileName": mmproj["fileName"],
                    "sizeBytes": mmproj["sizeBytes"],
                    "sha256": mmproj["sha256"],
                    "url": f"https://huggingface.co/{repo_id}/resolve/{revision}/{mmproj['fileName']}",
                    "mirrorUrl": f"https://hf-mirror.com/{repo_id}/resolve/{revision}/{mmproj['fileName']}",
                },
            ],
        },
        "dartSnippet": dart_snippet,
    }


def resolve_base_dir(
    base: str,
    *,
    base_revision: str | None = DEFAULT_BASE_REVISION,
    allow_patterns: list[str] | None = None,
) -> Path:
    """Resolve `--base` as a local HF directory or download from Hub via snapshot_download."""

    p = Path(base)
    if p.is_dir():
        return p
    from huggingface_hub import snapshot_download

    patterns = allow_patterns or [
        "*.safetensors",
        "*.json",
        "*.jinja",
        "tokenizer.model",
        "vocab.txt",
        "*.tiktoken",
    ]
    local = snapshot_download(
        repo_id=base,
        repo_type="model",
        revision=base_revision or None,
        allow_patterns=patterns,
        token=hf_token() or None,
    )
    return Path(local)


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    root = Path(__file__).resolve().parents[2]
    default_main, default_mmproj = dart_vision_file_names()
    p = argparse.ArgumentParser(
        description="Pure-CPU merge of vision+language LoRA into Qwen3.5-2B and GGUF Q4_K_M + mmproj export."
    )
    p.add_argument("--adapter", type=Path, help="PEFT adapter directory (or adapter_model.safetensors)")
    p.add_argument("--base", default=DEFAULT_BASE_MODEL, help="HF base model repo id or local directory")
    p.add_argument("--base-revision", default=DEFAULT_BASE_REVISION, help="Pinned HF base revision")
    p.add_argument("--out-dir", type=Path, default=root / "build" / "vision_gguf_full", help="Output root directory")
    p.add_argument("--merged-dir", type=Path, default=None, help="Merged HF dir (default <out-dir>/merged_16bit)")
    p.add_argument("--skip-merge", action="store_true", help="Skip safetensors merge and reuse existing merged-dir")
    p.add_argument("--skip-gguf", action="store_true", help="Only merge safetensors, do not run llama.cpp")
    p.add_argument("--llama-cpp-dir", type=Path, help="llama.cpp source root with convert_hf_to_gguf.py")
    p.add_argument("--converter-python", default=sys.executable, help="Python for convert_hf_to_gguf.py (needs torch/gguf/transformers)")
    p.add_argument("--llama-quantize", default=None, help="Path to compiled llama-quantize binary")
    p.add_argument("--outtype", default="bf16", choices=["bf16", "f16"], help="Main model intermediate GGUF type")
    p.add_argument("--main-file-name", default=default_main)
    p.add_argument("--mmproj-file-name", default=default_mmproj)
    p.add_argument("--push-hf-repo", default=None, help=f"Public HF repo for GGUF upload (e.g. {DEFAULT_VISION_GGUF_REPO}); forced private=False")
    p.add_argument("--manifest", type=Path, default=None, help="Output summary JSON path (default <out-dir>/export_summary.json)")
    return p.parse_args(list(argv) if argv is not None else None)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    out_dir = Path(args.out_dir)
    merged_dir = args.merged_dir or (out_dir / "merged_16bit")
    summary: dict[str, Any] = {"out_dir": str(out_dir)}

    if not args.skip_merge:
        if args.adapter is None:
            raise SystemExit("--adapter 必填（或使用 --skip-merge）")
        base_dir = resolve_base_dir(args.base, base_revision=args.base_revision)
        print(f"[merge] base={base_dir} adapter={args.adapter} -> {merged_dir}", flush=True)
        merge_summary = merge_lora_into_base(base_dir=base_dir, adapter_path=args.adapter, out_dir=merged_dir)
        summary["merge"] = merge_summary
        print(
            f"[merge] done modules={merge_summary['lora_modules_total']} "
            f"(vision={merge_summary['vision_modules_merged']}, language={merge_summary['language_modules_merged']}) "
            f"in {merge_summary['merge_seconds']}s",
            flush=True,
        )

    if not args.skip_gguf:
        if args.llama_cpp_dir is None:
            raise SystemExit("--llama-cpp-dir 必填（或使用 --skip-gguf）")
        gguf_info = run_gguf_export(
            merged_dir=merged_dir,
            out_dir=out_dir / "gguf",
            llama_cpp_dir=args.llama_cpp_dir,
            converter_python=args.converter_python,
            llama_quantize_bin=args.llama_quantize,
            main_file_name=args.main_file_name,
            mmproj_file_name=args.mmproj_file_name,
            outtype=args.outtype,
        )
        summary["gguf"] = gguf_info
        print(json.dumps(gguf_info["files"], ensure_ascii=False, indent=2), flush=True)

        if args.push_hf_repo:
            main_local = Path(gguf_info["files"]["main"]["fileName"])
            # Ensure upload names match the requested Dart filenames exactly.
            src_main = Path(gguf_info["out_dir"]) / args.main_file_name
            src_mmproj = Path(gguf_info["out_dir"]) / args.mmproj_file_name
            assert main_local.name == src_main.name
            hf_info = push_gguf_to_hf_public(
                repo_id=args.push_hf_repo,
                main_file=src_main,
                mmproj_file=src_mmproj,
            )
            summary["hf"] = hf_info
            summary["dart_catalog"] = build_dart_catalog_summary(
                repo_id=hf_info["repo_id"],
                revision=hf_info["revision"],
                files=hf_info["files"],
            )
            print(f"[hf] PUBLIC upload complete repo={hf_info['repo_id']} revision={hf_info['revision']}", flush=True)
            print(summary["dart_catalog"]["dartSnippet"], flush=True)

    manifest_path = args.manifest or (out_dir / "export_summary.json")
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"[done] summary written to {manifest_path}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
