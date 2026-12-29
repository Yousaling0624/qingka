#!/usr/bin/env python3
"""Kaggle Notebook VM-side runtime template for Route 3 full-modality vision LoRA.

This file is plain, importable Python (stdlib only at import time) so host-side
unit tests can exercise ``rewrite_image_path`` / ``redact_text`` directly.
``kaggle_train_driver.py`` embeds its source verbatim (plus a JSON config header)
into a single-cell Kaggle ``.ipynb``.

Security rules enforced here:
- HF token is read from ``UserSecretsClient`` ("HF_TOKEN") or from a separate
  PRIVATE secret dataset's ``hf_token.txt`` into memory/env only. It is never
  printed, written to /kaggle/working, or embedded in notebook source.
- User photos arrive only via the PRIVATE training dataset (``user_photos.zip``).
  Public images come from the public HF repo ``dataset/vision_images.zip``.
- Checkpoints (every ``save_steps``) and final ``lora_adapter/`` / ``eval_report.json``
  go to a PUBLIC HF model repo (enforced ``private=False`` inside
  ``train_remote_vision.py``). GGUF Q4_K_M + mmproj-F16 go to the public GGUF repo.
"""

from __future__ import annotations

import json
import os
import re
from pathlib import Path

IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".webp", ".bmp")


def redact_text(text: object, secrets: list[str] | tuple[str, ...] = ()) -> str:
    """Replace every non-empty secret occurrence with a placeholder."""

    out = str(text)
    for sec in secrets:
        if sec and len(sec) >= 4:
            out = out.replace(sec, "***REDACTED***")
    return out


def _looks_like_image_ref(value: str) -> bool:
    low = value.strip().lower()
    if not low or low.startswith(("http://", "https://", "data:")):
        return False
    return low.endswith(IMAGE_EXTS)


def rewrite_image_path(path: str, target_root: str) -> str:
    """Rewrite an embedded training image path to ``<target_root>/<rel>``.

    Handles Git-Bash MSYS pollution (``C:/Program Files/Git/content/vision_images/...``),
    Colab paths (``/content/vision_images/...``), Windows backslashes and plain
    relative paths (``000/000246.jpg`` or ``user_photos/u00_...png``).
    """

    norm = str(path).replace("\\", "/")
    marker = "vision_images/"
    if marker in norm:
        rel = norm.split(marker, 1)[1]
    else:
        stripped = norm.lstrip("/")
        rel = stripped
    rel = re.sub(r"^\./", "", rel)
    return target_root.rstrip("/") + "/" + rel


def rewrite_dataset_jsonl(text: str, target_root: str) -> str:
    """Rewrite image references inside JSONL rows while preserving other fields."""

    out_lines: list[str] = []
    for line in text.splitlines():
        if not line.strip():
            continue
        row = json.loads(line)

        def walk(obj):
            if isinstance(obj, str):
                if _looks_like_image_ref(obj):
                    return rewrite_image_path(obj, target_root)
                return obj
            if isinstance(obj, list):
                return [walk(x) for x in obj]
            if isinstance(obj, dict):
                return {k: walk(v) for k, v in obj.items()}
            return obj

        out_lines.append(json.dumps(walk(row), ensure_ascii=False))
    return "\n".join(out_lines) + ("\n" if out_lines else "")


def collect_image_refs(jsonl_text: str) -> list[str]:
    """Return image paths referenced by ``{"type":"image","image":...}`` parts (and image strings)."""

    refs: list[str] = []
    for line in jsonl_text.splitlines():
        if not line.strip():
            continue
        row = json.loads(line)

        def walk(obj):
            if isinstance(obj, dict):
                if obj.get("type") == "image" and isinstance(obj.get("image"), str):
                    refs.append(obj["image"])
                for v in obj.values():
                    walk(v)
            elif isinstance(obj, list):
                for v in obj:
                    walk(v)

        walk(row.get("messages", row))
    return refs


def parse_kernel_status(text: str) -> str:
    """Parse ``kaggle kernels status`` output into a canonical status string."""

    # Prefer the explicit Kaggle status enum: `KernelStatus.RUNNING` etc. Avoid
    # matching bare substrings like ERROR inside `SSL_ERROR_SYSCALL` or `.error.`.
    known = (
        "COMPLETE",
        "ERROR",
        "CANCEL_ACKNOWLEDGED",
        "CANCEL_REQUESTED",
        "CANCELED",
        "CANCELLED",
        "RUNNING",
        "QUEUED",
    )
    m = re.search(r"Kernel(?:Worker)?Status\.([A-Z_]+)", text, flags=re.IGNORECASE)
    if m:
        state = m.group(1).upper()
        for k in known:
            if state == k:
                return "CANCELED" if state.startswith("CANCEL") else state
        return "UNKNOWN"
    up = text.upper()
    if not re.search(r"SSL|SSLError|URLError|ConnectionError|TimeoutError|Traceback", up):
        for state in known:
            if re.search(rf"\b{state}\b", up):
                return "CANCELED" if state.startswith("CANCEL") else state
    return "UNKNOWN"


def safe_extract_zip(zip_path: Path, dest: Path) -> int:
    import zipfile

    dest.mkdir(parents=True, exist_ok=True)
    root = dest.resolve()
    count = 0
    with zipfile.ZipFile(zip_path) as zf:
        for info in zf.infolist():
            target = (dest / info.filename).resolve()
            if root != target and root not in target.parents:
                raise RuntimeError(f"unsafe zip member: {info.filename}")
        zf.extractall(dest)
        count = len(zf.infolist())
    return count


# ---------------------------------------------------------------------------
# Below runs on Kaggle VM only when main() is invoked by the notebook cell.
# ---------------------------------------------------------------------------


def run_kaggle_workflow(cfg: dict) -> None:
    import shutil
    import subprocess
    import sys
    import time
    import traceback

    secrets: list[str] = []

    def qk(msg: object) -> None:
        print(f"[QK] {redact_text(msg, secrets)}", flush=True)

    def log_run(cmd, log_path: Path, check: bool = True, timeout: int | None = None, env: dict | None = None) -> int:
        log_path.parent.mkdir(parents=True, exist_ok=True)
        safe_cmd = redact_text(" ".join(str(c) for c in cmd), secrets)
        qk("RUN: " + safe_cmd[:300])
        start = time.time()
        with open(log_path, "a", encoding="utf-8") as handle:
            proc = subprocess.run(
                [str(c) for c in cmd],
                env=env,
                stdout=handle,
                stderr=subprocess.STDOUT,
                timeout=timeout,
            )
        qk(f"rc={proc.returncode} ({time.time() - start:.0f}s) log={log_path.name}")
        if check and proc.returncode != 0:
            tail = log_path.read_text(encoding="utf-8", errors="replace")[-1800:]
            qk("LOG_TAIL: " + redact_text(tail, secrets).replace("\n", " | "))
            raise RuntimeError(f"command failed rc={proc.returncode}: {safe_cmd[:160]}")
        return proc.returncode

    WORK = Path("/kaggle/working")
    KINPUT = Path("/kaggle/input")
    REPO = WORK / "qingka"
    IMAGES_ROOT = WORK / "vision_images"
    DATA_DIR = WORK / "vision_data"
    RUN_DIR = Path(cfg["run_dir"])
    LOGS = WORK / "logs"
    PY = sys.executable

    WORK.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault("PIP_BREAK_SYSTEM_PACKAGES", "1")
    os.environ.setdefault("UV_BREAK_SYSTEM_PACKAGES", "1")
    os.environ.setdefault("PYTHONIOENCODING", "utf-8")
    os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")
    os.environ.setdefault("PYTORCH_CUDA_ALLOC_CONF", "expandable_segments:True")
    os.environ.setdefault("HF_HOME", str(WORK / "hf_cache"))
    # HF datasets inside /kaggle/working so quota cleanup is predictable.
    os.environ["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"

    def resolve_hf_token() -> str:
        tok = os.environ.get("HF_TOKEN", "").strip()
        if tok:
            return tok
        try:
            from kaggle_secrets import UserSecretsClient

            tok = (UserSecretsClient().get_secret("HF_TOKEN") or "").strip()
            if tok:
                qk("HF token loaded from Kaggle UserSecrets")
                return tok
        except Exception as exc:
            qk(f"UserSecrets HF_TOKEN unavailable: {type(exc).__name__}")
        secret_ds = cfg.get("secret_dataset_ref") or ""
        secret_slug = secret_ds.split("/")[-1] if secret_ds else ""
        candidates = []
        if secret_slug and (KINPUT / secret_slug).is_dir():
            candidates.append(KINPUT / secret_slug / "hf_token.txt")
        if KINPUT.is_dir():
            for p in sorted(KINPUT.rglob("hf_token.txt")):
                if p not in candidates:
                    candidates.append(p)
        for path in candidates:
            if path.is_file():
                tok = path.read_text(encoding="utf-8").strip()
                if tok:
                    qk(f"HF token loaded from private secret dataset ({path.parent.name})")
                    return tok
        return ""

    hf_tok = resolve_hf_token()
    if not hf_tok:
        raise RuntimeError(
            "HF token not found: add a Kaggle Secret named HF_TOKEN or attach the private secret dataset"
        )
    secrets.append(hf_tok)
    os.environ["HF_TOKEN"] = hf_tok
    os.environ["HUGGING_FACE_HUB_TOKEN"] = hf_tok

    # Locate the private training dataset (contains train.jsonl + user_photos.zip).
    data_src = None
    data_slug = (cfg.get("dataset_ref") or "").split("/")[-1]
    for cand in ([KINPUT / data_slug] if data_slug else []) + sorted(KINPUT.iterdir() if KINPUT.is_dir() else []):
        if cand.is_dir() and (cand / "train.jsonl").is_file():
            data_src = cand
            break
    if data_src is None:
        raise RuntimeError(f"training dataset input not found under {KINPUT}")
    qk(f"dataset input dir={data_src.name} files={sorted(p.name for p in data_src.iterdir())[:20]}")

    # ------------------------------------------------------------------
    # 1. Public images from HF + private user photos from dataset package
    # ------------------------------------------------------------------
    from huggingface_hub import hf_hub_download

    ckpt_repo = cfg["hf_ckpt_repo"]
    qk("downloading public dataset/vision_images.zip from HF ...")
    t0 = time.time()
    zip_path = hf_hub_download(
        repo_id=ckpt_repo,
        repo_type="model",
        filename="dataset/vision_images.zip",
        token=hf_tok,
        local_dir=str(WORK / "hf_assets"),
    )
    qk(f"public images zip ready in {time.time() - t0:.0f}s size={Path(zip_path).stat().st_size}")
    n_pub = safe_extract_zip(Path(zip_path), IMAGES_ROOT)
    user_zip = data_src / "user_photos.zip"
    n_user_zip = 0
    if user_zip.is_file():
        n_user_zip = safe_extract_zip(user_zip, IMAGES_ROOT)
    qk(f"images extracted public_members={n_pub} user_zip_members={n_user_zip}")

    # ------------------------------------------------------------------
    # 2. Place code + seed files into REPO layout and rewrite jsonl paths
    # ------------------------------------------------------------------
    tools_dst = REPO / "tools" / "food_lora"
    assets_dst = REPO / "assets"
    data_code_dst = REPO / "lib" / "core" / "data"
    models_dst = REPO / "lib" / "core" / "models"
    for d in (tools_dst, assets_dst, data_code_dst, models_dst, DATA_DIR):
        d.mkdir(parents=True, exist_ok=True)
    for py_name in (
        "train_remote_vision.py",
        "eval_utils.py",
        "food_name_matcher.py",
        "export_vision_text_lora.py",
        "merge_and_export_vision_gguf.py",
    ):
        src = data_src / py_name
        if not src.is_file():
            raise RuntimeError(f"missing code file in dataset package: {py_name}")
        shutil.copy2(src, tools_dst / py_name)
    for flat_name, dest in (
        ("seed_foods.json", assets_dst / "seed_foods.json"),
        ("meal_combos.dart", data_code_dst / "meal_combos.dart"),
        ("local_model.dart", models_dst / "local_model.dart"),
    ):
        if (data_src / flat_name).is_file():
            shutil.copy2(data_src / flat_name, dest)

    target_root = IMAGES_ROOT.as_posix()
    for name in ("train.jsonl", "val.jsonl", "val_vision.jsonl", "val_text.jsonl", "val_user.jsonl"):
        src = data_src / name
        if src.is_file():
            (DATA_DIR / name).write_text(rewrite_dataset_jsonl(src.read_text(encoding="utf-8"), target_root), encoding="utf-8")
    shutil.copy2(data_src / "manifest.json", DATA_DIR / "manifest.json")
    # Patch manifest image_prefix for consistency (not used for path resolution).
    manifest = json.loads((DATA_DIR / "manifest.json").read_text(encoding="utf-8"))
    manifest["image_prefix"] = target_root
    (DATA_DIR / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")

    all_refs: set[str] = set()
    for name in ("train.jsonl", "val_vision.jsonl", "val_text.jsonl", "val.jsonl", "val_user.jsonl"):
        p = DATA_DIR / name
        if p.is_file():
            all_refs.update(collect_image_refs(p.read_text(encoding="utf-8")))
    missing = sorted(r for r in all_refs if not Path(r).is_file())
    qk(f"DATA_CHECK unique_image_refs={len(all_refs)} missing={len(missing)} sample_missing={missing[:3]}")
    if missing:
        raise RuntimeError(f"{len(missing)} referenced images missing after extraction, e.g. {missing[:3]}")
    qk("PREP_DONE")

    # ------------------------------------------------------------------
    # 3. Install Unsloth + Qwen3.5 proven stack (same as proven Kaggle recipe)
    # ------------------------------------------------------------------
    usage = shutil.disk_usage(str(WORK))
    qk(f"python={sys.version.split()[0]} disk free={usage.free / 1024**3:.1f}GB")
    smi = shutil.which("nvidia-smi")
    if smi:
        r = subprocess.run([smi, "-L"], capture_output=True, text=True, timeout=30)
        qk("nvidia-smi -L: " + r.stdout.strip().replace("\n", " | "))
    log_run([PY, "-m", "pip", "install", "--break-system-packages", "--upgrade", "-qqq", "uv"], LOGS / "install.log")
    uv = shutil.which("uv") or str(Path(PY).parent / "uv")
    try:
        import numpy
        import PIL

        numpy_pin = f"numpy=={numpy.__version__}"
        pil_pin = f"pillow=={PIL.__version__}"
    except Exception:
        numpy_pin, pil_pin = "numpy", "pillow"

    log_run(
        [
            uv, "pip", "install", "-qqq", "--python", PY,
            "torch==2.8.0", "triton>=3.3.0", numpy_pin, pil_pin, "torchvision", "torchaudio==2.8.0",
            "bitsandbytes", "xformers==0.0.32.post2",
            "unsloth_zoo[base] @ git+https://github.com/unslothai/unsloth-zoo",
            "unsloth[base] @ git+https://github.com/unslothai/unsloth",
        ],
        LOGS / "install.log",
        timeout=1800,
    )
    log_run([uv, "pip", "install", "-qqq", "--python", PY, "--no-deps", "torchcodec==0.7.0"], LOGS / "install.log")
    log_run(
        [
            uv, "pip", "install", "--python", PY, "--upgrade", "--no-deps",
            "tokenizers>=0.22.0,<=0.23.0", "trl==0.22.2", "unsloth", "unsloth_zoo",
        ],
        LOGS / "install.log",
    )
    log_run([uv, "pip", "install", "--python", PY, "transformers==5.2.0"], LOGS / "install.log")
    unsloth_bin = shutil.which("unsloth") or str(Path(PY).parent / "unsloth")
    log_run([unsloth_bin, "install-kernels"], LOGS / "install.log", check=False, timeout=1800)
    log_run([uv, "pip", "install", "--python", PY, "--no-deps", "--upgrade", "torchao>=0.16.0"], LOGS / "install.log")

    verify = (
        "import torch, transformers, trl, unsloth;"
        "print('torch', torch.__version__, 'cuda', torch.cuda.is_available(),"
        "'n', torch.cuda.device_count(), 'gpu0', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'none');"
        "assert torch.cuda.is_available(), 'CUDA not available'"
    )
    r = subprocess.run([PY, "-c", verify], capture_output=True, text=True)
    qk("VERIFY: " + (r.stdout.strip() or r.stderr.strip()[-300:]).replace("\n", " | "))
    if r.returncode != 0:
        raise RuntimeError("GPU / torch verification failed after install")
    qk("INSTALL_DONE")

    # ------------------------------------------------------------------
    # 4. Full-modality training (vision + language LoRA) -> public HF repo
    # ------------------------------------------------------------------
    env = os.environ.copy()
    env.update(
        {
            "QK_REPO_DIR": str(REPO),
            "QK_DATA_DIR": str(DATA_DIR),
            "QK_RUN_DIR": str(RUN_DIR),
            "QK_HF_CKPT_REPO": ckpt_repo,
            "QK_FINETUNE_VISION": "1",
            "QK_LANGUAGE_ONLY_LORA": "0",
            "QK_LOAD_IN_4BIT": "0",
            "QK_EPOCHS": str(cfg.get("epochs", 2)),
            "QK_PER_DEVICE_BATCH": str(cfg.get("per_device_batch", 2)),
            "QK_GRAD_ACCUM": str(cfg.get("grad_accum", 4)),
            "QK_MAX_SEQ_LENGTH": str(cfg.get("max_seq_length", 2048)),
            "QK_SAVE_STEPS": str(cfg.get("save_steps", 50)),
            "QK_RESUME": "1",
        }
    )
    train_log = WORK / "train.log"
    train_cmd = [PY, str(tools_dst / "train_remote_vision.py"), "--finetune-vision-layers"]
    qk("STEP train " + " ".join(train_cmd))
    t_start = time.time()
    with open(train_log, "a", encoding="utf-8") as logf:
        proc = subprocess.Popen(
            train_cmd,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            clean = redact_text(line, secrets)
            print(clean, end="", flush=True)
            logf.write(clean)
            logf.flush()
        rc = proc.wait()
    qk(f"TRAIN_RC={rc} train_minutes={(time.time() - t_start) / 60:.1f}")
    if rc != 0:
        raise RuntimeError(f"training failed rc={rc}; see {train_log} and HF checkpoint backups")
    qk("TRAIN_STAGE_DONE")

    # ------------------------------------------------------------------
    # 5. CPU merge + GGUF export (mmproj-F16 + Q4_K_M) -> public GGUF repo
    # ------------------------------------------------------------------
    if cfg.get("do_export_gguf", True):
        try:
            gguf_work = WORK / "vision_gguf_route3"
            llama_dir = WORK / "llama.cpp"
            run_gguf_stage(cfg, qk, WORK, RUN_DIR, LOGS, uv, PY, tools_dst, gguf_work, llama_dir)
            qk("KERNEL_ALL_DONE (training + GGUF export complete)")
        except BaseException:
            qk("GGUF_EXPORT_FAILED (training adapter is already safe on HF final/):\n" + redact_text(traceback.format_exc(), secrets))
            qk("KERNEL_TRAIN_DONE_EXPORT_FAILED")
            raise
    else:
        qk("KERNEL_ALL_DONE (training complete; GGUF export disabled)")


def run_gguf_stage(cfg, qk, WORK: Path, RUN_DIR: Path, LOGS: Path, uv: str, PY: str, tools_dst: Path, gguf_work: Path, llama_dir: Path) -> None:
    import subprocess

    def run_cwd(cmd, log_path: Path, cwd: Path | None = None, check: bool = True, timeout: int | None = None):
        log_path.parent.mkdir(parents=True, exist_ok=True)
        qk("RUN(cwd=" + str(cwd) + "): " + " ".join(str(c) for c in cmd)[:260])
        with open(log_path, "a", encoding="utf-8") as handle:
            proc = subprocess.run([str(c) for c in cmd], cwd=str(cwd) if cwd else None, stdout=handle, stderr=subprocess.STDOUT, timeout=timeout)
        qk(f"rc={proc.returncode} log={log_path.name}")
        if check and proc.returncode != 0:
            tail = log_path.read_text(encoding="utf-8", errors="replace")[-1500:]
            qk("LOG_TAIL: " + tail.replace("\n", " | "))
            raise RuntimeError(f"GGUF step failed rc={proc.returncode}")

    qk("STEP GGUF: clone/checkout llama.cpp + build llama-quantize (CPU)")
    if not (llama_dir / "convert_hf_to_gguf.py").is_file():
        run_cwd(["git", "clone", "https://github.com/ggml-org/llama.cpp", str(llama_dir)], LOGS / "llama_build.log", timeout=900)
    run_cwd(["git", "checkout", cfg["llama_cpp_commit"]], LOGS / "llama_build.log", cwd=llama_dir)
    run_cwd(
        [
            "cmake", "-B", "build",
            "-DGGML_NATIVE=OFF",
            "-DLLAMA_BUILD_TESTS=OFF",
            "-DLLAMA_BUILD_EXAMPLES=OFF",
            "-DLLAMA_BUILD_SERVER=OFF",
            "-DCMAKE_BUILD_TYPE=Release",
        ],
        LOGS / "llama_build.log",
        cwd=llama_dir,
        timeout=900,
    )
    run_cwd(["cmake", "--build", "build", "--config", "Release", "--target", "llama-quantize", "-j", "8"], LOGS / "llama_build.log", cwd=llama_dir, timeout=2400)
    quant_bin = llama_dir / "build" / "bin" / "llama-quantize"
    if not quant_bin.is_file():
        raise RuntimeError(f"llama-quantize binary not found at {quant_bin}")

    qk("STEP GGUF: install gguf/converter deps into main env (proven transformers==5.2.0 + tokenizers pin)")
    run_cwd(
        [uv, "pip", "install", "-qqq", "--python", PY, "gguf", "sentencepiece", "protobuf", "safetensors"],
        LOGS / "gguf_env.log",
        timeout=600,
    )
    run_cwd(
        [uv, "pip", "install", "-qqq", "--python", PY, "--upgrade", "--no-deps", "tokenizers>=0.22.0,<=0.23.0", "transformers==5.2.0"],
        LOGS / "gguf_env.log",
        timeout=600,
    )

    qk("STEP GGUF: run merge_and_export_vision_gguf.py and push public HF GGUF repo")
    cmd = [
        PY,
        str(tools_dst / "merge_and_export_vision_gguf.py"),
        "--adapter", str(RUN_DIR / "lora_adapter"),
        "--base", cfg.get("base_model", "unsloth/Qwen3.5-2B"),
        "--base-revision", cfg.get("base_revision", "fffbc0d8711cf87df6d1f97938c5e50ef94aadc7"),
        "--out-dir", str(gguf_work),
        "--llama-cpp-dir", str(llama_dir),
        "--converter-python", PY,
        "--llama-quantize", str(quant_bin),
        "--main-file-name", cfg["main_file_name"],
        "--mmproj-file-name", cfg["mmproj_file_name"],
        "--push-hf-repo", cfg["hf_gguf_repo"],
    ]
    run_cwd(cmd, WORK / "gguf_export.log", timeout=5400)
    qk(f"GGUF_EXPORT_DONE summary={gguf_work / 'export_summary.json'}")


def main() -> None:
    import traceback

    cfg = globals().get("QK_KAGGLE_CONFIG")
    if not isinstance(cfg, dict):
        raise SystemExit("QK_KAGGLE_CONFIG must be defined before running kaggle_kernel_template")
    try:
        run_kaggle_workflow(cfg)
    except SystemExit:
        raise
    except BaseException:
        print("[QK] KERNEL_FAILED:\n" + traceback.format_exc(), flush=True)
        raise SystemExit(1)


if __name__ == "__main__":
    main()
