#!/usr/bin/env python3
"""Host-side Kaggle driver for QingKa Route 3 full-modality vision LoRA training.

What it does:
1. Generates a self-contained GPU notebook kernel (``enable_gpu: true``,
   ``enable_internet: true``, ``kernel_type: notebook``, private) plus
   ``kernel-metadata.json`` under the gitignored ``build/kaggle_full_vision/``.
2. Packages ``train.jsonl`` / ``val*.jsonl`` / ``manifest.json`` /
   ``user_photos.zip`` (from local ``user_photos/``) and the training/export Python
   scripts into a **private** Kaggle dataset. User photos are NEVER uploaded to a
   public HF repo or public Kaggle dataset.
3. Passes the local Hugging Face token either via Kaggle Secrets (``HF_TOKEN``, when
   present) or via a **separate private secret dataset** containing only
   ``hf_token.txt`` (never committed, never embedded in kernel source or logs).
   Public 222 MB ``dataset/vision_images.zip`` is downloaded straight from HF by
   the kernel at runtime (zero upload from this machine).
4. Uploads datasets (``kaggle datasets create`` / ``version -t -r skip`` without
   ``-u``), verifies ``isPrivate == True``, pushes the kernel
   (``kaggle kernels push -t 43200``) and optionally polls ``--status`` / ``--wait``.

Usage (from repo root):
  python tools/food_lora/kaggle_train_driver.py                  # package + upload + push
  python tools/food_lora/kaggle_train_driver.py --prepare-only    # only write build/kaggle_full_vision/
  python tools/food_lora/kaggle_train_driver.py --status          # one-shot kernel status + HF ckpt info
  python tools/food_lora/kaggle_train_driver.py --status --wait   # poll until terminal state
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
import kaggle_kernel_template as kt  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]

DEFAULT_DATA_DIR = ROOT / "build" / "food_lora_full_vision"
DEFAULT_BUILD_DIR = ROOT / "build" / "kaggle_full_vision"

DEFAULT_HF_CKPT_REPO = "yousa0624/qingka-food-vision-2b-lora-full"
DEFAULT_HF_GGUF_REPO = "yousa0624/qingka-food-vision-2b-gguf"
DEFAULT_LLAMA_CPP_COMMIT = "0376b39f91ade6d482b3a863771cb18114c6fa9e"
DEFAULT_BASE_MODEL = "unsloth/Qwen3.5-2B"
DEFAULT_BASE_REVISION = "fffbc0d8711cf87df6d1f97938c5e50ef94aadc7"
DEFAULT_MACHINE_SHAPE = "NvidiaTeslaT4"

DATASET_FILES_FLAT = (
    "train.jsonl",
    "val.jsonl",
    "val_vision.jsonl",
    "val_text.jsonl",
    "val_user.jsonl",
    "manifest.json",
)
CODE_FILES_FLAT = (
    "train_remote_vision.py",
    "eval_utils.py",
    "food_name_matcher.py",
    "export_vision_text_lora.py",
    "merge_and_export_vision_gguf.py",
)

TERMINAL_STATES = frozenset({"COMPLETE", "ERROR", "CANCELED"})


def slugify(text: str) -> str:
    s = re.sub(r"[^a-zA-Z0-9-]+", "-", text.strip().lower()).strip("-")
    s = re.sub(r"-{2,}", "-", s)
    return s


def read_local_kaggle_env() -> dict[str, str]:
    """Build a child-process env carrying Kaggle credentials (never logged)."""

    env = os.environ.copy()
    env["PYTHONIOENCODING"] = "utf-8"
    if env.get("KAGGLE_USERNAME") and env.get("KAGGLE_KEY"):
        return env
    if env.get("KAGGLE_API_TOKEN"):
        return env

    home = Path.home()
    kg_dir = home / ".kaggle"
    token_file = kg_dir / "access_token"
    if token_file.is_file():
        tok = token_file.read_text(encoding="utf-8").strip()
        if tok:
            env["KAGGLE_API_TOKEN"] = tok
            return env
    if (kg_dir / "kaggle.json").is_file():
        env["KAGGLE_CONFIG_DIR"] = str(kg_dir)
        return env
    return env


def get_kaggle_username(env: dict[str, str] | None = None) -> str | None:
    """Return the authenticated Kaggle username (never prints keys)."""

    env = env or read_local_kaggle_env()
    if env.get("KAGGLE_USERNAME"):
        return env["KAGGLE_USERNAME"]
    try:
        from kaggle.api.kaggle_api_extended import KaggleApi

        # Temporarily apply KAGGLE_API_TOKEN for kaggle 2.x credential discovery.
        prev = os.environ.get("KAGGLE_API_TOKEN")
        if env.get("KAGGLE_API_TOKEN"):
            os.environ["KAGGLE_API_TOKEN"] = env["KAGGLE_API_TOKEN"]
        try:
            api = KaggleApi()
            api.authenticate()
            return api.get_config_value("username")
        finally:
            if prev is None:
                os.environ.pop("KAGGLE_API_TOKEN", None)
            else:
                os.environ["KAGGLE_API_TOKEN"] = prev
    except Exception as exc:
        print(f"[kaggle] 获取用户名失败: {type(exc).__name__}", flush=True)
        return None


def read_local_hf_token() -> str | None:
    for k in ("HF_TOKEN", "HUGGING_FACE_HUB_TOKEN"):
        v = os.environ.get(k, "").strip()
        if v:
            return v
    tok_file = Path.home() / ".cache" / "huggingface" / "token"
    if tok_file.is_file():
        v = tok_file.read_text(encoding="utf-8").strip()
        if v:
            return v
    return None


TRANSIENT_NET_RE = re.compile(
    r"SSLError|SSL_ERROR|EOFError|ConnectionError|ConnectionResetError|ConnectionAbortedError"
    r"|ReadTimeout|ConnectTimeout|TimeoutError|MaxRetryError|ProxyError|ChunkedEncodingError"
    r"|RemoteDisconnected|Temporary failure in name resolution|Connection refused|HTTP 50[234]",
    re.IGNORECASE,
)


def is_transient_error(text: str) -> bool:
    return bool(TRANSIENT_NET_RE.search(text))


def run_kaggle_cli(
    args: list[str],
    env: dict[str, str],
    check: bool = True,
    timeout: int = 1800,
    retries: int = 4,
    retry_sleep: float = 5.0,
) -> str:
    """Run ``python -m kaggle ...`` with redacted stdout/stderr and transient-network retries."""

    cmd = [sys.executable, "-m", "kaggle", *args]
    secrets = [s for s in (env.get("KAGGLE_API_TOKEN"), env.get("KAGGLE_KEY"), os.environ.get("HF_TOKEN")) if s]
    attempt = 0
    while True:
        try:
            proc = subprocess.run(cmd, env=env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
        except subprocess.TimeoutExpired as exc:
            if attempt < retries:
                attempt += 1
                print(f"[kaggle] command timeout; retry {attempt}/{retries} after {retry_sleep:.0f}s", flush=True)
                time.sleep(retry_sleep)
                continue
            raise
        out = kt.redact_text((proc.stdout or "") + ("\n" + proc.stderr if proc.stderr else ""), secrets)
        if proc.returncode != 0 and is_transient_error(out) and attempt < retries:
            attempt += 1
            print(f"[kaggle] transient network/SSL error; retry {attempt}/{retries} after {retry_sleep:.0f}s", flush=True)
            time.sleep(retry_sleep)
            continue
        if check and proc.returncode != 0:
            raise RuntimeError(f"kaggle {' '.join(args[:4])} failed (rc={proc.returncode}):\n{out[-1200:]}")
        return out


def pack_user_photos_zip(user_photos_dir: Path, zip_path: Path) -> int:
    """Zip ``user_photos/`` files as ``user_photos/<rel>`` (matches image path rewrite)."""

    user_photos_dir = Path(user_photos_dir)
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as zf:
        if user_photos_dir.is_dir():
            for p in sorted(user_photos_dir.rglob("*")):
                if p.is_file():
                    rel = p.relative_to(user_photos_dir).as_posix()
                    zf.write(p, f"user_photos/{rel}")
                    count += 1
    return count


def write_dataset_metadata(folder: Path, ref: str, title: str) -> Path:
    meta = {
        "title": title,
        "id": ref,
        "licenses": [{"name": "CC0-1.0"}],
    }
    path = folder / "dataset-metadata.json"
    path.write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return path


def build_kernel_metadata(
    username: str,
    kernel_slug: str,
    data_dataset_ref: str,
    secret_dataset_ref: str | None,
    title: str | None = None,
) -> dict[str, Any]:
    sources = [data_dataset_ref]
    if secret_dataset_ref:
        sources.append(secret_dataset_ref)
    return {
        "id": f"{username}/{kernel_slug}",
        "title": title or "Qingka Full Vision Route3",
        "code_file": "qingka_full_vision.ipynb",
        "language": "python",
        "kernel_type": "notebook",
        "is_private": True,
        "enable_gpu": True,
        "enable_internet": True,
        "machine_shape": DEFAULT_MACHINE_SHAPE,
        "dataset_sources": sources,
        "competition_sources": [],
        "kernel_sources": [],
        "model_sources": [],
    }


def render_kernel_notebook(cfg: dict[str, Any]) -> str:
    """Render a single-cell Kaggle .ipynb embedding config + VM template source."""

    template_src = Path(kt.__file__).read_text(encoding="utf-8")
    template_src = template_src.replace("from __future__ import annotations\n", "", 1)
    tail_marker = 'if __name__ == "__main__":\n    main()'
    if tail_marker not in template_src:
        raise RuntimeError("template entrypoint marker not found")
    template_src = template_src.replace(tail_marker, "main()")
    # json.dumps emits JSON literals (true/false/null) that are NameErrors in Python.
    # Serialize through json.loads(ascii(json_str)) so booleans/null/Unicode are always valid.
    json_payload = json.dumps(cfg, ensure_ascii=False)
    config_line = "import json\nQK_KAGGLE_CONFIG = json.loads(" + ascii(json_payload) + ")\n\n"
    # In a notebook cell __name__ == "__main__", so embed QK_KAGGLE_CONFIG first and
    # invoke main() exactly once via the template's single trailing main() call.
    config_and_src = config_line + template_src + "\n"
    nb = {
        "cells": [
            {
                "id": "qingka-route3-main",
                "cell_type": "code",
                "execution_count": None,
                "metadata": {},
                "outputs": [],
                "source": config_and_src.splitlines(keepends=True),
            }
        ],
        "metadata": {
            "kernelspec": {"display_name": "Python 3", "language": "python", "name": "python3"},
            "language_info": {"name": "python"},
        },
        "nbformat": 4,
        "nbformat_minor": 5,
    }
    return json.dumps(nb, ensure_ascii=False, indent=2) + "\n"


def prepare_local_bundle(
    *,
    data_dir: Path,
    build_dir: Path,
    username: str,
    kernel_slug: str,
    data_dataset_slug: str,
    secret_dataset_slug: str,
    hf_ckpt_repo: str = DEFAULT_HF_CKPT_REPO,
    hf_gguf_repo: str = DEFAULT_HF_GGUF_REPO,
    epochs: float = 2,
    per_device_batch: int = 2,
    grad_accum: int = 4,
    max_seq_length: int = 2048,
    save_steps: int = 50,
    do_export_gguf: bool = True,
    secret_dataset_ref: str | None = None,
    main_file_name: str = "QingKa-Food-Vision-2B-Q4_K_M.gguf",
    mmproj_file_name: str = "QingKa-Food-Vision-2B-mmproj-F16.gguf",
) -> dict[str, Path]:
    """Write dataset/, secret_dataset/ and kernel/ trees under build_dir."""

    data_dir = Path(data_dir)
    if not (data_dir / "train.jsonl").is_file():
        raise FileNotFoundError(f"train.jsonl not found in {data_dir}")

    data_dataset_ref = f"{username}/{data_dataset_slug}"
    secret_ref = secret_dataset_ref or (f"{username}/{secret_dataset_slug}" if secret_dataset_slug else None)
    ds_dir = build_dir / "dataset"
    sec_dir = build_dir / "secret_dataset"
    kern_dir = build_dir / "kernel"
    for d in (ds_dir, sec_dir, kern_dir):
        if d.exists():
            shutil.rmtree(d)
        d.mkdir(parents=True, exist_ok=True)

    for name in DATASET_FILES_FLAT:
        src = data_dir / name
        if src.is_file():
            shutil.copy2(src, ds_dir / name)
    for name in CODE_FILES_FLAT:
        src = ROOT / "tools" / "food_lora" / name
        if not src.is_file():
            raise FileNotFoundError(f"missing code file {src}")
        shutil.copy2(src, ds_dir / name)
    for src, flat_name in (
        (ROOT / "assets" / "seed_foods.json", "seed_foods.json"),
        (ROOT / "lib" / "core" / "data" / "meal_combos.dart", "meal_combos.dart"),
        (ROOT / "lib" / "core" / "models" / "local_model.dart", "local_model.dart"),
    ):
        if src.is_file():
            shutil.copy2(src, ds_dir / flat_name)

    n_user = pack_user_photos_zip(data_dir / "user_photos", ds_dir / "user_photos.zip")
    if n_user == 0:
        print(f"[warn] {data_dir / 'user_photos'} has no photos (user_photos.zip empty)", flush=True)
    write_dataset_metadata(ds_dir, data_dataset_ref, "Qingka Full Vision Data")

    # Private secret dataset holding only hf_token.txt (no trailing newline surprises).
    hf_tok = read_local_hf_token()
    if hf_tok and secret_ref:
        (sec_dir / "hf_token.txt").write_text(hf_tok, encoding="utf-8")
        write_dataset_metadata(sec_dir, secret_ref, "Qingka Route3 HF Secret")

    kernel_cfg = {
        "dataset_ref": data_dataset_ref,
        "secret_dataset_ref": secret_ref or "",
        "hf_ckpt_repo": hf_ckpt_repo,
        "hf_gguf_repo": hf_gguf_repo,
        "epochs": epochs,
        "per_device_batch": per_device_batch,
        "grad_accum": grad_accum,
        "max_seq_length": max_seq_length,
        "save_steps": save_steps,
        "do_export_gguf": do_export_gguf,
        "llama_cpp_commit": DEFAULT_LLAMA_CPP_COMMIT,
        "base_model": DEFAULT_BASE_MODEL,
        "base_revision": DEFAULT_BASE_REVISION,
        "main_file_name": main_file_name,
        "mmproj_file_name": mmproj_file_name,
        "run_dir": "/kaggle/working/qingka_full_vision_run",
    }
    nb_text = render_kernel_notebook(kernel_cfg)
    (kern_dir / "qingka_full_vision.ipynb").write_text(nb_text, encoding="utf-8")
    meta = build_kernel_metadata(username, kernel_slug, data_dataset_ref, secret_ref)
    (kern_dir / "kernel-metadata.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    # Secret hygiene assertion: no token material may appear in dataset or kernel files.
    secrets_to_check = [s for s in (hf_tok, read_local_kaggle_env().get("KAGGLE_API_TOKEN")) if s and len(s) > 8]
    for folder in (ds_dir, kern_dir):
        for p in folder.rglob("*"):
            if p.is_file():
                raw = p.read_bytes()
                for sec in secrets_to_check:
                    if sec.encode("utf-8") in raw:
                        raise RuntimeError(f"secret leaked into {p}")

    return {"dataset_dir": ds_dir, "secret_dataset_dir": sec_dir, "kernel_dir": kern_dir}


def dataset_is_private_and_ready(ref: str) -> tuple[bool, str]:
    """Verify Kaggle dataset privacy via official kagglesdk client (no secret output)."""

    try:
        from kaggle.api.kaggle_api_extended import KaggleApi
        from kagglesdk.datasets.types.dataset_api_service import ApiGetDatasetRequest

        env = read_local_kaggle_env()
        prev_tok = os.environ.get("KAGGLE_API_TOKEN")
        prev_cfg = os.environ.get("KAGGLE_CONFIG_DIR")
        if env.get("KAGGLE_API_TOKEN"):
            os.environ["KAGGLE_API_TOKEN"] = env["KAGGLE_API_TOKEN"]
        if env.get("KAGGLE_CONFIG_DIR"):
            os.environ["KAGGLE_CONFIG_DIR"] = env["KAGGLE_CONFIG_DIR"]
        try:
            api = KaggleApi()
            api.authenticate()
            owner, slug = ref.split("/", 1)
            with api.build_kaggle_client() as client:
                req = ApiGetDatasetRequest()
                req.owner_slug = owner
                req.dataset_slug = slug
                data = client.datasets.dataset_api_client.get_dataset(req).to_dict()
        finally:
            if prev_tok is None:
                os.environ.pop("KAGGLE_API_TOKEN", None)
            else:
                os.environ["KAGGLE_API_TOKEN"] = prev_tok
            if prev_cfg is None:
                os.environ.pop("KAGGLE_CONFIG_DIR", None)
            else:
                os.environ["KAGGLE_CONFIG_DIR"] = prev_cfg
        is_priv = data.get("isPrivate")
        status = data.get("status") or data.get("datasetStatus") or "?"
        return (is_priv is True), f"isPrivate={is_priv} status={status}"
    except Exception as exc:
        return False, f"privacy verification failed: {type(exc).__name__}: {str(exc)[:120]}"


def push_dataset(folder: Path, ref: str, env: dict[str, str]) -> None:
    """Create dataset if missing else create a new version; always PRIVATE, -t -r skip."""

    st = subprocess.run(
        [sys.executable, "-m", "kaggle", "datasets", "status", ref],
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=60,
    )
    if st.returncode != 0:
        print(f"[kaggle] creating PRIVATE dataset {ref} ...", flush=True)
        out = run_kaggle_cli(["datasets", "create", "-p", str(folder), "-t", "-r", "skip", "-q"], env)
    else:
        print(f"[kaggle] updating PRIVATE dataset {ref} ...", flush=True)
        out = run_kaggle_cli(
            ["datasets", "version", "-p", str(folder), "-m", "update route3 data/code", "-t", "-r", "skip", "-q"],
            env,
        )
    print(out.strip()[-600:], flush=True)
    is_priv, detail = dataset_is_private_and_ready(ref)
    print(f"[kaggle] dataset {ref} privacy check: {detail}", flush=True)
    if not is_priv:
        raise RuntimeError(f"Dataset {ref} is NOT private (isPrivate=False); refusing to continue")


def list_remote_checkpoints(repo_id: str) -> dict[str, Any]:
    """List checkpoint-* steps and final/ files on the public HF ckpt repo."""

    info: dict[str, Any] = {"checkpoints": [], "final_files": [], "error": None}
    tok = read_local_hf_token()
    try:
        import requests

        r = requests.get(
            f"https://huggingface.co/api/models/{repo_id}/tree/main?recursive=true&limit=1000",
            headers={"Authorization": f"Bearer {tok}"} if tok else {},
            timeout=20,
        )
        if r.status_code == 200:
            steps = set()
            finals = []
            for item in r.json():
                p = item.get("path", "")
                m = re.match(r"^checkpoint-(\d+)/", p)
                if m:
                    steps.add(int(m.group(1)))
                elif p.startswith("final/"):
                    finals.append(p)
            info["checkpoints"] = sorted(steps)
            info["final_files"] = sorted(finals)
        else:
            info["error"] = f"HTTP {r.status_code}"
    except Exception as exc:
        info["error"] = f"{type(exc).__name__}: {str(exc)[:120]}"
    return info


def print_status_once(kernel_ref: str, hf_ckpt_repo: str, env: dict[str, str]) -> str:
    out = run_kaggle_cli(["kernels", "status", kernel_ref], env, check=False, timeout=60)
    if not re.search(r"Kernel(?:Worker)?Status\.", out, flags=re.IGNORECASE) and is_transient_error(out):
        print(f"[status] transient network/SSL error while polling status; treating as UNKNOWN: {out.strip()[:120]}", flush=True)
        state = "UNKNOWN"
    else:
        state = kt.parse_kernel_status(out)
    print(f"[status] kernel={kernel_ref} state={state} raw={out.strip()[:200]}", flush=True)
    try:
        hf = list_remote_checkpoints(hf_ckpt_repo)
        print(f"[status] HF {hf_ckpt_repo}: checkpoints={hf['checkpoints']} final_files={len(hf['final_files'])}", flush=True)
    except Exception as exc:
        print(f"[status] HF checkpoint lookup transient failure: {type(exc).__name__}", flush=True)
    return state


def download_kernel_output(kernel_ref: str, out_dir: Path, env: dict[str, str]) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    out = run_kaggle_cli(["kernels", "output", kernel_ref, "-p", str(out_dir)], env, check=False, timeout=600)
    print(f"[output] downloaded kernel output to {out_dir} ({out.strip()[-200:]})", flush=True)
    return out_dir


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--username", default=None, help="Kaggle username (auto-detected from credentials by default)")
    p.add_argument("--slug", default="qingka-full-vision-route3", help="Kaggle kernel slug")
    p.add_argument("--dataset-slug", default="qingka-full-vision-data", help="Private training dataset slug")
    p.add_argument("--secret-dataset-slug", default="qingka-route3-hf-secret", help="Private HF-token secret dataset slug")
    p.add_argument("--data-dir", type=Path, default=DEFAULT_DATA_DIR, help="Local built dataset dir")
    p.add_argument("--build-dir", type=Path, default=DEFAULT_BUILD_DIR, help="Gitignored scratch output dir")
    p.add_argument("--hf-ckpt-repo", default=DEFAULT_HF_CKPT_REPO, help="Public HF model repo for checkpoints/adapter")
    p.add_argument("--hf-gguf-repo", default=DEFAULT_HF_GGUF_REPO, help="Public HF model repo for exported GGUF")
    p.add_argument("--epochs", type=float, default=2)
    p.add_argument("--per-device-batch", type=int, default=2)
    p.add_argument("--grad-accum", type=int, default=4)
    p.add_argument("--max-seq-length", type=int, default=2048)
    p.add_argument("--save-steps", type=int, default=50)
    p.add_argument("--no-export-gguf", action="store_true", help="Only train LoRA; skip GGUF merge/export in the same kernel")
    p.add_argument("--timeout-seconds", type=int, default=43200, help="Kaggle kernel session timeout (max 12h = 43200)")
    p.add_argument("--prepare-only", action="store_true", help="Only write build/kaggle_full_vision/, do not upload/push")
    p.add_argument("--status", action="store_true", help="Print kernel status (+ optional --wait) and exit")
    p.add_argument("--wait", action="store_true", help="With --status, poll until terminal state")
    p.add_argument("--poll-interval", type=int, default=120)
    p.add_argument("--skip-upload", action="store_true", help="Skip dataset upload and only push kernel from existing dirs")
    args = p.parse_args(argv)

    env = read_local_kaggle_env()
    username = args.username or get_kaggle_username(env)
    if not username:
        print("未找到 Kaggle 用户名或凭证。请放置 ~/.kaggle/kaggle.json 或设置 KAGGLE_API_TOKEN。", file=sys.stderr)
        return 2
    env["KAGGLE_USERNAME"] = username
    kernel_ref = f"{username}/{args.slug}"
    data_ref = f"{username}/{args.dataset_slug}"
    secret_ref = f"{username}/{args.secret_dataset_slug}"
    has_hf_token = bool(read_local_hf_token())

    if args.status:
        while True:
            state = print_status_once(kernel_ref, args.hf_ckpt_repo, env)
            if state in TERMINAL_STATES:
                download_kernel_output(kernel_ref, args.build_dir / "output", env)
                return 0 if state == "COMPLETE" else 1
            if not args.wait:
                return 0
            time.sleep(max(15, args.poll_interval))

    if not has_hf_token:
        print("未找到 HF token（HF_TOKEN 或 ~/.cache/huggingface/token），无法向公开 HF 仓备份 checkpoint。", file=sys.stderr)
        return 2

    paths = prepare_local_bundle(
        data_dir=args.data_dir,
        build_dir=args.build_dir,
        username=username,
        kernel_slug=args.slug,
        data_dataset_slug=args.dataset_slug,
        secret_dataset_slug=args.secret_dataset_slug,
        hf_ckpt_repo=args.hf_ckpt_repo,
        hf_gguf_repo=args.hf_gguf_repo,
        epochs=args.epochs,
        per_device_batch=args.per_device_batch,
        grad_accum=args.grad_accum,
        max_seq_length=args.max_seq_length,
        save_steps=args.save_steps,
        do_export_gguf=not args.no_export_gguf,
        secret_dataset_ref=secret_ref,
    )
    print(f"[prepare] bundle ready under {args.build_dir} (private dataset dirs + kernel ipynb/metadata)", flush=True)
    if args.prepare_only:
        return 0

    if not args.skip_upload:
        push_dataset(paths["dataset_dir"], data_ref, env)
        push_dataset(paths["secret_dataset_dir"], secret_ref, env)
    else:
        for ref in (data_ref, secret_ref):
            ok, detail = dataset_is_private_and_ready(ref)
            if not ok:
                raise RuntimeError(f"refusing to push kernel referencing non-private dataset {ref}: {detail}")

    push_out = run_kaggle_cli(
        ["kernels", "push", "-p", str(paths["kernel_dir"]), "-t", str(args.timeout_seconds)],
        env,
        timeout=300,
    )
    print(f"[kaggle] kernels push output: {push_out.strip()}", flush=True)
    print(f"[kaggle] kernel slug: https://www.kaggle.com/code/{kernel_ref}", flush=True)
    print(f"[kaggle] poll status: python tools/food_lora/kaggle_train_driver.py --status", flush=True)
    print(f"[kaggle] wait until done: python tools/food_lora/kaggle_train_driver.py --status --wait --poll-interval 180", flush=True)

    # Confirm it leaves the local push stage and enters queued/running (do not block for hours).
    deadline = time.time() + 180
    while time.time() < deadline:
        state = print_status_once(kernel_ref, args.hf_ckpt_repo, env)
        if state in ("QUEUED", "RUNNING", "COMPLETE"):
            return 0
        if state in TERMINAL_STATES:
            print(f"[warn] kernel entered terminal state {state} right after push; check logs above.", file=sys.stderr)
            download_kernel_output(kernel_ref, args.build_dir / "output", env)
            return 1
        time.sleep(15)
    print("[warn] kernel status still UNKNOWN after 3 min; run --status to poll manually.", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
