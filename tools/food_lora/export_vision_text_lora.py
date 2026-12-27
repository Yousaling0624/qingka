#!/usr/bin/env python3
"""Extract the language layers of a vision LoRA and export them as GGUF LoRA.

QingKa's vision fine-tune adapter contains LoRA weights for both the visual
tower (`model.visual.*`) and the language model (`model.language_model.*`).
llama.cpp's GGUF LoRA only applies to the language layers of the GGUF 2B tier
(the mmproj vision projector is a separate file), so this script:

1. filters `adapter_model.safetensors` down to the language-model tensors
   (pure standard library safetensors reader/writer, no torch needed);
2. runs llama.cpp's `convert_lora_to_gguf.py` against the base model config;
3. verifies the resulting GGUF header and prints its size and SHA-256.

The output stacks on the original 「2B 主力档」 (`UD-Q4_K_XL` + `mmproj-F16`)
through `LoraAdapterConfig.source`, so users do not need to download the
merged 「视觉微调 2B」 GGUF pair.

Example (Windows venv with torch + safetensors):
    python tools/food_lora/export_vision_text_lora.py \
        --adapter-dir build/hf_lora_publish/vision \
        --base-config build/hf_lora_publish/base_cfg/config.json \
        --llama-cpp-dir build/llama_cpp_src \
        --converter-python build/lora_convert_venv/Scripts/python.exe \
        --output build/vision_text_lora/QingKa-Food-Vision-Text-LoRA-F16.gguf \
        --manifest build/vision_text_lora/manifest.json
"""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Callable, Iterable

LANGUAGE_MARKER = ".language_model."
VISUAL_MARKER = ".visual."
GGUF_MAGIC = b"GGUF"


def is_language_tensor(name: str) -> bool:
    """Whether a PEFT adapter tensor belongs to the language model layers."""
    if not name:
        return False
    if name.startswith("language_model."):
        return True
    if name.startswith("model.language_model.") or LANGUAGE_MARKER in name:
        return VISUAL_MARKER not in name
    return False


def read_safetensors_header(data: bytes) -> tuple[dict, int]:
    """Return `(header, data_start)` for raw safetensors bytes."""
    if len(data) < 8:
        raise ValueError("safetensors file is too small")
    (header_len,) = struct.unpack("<Q", data[:8])
    if header_len <= 0 or 8 + header_len > len(data):
        raise ValueError(f"invalid safetensors header length: {header_len}")
    try:
        header = json.loads(data[8 : 8 + header_len].decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"invalid safetensors header JSON: {exc}") from exc
    if not isinstance(header, dict):
        raise ValueError("safetensors header must be a JSON object")
    return header, 8 + header_len


def filter_safetensors_bytes(
    data: bytes, predicate: Callable[[str], bool]
) -> tuple[bytes, list[str], list[str]]:
    """Filter tensors by name, returning `(new_bytes, kept, skipped)`.

    Only tensor metadata and the corresponding raw byte ranges are copied;
    tensor payloads are never decoded or re-encoded, so output values are
    bit-for-bit identical to the source adapter.
    """
    header, data_start = read_safetensors_header(data)
    payload = data[data_start:]
    new_header: dict = {}
    if isinstance(header.get("__metadata__"), dict):
        new_header["__metadata__"] = header["__metadata__"]
    kept: list[str] = []
    skipped: list[str] = []
    chunks: list[bytes] = []
    offset = 0
    for name in sorted(k for k in header if k != "__metadata__"):
        info = header[name]
        if not isinstance(info, dict):
            raise ValueError(f"invalid tensor entry for {name!r}")
        offsets = info.get("data_offsets")
        if (
            not isinstance(offsets, list)
            or len(offsets) != 2
            or not all(isinstance(v, int) for v in offsets)
        ):
            raise ValueError(f"invalid data_offsets for {name!r}")
        start, end = offsets
        if start < 0 or end < start or end > len(payload):
            raise ValueError(f"data_offsets out of range for {name!r}: {offsets}")
        if not predicate(name):
            skipped.append(name)
            continue
        raw = payload[start:end]
        entry = dict(info)
        entry["data_offsets"] = [offset, offset + len(raw)]
        new_header[name] = entry
        chunks.append(raw)
        offset += len(raw)
        kept.append(name)
    header_bytes = json.dumps(new_header, separators=(",", ":")).encode("utf-8")
    # Pad the header to 8 bytes like the safetensors reference writer.
    padding = (-len(header_bytes)) % 8
    header_bytes += b" " * padding
    out = struct.pack("<Q", len(header_bytes)) + header_bytes + b"".join(chunks)
    return out, kept, skipped


def filter_safetensors_file(
    src: Path, dst: Path, predicate: Callable[[str], bool]
) -> tuple[list[str], list[str]]:
    data = src.read_bytes()
    filtered, kept, skipped = filter_safetensors_bytes(data, predicate)
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(filtered)
    return kept, skipped


def verify_gguf_header(path: Path) -> dict:
    """Read the GGUF magic/version/tensor and KV counts."""
    with path.open("rb") as handle:
        head = handle.read(24)
    if len(head) < 24:
        raise ValueError("GGUF file is too small")
    if head[:4] != GGUF_MAGIC:
        raise ValueError(f"not a GGUF file: magic={head[:4]!r}")
    version, tensor_count, kv_count = struct.unpack("<IQQ", head[4:24])
    if version not in (2, 3):
        raise ValueError(f"unsupported GGUF version: {version}")
    return {
        "version": version,
        "tensor_count": tensor_count,
        "kv_count": kv_count,
    }


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def resolve_base_config(path: Path) -> Path:
    """Return a directory containing the base model's `config.json`."""
    if path.is_dir():
        if not (path / "config.json").is_file():
            raise FileNotFoundError(f"config.json not found in {path}")
        return path
    if not path.is_file():
        raise FileNotFoundError(f"base config not found: {path}")
    if path.name != "config.json":
        raise ValueError(f"expected config.json or a directory, got {path}")
    return path.parent


def build_converter_command(
    *,
    converter_python: str,
    llama_cpp_dir: Path,
    filtered_dir: Path,
    base_config_dir: Path,
    output: Path,
    outtype: str,
) -> list[str]:
    python = shutil.which(converter_python) or str(Path(converter_python).resolve())
    return [
        python,
        str((llama_cpp_dir / "convert_lora_to_gguf.py").resolve()),
        str(filtered_dir.resolve()),
        "--base",
        str(base_config_dir.resolve()),
        "--outfile",
        str(output.resolve()),
        "--outtype",
        outtype,
    ]


def parse_args(argv: Iterable[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Extract the language layers of a Qwen3.5 vision LoRA adapter and "
            "export them as a llama.cpp GGUF LoRA for the 2B GGUF tier."
        )
    )
    parser.add_argument(
        "--adapter-dir",
        type=Path,
        required=True,
        help="PEFT adapter directory with adapter_config.json and adapter_model.safetensors",
    )
    parser.add_argument(
        "--base-config",
        type=Path,
        required=True,
        help="base model config.json or its directory (Qwen3_5ForConditionalGeneration)",
    )
    parser.add_argument(
        "--llama-cpp-dir",
        type=Path,
        required=True,
        help="llama.cpp source root containing convert_lora_to_gguf.py",
    )
    parser.add_argument(
        "--converter-python",
        default=sys.executable,
        help="Python interpreter with torch + safetensors for the llama.cpp converter",
    )
    parser.add_argument(
        "--output", type=Path, required=True, help="output GGUF LoRA path"
    )
    parser.add_argument(
        "--outtype",
        choices=["f16", "bf16", "f32", "q8_0"],
        default="f16",
        help="GGUF tensor type (default: f16, matching the published text LoRA)",
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        help="optional path to write a JSON summary (size, sha256, counts)",
    )
    parser.add_argument(
        "--keep-work-dir",
        type=Path,
        help="write the filtered adapter into this directory and keep it",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="filter the adapter and print counts without running the converter",
    )
    return parser.parse_args(argv)


def main(argv: Iterable[str] | None = None) -> int:
    args = parse_args(argv)
    adapter_dir: Path = args.adapter_dir
    adapter_file = adapter_dir / "adapter_model.safetensors"
    config_file = adapter_dir / "adapter_config.json"
    if not adapter_file.is_file():
        raise FileNotFoundError(f"adapter weights not found: {adapter_file}")
    if not config_file.is_file():
        raise FileNotFoundError(f"adapter config not found: {config_file}")
    base_config_dir = resolve_base_config(args.base_config)
    converter = args.llama_cpp_dir / "convert_lora_to_gguf.py"
    if not converter.is_file():
        raise FileNotFoundError(f"llama.cpp converter not found: {converter}")

    temp_dir: tempfile.TemporaryDirectory[str] | None = None
    if args.keep_work_dir is not None:
        work_root = args.keep_work_dir
        work_root.mkdir(parents=True, exist_ok=True)
    else:
        temp_dir = tempfile.TemporaryDirectory(prefix="qingka_vision_lora_")
        work_root = Path(temp_dir.name)
    # Keep a stable directory name: llama.cpp records it as `general.name`, so
    # repeated runs produce the same GGUF bytes and SHA-256.
    work_dir = work_root / "QingKa-Food-Vision-Text-LoRA"
    work_dir.mkdir(parents=True, exist_ok=True)

    try:
        kept, skipped = filter_safetensors_file(
            adapter_file, work_dir / "adapter_model.safetensors", is_language_tensor
        )
        shutil.copyfile(config_file, work_dir / "adapter_config.json")
        if not kept:
            raise RuntimeError("no language_model tensors found in adapter")
        if len(kept) % 2 != 0:
            raise RuntimeError(
                f"expected paired lora_A/lora_B tensors, got {len(kept)} language tensors"
            )
        summary: dict = {
            "source_adapter": str(adapter_file),
            "language_tensors": len(kept),
            "skipped_visual_tensors": len(skipped),
            "language_modules": len(kept) // 2,
            "outtype": args.outtype,
        }
        if args.dry_run:
            summary["dry_run"] = True
            print(json.dumps(summary, ensure_ascii=False, indent=2))
            return 0

        args.output.parent.mkdir(parents=True, exist_ok=True)
        command = build_converter_command(
            converter_python=args.converter_python,
            llama_cpp_dir=args.llama_cpp_dir,
            filtered_dir=work_dir,
            base_config_dir=base_config_dir,
            output=args.output,
            outtype=args.outtype,
        )
        subprocess.run(command, cwd=str(args.llama_cpp_dir), check=True)
        header = verify_gguf_header(args.output)
        summary.update(
            {
                "output": str(args.output),
                "file_name": args.output.name,
                "size_bytes": args.output.stat().st_size,
                "sha256": sha256_file(args.output),
                **header,
            }
        )
        if args.manifest is not None:
            args.manifest.parent.mkdir(parents=True, exist_ok=True)
            args.manifest.write_text(
                json.dumps(summary, ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )
        print(json.dumps(summary, ensure_ascii=False, indent=2))
        return 0
    finally:
        if temp_dir is not None:
            temp_dir.cleanup()


if __name__ == "__main__":
    raise SystemExit(main())
