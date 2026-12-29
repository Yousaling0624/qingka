#!/usr/bin/env python3
"""Resilient local driver for training QingKa's DB-aligned vision LoRA on Colab.

Keeps a Colab GPU session alive with periodic heartbeats, uploads the dataset
(resumable 2 MB parts with per-part retry), launches ``train_remote_vision.py`` detached on the VM,
mirrors checkpoints every 50 steps to a PUBLIC Hugging Face repo, automatically
rebuilds the session and resumes from the latest HF checkpoint when Colab reclaims
the VM (up to ``--max-reconnects`` times, default 6), and downloads final
artifacts (falling back to HF ``final/`` if the VM download fails).

Security:
  * Reads ``HF_TOKEN`` from env or ``~/.cache/huggingface/token`` — never prints it.
  * Passes ``HF_TOKEN`` to the remote process via a local temp file fed over
    ``colab exec`` stdin (never on argv, never in ``colab --env`` or logs).
  * Creates/keeps all Hugging Face repos with ``private=False`` (public open source).

Usage (from repo root, Windows PowerShell or Git Bash):
    python tools/food_lora/colab_train_driver.py
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Iterable
from urllib.parse import quote, urlencode

REPO_ROOT = Path(__file__).resolve().parents[2]
ROOT = REPO_ROOT
TOOLS_DIR = ROOT / "tools" / "food_lora"
DATA_DIR_LOCAL = ROOT / "build" / "food_lora_db_aligned"
IMAGES_ZIP_LOCAL = (
    ROOT
    / ".claude"
    / "worktrees"
    / "eloquent-colden-19d5d3"
    / "build"
    / "cfn_vision_full"
    / "vision_images.zip"
)

DEFAULT_SESSION = "qingka-db-lora"
FULL_VISION_SESSION = "qingka-full-vision"
DEFAULT_HF_CKPT_REPO = "yousa0624/qingka-food-db-aligned-lora"
FULL_VISION_HF_CKPT_REPO = "yousa0624/qingka-food-vision-2b-lora-full"
# Public repo that already hosts dataset/vision_images.zip (donor for fast
# cross-repo reuse when training switches to a new checkpoint repo).
VISION_IMAGES_DONOR_REPO = DEFAULT_HF_CKPT_REPO
# Non-quantized Qwen3.5-2B base model id (not 4-bit); keep matching launch_train.py.
BASE_MODEL_ID = "Qwen" + "/" + "Qwen3.5" + "-" + "2B"

REMOTE_REPO_DIR = "/content/qingka"
REMOTE_DATA_DIR = "/content/db_lora_data"
REMOTE_IMAGES_DIR = "/content/vision_images"
REMOTE_RUN_DIR = "/content/qingka_vision_run"
REMOTE_RUN_DIR_FULL_VISION = "/content/qingka_vision_full_run"
REMOTE_LOG = "/content/train.log"
REMOTE_SCRIPT = f"{REMOTE_REPO_DIR}/tools/food_lora/train_remote_vision.py"
REMOTE_TOKEN_FILE = "/tmp/.qk_hf_token"

HEARTBEAT_INTERVAL_SEC = 120.0
MAX_RECONNECTS = 6
PART_SIZE_BYTES = 2 * 1024 * 1024
CHUNKED_UPLOAD_THRESHOLD_BYTES = 2 * 1024 * 1024
HF_IMAGES_ZIP_PATH = "dataset/vision_images.zip"
REMOTE_IMAGES_ZIP_CACHE = "/content/.hf_images_cache"
UPLOAD_MAX_ATTEMPTS = 4
UPLOAD_CONNECT_TIMEOUT_SEC = 20.0
UPLOAD_READ_TIMEOUT_SEC = 300.0

RETRYABLE_UPLOAD_MARKERS = (
    "timeout",
    "timed out",
    "connection aborted",
    "connection reset",
    "connectionerror",
    "remotedisconnected",
    "incomplete read",
    "broken pipe",
    "sslerror",
    "proxyerror",
    "bad gateway",
    "service unavailable",
    "gateway timeout",
    "http 429",
    "http 500",
    "http 502",
    "http 503",
    "http 504",
    " 429",
    " 502",
    " 503",
    " 504",
)

DATA_FILES = (
    "train.jsonl",
    "val.jsonl",
    "val_vision.jsonl",
    "val_text.jsonl",
    "val_user.jsonl",
    "manifest.json",
    "alignment_report.json",
)

REPO_ASSETS = (
    ("assets/seed_foods.json", "assets/seed_foods.json"),
    ("lib/core/data/meal_combos.dart", "lib/core/data/meal_combos.dart"),
)


# ---------------------------------------------------------------------------
# Pure helpers (unit-testable without Colab/HF).
# ---------------------------------------------------------------------------


def sanitize_text(text: str, secrets: Iterable[str] = ()) -> str:
    out = str(text or "")
    for s in secrets:
        if s and len(s) >= 6:
            out = out.replace(s, "***REDACTED***")
    return out


def find_colab_cli(explicit: str | None = None) -> str:
    if explicit:
        return explicit
    env_val = os.environ.get("QK_COLAB_BIN", "").strip()
    if env_val:
        return env_val
    on_path = shutil.which("colab") or shutil.which("colab.exe")
    if on_path:
        return on_path
    for name in ("colab.exe", "colab"):
        candidate = Path.home() / ".local" / "bin" / name
        if candidate.is_file():
            return str(candidate)
    raise FileNotFoundError(
        "colab CLI not found on PATH or ~/.local/bin/colab.exe; "
        "install with `uv tool install google-colab-cli`"
    )


def read_hf_token(env: dict[str, str] | None = None, token_file: Path | None = None) -> str:
    env = os.environ if env is None else env
    tok = env.get("HF_TOKEN", "").strip()
    if tok:
        return tok
    path = token_file or (Path.home() / ".cache" / "huggingface" / "token")
    if path.is_file():
        return path.read_text(encoding="utf-8").strip()
    return ""


def make_public_repo(api: Any, repo_id: str, token: str) -> None:
    """Create ``repo_id`` with ``private=False`` and force visibility public."""
    api.create_repo(
        repo_id=repo_id,
        repo_type="model",
        private=False,
        exist_ok=True,
        token=token or None,
    )
    if hasattr(api, "update_repo_settings"):
        api.update_repo_settings(
            repo_id=repo_id, repo_type="model", private=False, token=token or None
        )
    info = api.repo_info(repo_id=repo_id, repo_type="model", token=token or None)
    if getattr(info, "private", False):
        raise RuntimeError(f"HF repo {repo_id} is private; driver requires public repos")


def remote_has_files_probe(remote_dir: str, expected: dict[str, int]) -> str:
    """Python snippet checking whether ``remote_dir`` already holds the expected files."""
    expected_lit = json.dumps(expected)
    return f"""
import pathlib, json, hashlib
d = pathlib.Path({remote_dir!r})
expected = json.loads({expected_lit!r})
ok = all((d / k).is_file() and (d / k).stat().st_size == v for k, v in expected.items())
print("DATA_PRESENT" if ok else "DATA_MISSING")
"""


def part_upload_plan(remote_part_sizes: dict[str, int], total_parts: int, expected_part_sizes: list[int]) -> list[int]:
    todo = []
    for i in range(total_parts):
        name = f"part_{i:04d}.bin"
        if remote_part_sizes.get(name) != expected_part_sizes[i]:
            todo.append(i)
    return todo


def is_retryable_upload_error(message: str) -> bool:
    low = str(message or "").lower()
    if any(code in low for code in ("401", "403", "unauthorized", "forbidden")):
        return False
    return any(m in low for m in RETRYABLE_UPLOAD_MARKERS)


def parse_status_output(text: str) -> dict[str, Any]:
    info: dict[str, Any] = {"raw": text.strip()}
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        if "QK_ALL_DONE" in line or "[QK] ALL_DONE" in line:
            info["done"] = True
        if "[QK] FAILED" in line or "FAILED:" in line:
            info["failed"] = True
        m = re.search(r"TRAIN_BEGIN total_steps=(\d+)", line)
        if m:
            info["total_steps"] = int(m.group(1))
        m = re.search(r"step=(\d+)(?:/(\d+))?", line)
        if m and "step" not in info:
            info["step"] = int(m.group(1))
            if m.group(2):
                info["total_steps"] = int(m.group(2))
        m = re.search(r"loss=([0-9.]+)", line)
        if m and "loss" not in info:
            info["loss"] = float(m.group(1))
        m = re.search(r"HF_CKPT_SYNCED step=(\d+)", line)
        if m:
            info["hf_synced_step"] = int(m.group(1))
        if line.startswith("GPU_MEM "):
            info["gpu_mem"] = line[len("GPU_MEM ") :].strip()
        if line.startswith("PS_ALIVE "):
            info["process_alive"] = line.split()[1] == "1"
    if info.get("done"):
        info["process_alive"] = False
    return info


# Remote heartbeat snippet: reads tail of train.log, GPU memory and checks process.
HEARTBEAT_CODE = r"""
import pathlib, subprocess
p = pathlib.Path('/content/train.log')
text = p.read_text(encoding='utf-8', errors='replace') if p.exists() else ''
lines = [l for l in text.splitlines() if ('[QK]' in l or 'TRAIN_BEGIN' in l)]
tail = lines[-25:]
for l in tail:
    print(l[-400:])
done = any('ALL_DONE' in l for l in lines)
failed = any('[QK] FAILED' in l for l in lines)
ps = subprocess.run(['ps', '-eo', 'comm,args'], capture_output=True, text=True)
alive = 0
for row in ps.stdout.splitlines():
    cols = row.strip().split(None, 1)
    if len(cols) == 2 and cols[0].startswith('python') and 'train_remote_vision.py' in cols[1] and 'ps -eo' not in cols[1]:
        alive = 1
        break
if done or failed:
    alive = 0
print(f'PS_ALIVE {alive}')
sm = subprocess.run(['nvidia-smi', '--query-gpu=memory.used,memory.total', '--format=csv,noheader'], capture_output=True, text=True)
print('GPU_MEM ' + (sm.stdout.strip().splitlines()[0] if sm.stdout.strip() else 'unknown'))
"""


# ---------------------------------------------------------------------------
# Chunked uploader (idempotent parts so reconnects never duplicate bytes).
# ---------------------------------------------------------------------------


class PartUploader:
    """Upload files to a Colab session via the Jupyter Contents API in 2 MB parts."""

    def __init__(
        self,
        session_state: Any,
        log: Callable[[str], None] = print,
        sleep: Callable[[float], None] = time.sleep,
    ):
        self.session = session_state
        self.log = log
        self.sleep = sleep
        self._ensured_dirs: set[str] = set()

    def _request_once(self, method: str, remote_path: str, **kwargs):
        quoted = quote(remote_path.strip("/"), safe="/")
        url = f"{self.session.url.rstrip('/')}/api/contents/{quoted}"
        params = {
            "authuser": "0",
            "colab-runtime-proxy-token": self.session.token,
        }
        params.update(kwargs.pop("params", {}) or {})
        if params:
            url = f"{url}?{urlencode(params)}"
        timeout = kwargs.pop("timeout", (UPLOAD_CONNECT_TIMEOUT_SEC, UPLOAD_READ_TIMEOUT_SEC))
        if isinstance(timeout, (tuple, list)):
            timeout = max(t for t in timeout if t is not None)
        headers = dict(kwargs.pop("headers", {}) or {})
        body = kwargs.pop("data", None)
        if "json" in kwargs and kwargs["json"] is not None:
            body = json.dumps(kwargs.pop("json")).encode("utf-8")
            headers.setdefault("Content-Type", "application/json")
        req = urllib.request.Request(url, data=body, headers=headers, method=method.upper())
        # urllib.request.urlopen 默认通过 getproxies() 读取 HTTP_PROXY/HTTPS_PROXY 环境变量。
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                status = resp.status
                raw = resp.read()
        except urllib.error.HTTPError as exc:
            status = exc.code
            raw = exc.read()
        except Exception as exc:
            raise ColabError(
                f"contents API {method} {remote_path} network error: {type(exc).__name__}: {exc}"
            ) from exc
        if status == 404:
            return None, 404
        if status in (401, 403):
            raise RuntimeError(f"HTTP {status} (session disconnected)")
        if status in (429, 500, 502, 503, 504):
            raise ColabError(f"HTTP {status} on {method} {remote_path}")
        if status == 204 or method.upper() == "DELETE" or not raw:
            return None, status
        try:
            return json.loads(raw.decode("utf-8")), status
        except Exception as exc:
            raise ColabError(f"invalid JSON from contents API on {method} {remote_path}: {exc}") from exc

    def _request(self, method: str, remote_path: str, **kwargs):
        for attempt in range(UPLOAD_MAX_ATTEMPTS):
            try:
                return self._request_once(method, remote_path, **kwargs)
            except Exception as exc:
                if isinstance(exc, RuntimeError) and not isinstance(exc, ColabError):
                    raise
                if attempt == UPLOAD_MAX_ATTEMPTS - 1 or not is_retryable_upload_error(str(exc)):
                    raise
                self.sleep(2 * (attempt + 1))

    def get_size(self, remote_path: str) -> int | None:
        data, code = self._request("GET", remote_path, params={"content": "0"})
        if code == 404 or not isinstance(data, dict):
            return None
        return data.get("size")

    def ensure_remote_dir(self, remote_dir: str) -> None:
        """Create ``remote_dir`` (and missing ancestors) via Contents API.

        Jupyter Contents PUT/POST does NOT create parent directories and returns
        HTTP 500 ``[Errno 2] No such file or directory`` when they are missing.
        ``POST`` with ``type=directory`` also ignores ``name`` and creates
        ``Untitled Folder``, so create each segment explicitly with ``PUT``.
        """
        norm = "/" + remote_dir.strip("/")
        if not norm or norm == "/":
            return
        if norm in self._ensured_dirs:
            return
        parts = norm.strip("/").split("/")
        cur = ""
        for seg in parts:
            cur = f"{cur}/{seg}"
            if cur in self._ensured_dirs:
                continue
            data, code = self._request("GET", cur, params={"content": "0"})
            if isinstance(data, dict) and data.get("type") == "directory":
                self._ensured_dirs.add(cur)
                continue
            if isinstance(data, dict) and data.get("type") not in (None, "directory"):
                raise ColabError(f"expected directory at {cur}, got {data.get('type')}")
            _, put_code = self._request(
                "PUT",
                cur,
                json={"name": seg, "path": cur, "type": "directory"},
            )
            if put_code not in (200, 201):
                raise ColabError(f"create directory {cur} failed HTTP {put_code}")
            self._ensured_dirs.add(cur)

    def put_bytes(self, remote_path: str, raw: bytes) -> None:
        parent = remote_path.strip("/").rsplit("/", 1)[0] if "/" in remote_path.strip("/") else ""
        if parent:
            self.ensure_remote_dir(parent)
        payload = {
            "name": remote_path.split("/")[-1],
            "path": remote_path,
            "type": "file",
            "format": "base64",
            "content": base64.b64encode(raw).decode("ascii"),
            "chunk": 1,
        }
        for attempt in range(UPLOAD_MAX_ATTEMPTS):
            try:
                _, code = self._request_once("PUT", remote_path, json=payload)
                if code in (200, 201):
                    return
                raise ColabError(f"PUT {remote_path} failed HTTP {code}")
            except Exception as exc:
                if isinstance(exc, RuntimeError) and not isinstance(exc, ColabError):
                    raise
                if attempt == UPLOAD_MAX_ATTEMPTS - 1 or not is_retryable_upload_error(str(exc)):
                    raise
                self.log(
                    f"[upload] retry {remote_path} ({attempt + 2}/{UPLOAD_MAX_ATTEMPTS}): {str(exc)[:120]}"
                )
                self.sleep(2 * (attempt + 1))

    def list_remote_part_sizes(self, parts_dir: str) -> dict[str, int]:
        data, code = self._request("GET", parts_dir, params={"content": "1"})
        if code == 404 or not isinstance(data, dict):
            return {}
        out: dict[str, int] = {}
        for item in data.get("content") or []:
            if item.get("type") == "file":
                key = item.get("name") or Path(item.get("path", "")).name
                out[key] = int(item.get("size") or 0)
        return out

    def upload_file(self, local: Path, remote: str) -> None:
        local = Path(local)
        total = local.stat().st_size
        n_parts = max(1, (total + PART_SIZE_BYTES - 1) // PART_SIZE_BYTES)
        part_sizes = [
            min(PART_SIZE_BYTES, total - i * PART_SIZE_BYTES) for i in range(n_parts)
        ]
        parts_dir = remote + ".parts"
        sizes = self.list_remote_part_sizes(parts_dir)
        todo = part_upload_plan(sizes, n_parts, part_sizes)
        sha256 = hashlib.sha256()
        with local.open("rb") as f:
            while chunk := f.read(8 * 1024 * 1024):
                sha256.update(chunk)
        digest = sha256.hexdigest()
        meta_path = remote + ".parts.json"
        if not todo:
            _, code = self._request("GET", meta_path)
            if code == 200:
                self.log(f"[upload] skip {local.name} (all {n_parts} parts present)")
                return

        for idx_pos, i in enumerate(todo, 1):
            with local.open("rb") as f:
                f.seek(i * PART_SIZE_BYTES)
                chunk = f.read(part_sizes[i])
            remote_part = f"{parts_dir}/part_{i:04d}.bin"
            self.put_bytes(remote_part, chunk)
            if idx_pos % 10 == 0 or idx_pos == len(todo):
                self.log(
                    f"[upload] {local.name} parts {idx_pos}/{len(todo)} "
                    f"(total {n_parts})"
                )

        manifest = json.dumps(
            {
                "target": remote,
                "size": total,
                "sha256": digest,
                "parts": [f"{parts_dir}/part_{i:04d}.bin" for i in range(n_parts)],
            }
        ).encode("utf-8")
        self.put_bytes(meta_path, manifest)


# ---------------------------------------------------------------------------
# Colab CLI wrapper
# ---------------------------------------------------------------------------


class ColabError(RuntimeError):
    pass


class SessionLostError(ColabError):
    pass


def is_session_lost(message: str, returncode: int | None = None) -> bool:
    low = (message or "").lower()
    markers = (
        "appears to be lost",
        "cleaning up",
        "session not found",
        "http 401",
        "http 404",
        " 404",
        " 401",
        "unauthorized",
        "no active sessions",
        "session '",
        "not found in",
    )
    if any(m in low for m in ("appears to be lost", "cleaning up", "session not found", "unauthorized")):
        return True
    if "404" in low or "401" in low:
        return True
    return False


def load_session_state(name: str, state_file: Path | None = None) -> Any | None:
    state_file = state_file or (Path.home() / ".config" / "colab-cli" / "sessions.json")
    if not state_file.is_file():
        return None
    try:
        data = json.loads(state_file.read_text(encoding="utf-8"))
        entry = data.get(name)
        if not entry:
            return None
        # Use a tiny duck-typed object instead of importing colab_cli (which may
        # not be installed into the driver interpreter).
        class _S:
            pass

        s = _S()
        for k, v in entry.items():
            setattr(s, k, v)
        return s
    except Exception:
        return None


@dataclass
class DriverConfig:
    session_name: str = DEFAULT_SESSION
    hf_ckpt_repo: str = DEFAULT_HF_CKPT_REPO
    hf_token: str = ""
    data_dir: Path = DATA_DIR_LOCAL
    images_zip: Path = IMAGES_ZIP_LOCAL
    log_path: Path = DATA_DIR_LOCAL / "driver.log"
    colab_bin: str = "colab"
    heartbeat_interval: float = HEARTBEAT_INTERVAL_SEC
    max_reconnects: int = MAX_RECONNECTS
    save_steps: int = 50
    epochs: float = 2.0
    finetune_vision: bool = False
    exec_timeout: float = 90.0
    stop_session_on_success: bool = False
    per_device_batch: int = 2
    grad_accum: int = 4
    remote_run_dir: str | None = None

    def __post_init__(self) -> None:
        if not self.remote_run_dir:
            self.remote_run_dir = (
                REMOTE_RUN_DIR_FULL_VISION if self.finetune_vision else REMOTE_RUN_DIR
            )


@dataclass
class DriverDeps:
    """Injectable side-effect boundaries so unit tests run offline."""

    runner: Callable[..., subprocess.CompletedProcess] = subprocess.run
    sleep: Callable[[float], None] = time.sleep
    hf_api_factory: Callable[[str], Any] | None = None
    downloader: Callable[..., Any] | None = None
    uploader_factory: Callable[[Any, Callable[[str], None]], Any] = PartUploader


def default_hf_api_factory(token: str):
    from huggingface_hub import HfApi

    return HfApi(token=token or None)


class ColabDriver:
    def __init__(self, config: DriverConfig, deps: DriverDeps | None = None):
        self.cfg = config
        self.deps = deps or DriverDeps()
        self._hf_api = None
        self._log_file = None
        self._heartbeat_path: Path | None = None

    # ---- logging ----
    def log(self, msg: str) -> None:
        clean = sanitize_text(msg, [self.cfg.hf_token])
        stamp = time.strftime("%Y-%m-%d %H:%M:%S")
        line = f"[{stamp}] {clean}"
        print(line, flush=True)
        if self._log_file is not None:
            self._log_file.write(line + "\n")
            self._log_file.flush()

    def close(self) -> None:
        if self._log_file is not None:
            self._log_file.close()
            self._log_file = None
        if self._heartbeat_path is not None:
            try:
                self._heartbeat_path.unlink(missing_ok=True)
            except OSError:
                pass

    # ---- subprocess wrappers ----
    def _base_env(self) -> dict[str, str]:
        env = dict(os.environ)
        env["PYTHONIOENCODING"] = "utf-8"
        env["MSYS_NO_PATHCONV"] = "1"
        env["PYTHONUTF8"] = "1"
        return env

    def _run_colab(
        self,
        args: list[str],
        *,
        input_text: str | None = None,
        timeout: float = 180.0,
    ) -> subprocess.CompletedProcess:
        cmd = [self.cfg.colab_bin, *args]
        try:
            return self.deps.runner(
                cmd,
                input=input_text,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=timeout,
                env=self._base_env(),
            )
        except subprocess.TimeoutExpired as exc:
            raise SessionLostError(f"colab {' '.join(args[:2])} timed out") from exc
        except FileNotFoundError as exc:
            raise ColabError(f"colab binary missing: {self.cfg.colab_bin}") from exc

    def _exec_code(
        self, code: str, *, timeout: float | None = None, check: bool = True
    ) -> str:
        res = self._run_colab(
            ["exec", "-s", self.cfg.session_name, "--timeout", str(timeout or self.cfg.exec_timeout)],
            input_text=code,
            timeout=(timeout or self.cfg.exec_timeout) + 60.0,
        )
        out = (res.stdout or "") + (res.stderr or "")
        if res.returncode != 0:
            if is_session_lost(out, res.returncode):
                raise SessionLostError(sanitize_text(out[-500:], [self.cfg.hf_token]))
            if check:
                raise ColabError(
                    f"colab exec rc={res.returncode}: "
                    + sanitize_text(out[-600:], [self.cfg.hf_token])
                )
        return out

    def _get_uploader(self):
        s = load_session_state(self.cfg.session_name)
        if s is None or not getattr(s, "url", None):
            raise SessionLostError("no local session state for chunked upload")
        return self.deps.uploader_factory(s, self.log)

    def _upload_chunked(self, local: Path, remote: str) -> None:
        """Upload via resumable 2 MB parts, then assemble the target file on the VM."""
        uploader = self._get_uploader()
        uploader.upload_file(local, remote)
        meta_remote = remote + ".parts.json"
        assemble_code = f"""
import pathlib, json, hashlib
meta_p = pathlib.Path({meta_remote!r})
parts_meta = json.loads(meta_p.read_text())
target = pathlib.Path({remote!r})
expected_size = parts_meta['size']
expected_sha = parts_meta['sha256']
if target.exists() and target.stat().st_size == expected_size:
    h = hashlib.sha256(target.read_bytes()).hexdigest()
else:
    h = ''
if h != expected_sha:
    tmp = target.with_name(target.name + '.assembling')
    with tmp.open('wb') as out:
        for rp in parts_meta['parts']:
            p = pathlib.Path(rp)
            data = p.read_bytes()
            out.write(data)
    th = hashlib.sha256(tmp.read_bytes()).hexdigest()
    assert tmp.stat().st_size == expected_size and th == expected_sha, (tmp.stat().st_size, th)
    tmp.replace(target)
print('ASSEMBLED_OK', target.stat().st_size)
"""
        for attempt in range(3):
            out = self._exec_code(assemble_code, timeout=600, check=False)
            if "ASSEMBLED_OK" in out:
                return
            if is_session_lost(out):
                raise SessionLostError(sanitize_text(out[-300:], [self.cfg.hf_token]))
            self.deps.sleep(3 * (attempt + 1))
        raise ColabError(f"failed to assemble uploaded parts into {remote}")

    def _upload_small(self, local: Path, remote: str) -> None:
        local = Path(local)
        size = local.stat().st_size if local.is_file() else 0
        if size > CHUNKED_UPLOAD_THRESHOLD_BYTES:
            self.log(
                f"[upload] {local.name} is {size / (1024 * 1024):.1f} MB (>2 MB), using chunked upload"
            )
            self._upload_chunked(local, remote)
            return
        last_err = ""
        for attempt in range(UPLOAD_MAX_ATTEMPTS):
            try:
                res = self._run_colab(
                    ["upload", "-s", self.cfg.session_name, str(local), remote],
                    timeout=300,
                )
            except (SessionLostError, subprocess.TimeoutExpired) as exc:
                # Local subprocess timeout raises SessionLostError without session-lost markers; retry that.
                if (
                    not isinstance(exc, SessionLostError) or not is_session_lost(str(exc))
                ) and attempt < UPLOAD_MAX_ATTEMPTS - 1:
                    last_err = str(exc)
                    self.deps.sleep(2 * (attempt + 1))
                    continue
                raise
            out = (res.stdout or "") + (res.stderr or "")
            if res.returncode == 0:
                return
            if is_session_lost(out, res.returncode):
                raise SessionLostError(sanitize_text(out[-300:], [self.cfg.hf_token]))
            last_err = sanitize_text(out[-300:], [self.cfg.hf_token])
            if attempt < UPLOAD_MAX_ATTEMPTS - 1 and (
                is_retryable_upload_error(last_err) or "timed out" in last_err.lower()
            ):
                self.log(
                    f"[upload] retry {local.name} ({attempt + 2}/{UPLOAD_MAX_ATTEMPTS}): {last_err[-120:]}"
                )
                self.deps.sleep(2 * (attempt + 1))
                continue
            break
        raise ColabError(f"colab upload {local.name} failed after retries: {last_err}")

    def _download_remote(self, remote: str, local: Path) -> bool:
        local.parent.mkdir(parents=True, exist_ok=True)
        tmp = local.with_name(local.name + f".part.{uuid.uuid4().hex[:6]}")
        try:
            res = self._run_colab(
                ["download", "-s", self.cfg.session_name, remote, str(tmp)],
                timeout=900,
            )
            if res.returncode == 0 and tmp.is_file() and tmp.stat().st_size > 0:
                os.replace(tmp, local)
                return True
            return False
        except Exception:
            return False
        finally:
            tmp.unlink(missing_ok=True)

    # ---- git hygiene ----
    def check_git_clean(self) -> None:
        res = self.deps.runner(
            ["git", "status", "--porcelain"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            cwd=str(ROOT),
        )
        dirty = [l for l in (res.stdout or "").splitlines() if l.strip() and not l.startswith("?? build/")]
        if dirty:
            self.log(f"[git] working tree has uncommitted entries: {len(dirty)}")
        else:
            self.log("[git] working tree clean (build/ ignored)")

    # ---- session lifecycle ----
    def ensure_public_hf(self) -> None:
        if not self.cfg.hf_ckpt_repo:
            return
        factory = self.deps.hf_api_factory or default_hf_api_factory
        self._hf_api = factory(self.cfg.hf_token)
        make_public_repo(self._hf_api, self.cfg.hf_ckpt_repo, self.cfg.hf_token)
        self.log(f"[hf] public repo verified: {self.cfg.hf_ckpt_repo} (private=False)")

    def session_exists_in_cli(self) -> bool:
        res = self._run_colab(["sessions"], timeout=60)
        out = (res.stdout or "") + (res.stderr or "")
        return f"[{self.cfg.session_name}]" in out

    def ensure_session(self, force_new: bool = False) -> None:
        if force_new or not self.session_exists_in_cli():
            if self.session_exists_in_cli() is False and not force_new:
                self.log(f"[colab] session '{self.cfg.session_name}' not active; creating T4 session")
            else:
                self.log(f"[colab] stopping stale session '{self.cfg.session_name}' and recreating")
                self._run_colab(["stop", "-s", self.cfg.session_name], timeout=60)
                self.deps.sleep(5)
            for attempt in range(3):
                res = self._run_colab(
                    ["new", "-s", self.cfg.session_name, "--gpu", "T4"], timeout=300
                )
                if res.returncode == 0:
                    self.log(f"[colab] session READY ({self.cfg.session_name})")
                    return
                out = (res.stdout or "") + (res.stderr or "")
                self.log(f"[colab] new attempt {attempt + 1} failed: {sanitize_text(out[-250:], [self.cfg.hf_token])}")
                self.deps.sleep(15 * (attempt + 1))
            raise ColabError(f"could not allocate Colab T4 session after retries")

    # ---- environment & data setup ----
    def _run_dir(self) -> str:
        return str(self.cfg.remote_run_dir or REMOTE_RUN_DIR)

    def ensure_env_and_scripts(self) -> None:
        run_dir = self._run_dir()
        qk_repo = Path(REMOTE_REPO_DIR)
        setup_code = f"""
import pathlib, subprocess, sys
script = pathlib.Path({REMOTE_SCRIPT!r})
flag = pathlib.Path('/content/.qk_env_ready')
def mark():
    flag.write_text('1')
if not script.is_file():
    print('NEED_SCRIPTS')
elif not flag.is_file():
    print('NEED_INSTALL')
else:
    try:
        import torch, transformers, trl, unsloth
        print('ENV_OK')
    except Exception as e:
        print('NEED_INSTALL')
"""
        out = self._exec_code(setup_code, check=False)
        if "ENV_OK" in out:
            self.log("[vm] environment already installed, skipping install")

        # Always push latest scripts + small repo assets (small, fast).
        tools_remote = f"{REMOTE_REPO_DIR}/tools/food_lora"
        assets_remote = f"{REMOTE_REPO_DIR}/assets"
        combos_remote = f"{REMOTE_REPO_DIR}/lib/core/data"
        self._exec_code(
            f"import pathlib\nfor p in [{tools_remote!r}, {assets_remote!r}, {combos_remote!r}, {REMOTE_DATA_DIR!r}, {run_dir!r}, {REMOTE_IMAGES_DIR!r}, {run_dir + '/checkpoints'!r}]:\n    pathlib.Path(p).mkdir(parents=True, exist_ok=True)\nprint('DIRS_OK')",
            check=False,
        )
        for name in ("train_remote_vision.py", "eval_utils.py", "food_name_matcher.py"):
            self._upload_small(TOOLS_DIR / name, f"{tools_remote}/{name}")
        for rel_local, rel_remote in REPO_ASSETS:
            src = ROOT / rel_local
            if src.is_file():
                self._upload_small(src, f"{REMOTE_REPO_DIR}/{rel_remote}")

        if "ENV_OK" not in out:
            self.log("[vm] installing training dependencies (first time on this VM)...")
            install_code = """
import subprocess
script = r'''
set -e
python -m pip install -qq --upgrade uv huggingface_hub
uv pip install --system --upgrade "torch==2.8.0" "triton>=3.3.0" torchvision "torchaudio==2.8.0" bitsandbytes "xformers==0.0.32.post2"
uv pip install --system --no-deps "torchcodec==0.7.0"
uv pip install --system --no-deps "tokenizers>=0.22.0,<=0.23.0" "trl==0.22.2" "transformers==5.2.0" "accelerate>=1.6.0" "peft>=0.15.0" "unsloth" "unsloth_zoo"
uv pip install --system datasets sentencepiece protobuf pillow numpy
echo INSTALL_PACKAGES_DONE
'''
log = open('/content/install.log', 'w', buffering=1)
proc = subprocess.Popen(['bash', '-c', script], stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
print('INSTALL_PID', proc.pid)
"""
            self._exec_code(install_code, timeout=90, check=False)
            deadline = time.time() + 1800
            while time.time() < deadline:
                self.deps.sleep(30)
                st = self._exec_code(
                    """
import pathlib
p = pathlib.Path('/content/install.log')
t = p.read_text(encoding='utf-8', errors='replace') if p.exists() else ''
print('INSTALL_DONE_FLAG' if 'INSTALL_PACKAGES_DONE' in t else 'INSTALL_RUNNING')
print(t[-300:])
""",
                    check=False,
                )
                if "INSTALL_DONE_FLAG" in st:
                    break
                self.log("[vm] still installing packages...")
            else:
                raise ColabError("package installation timed out after 30 min")
            self._exec_code(
                "import pathlib; pathlib.Path('/content/.qk_env_ready').write_text('1'); print('MARKED_ENV_READY')"
            )
            self.log("[vm] dependency installation complete")

    def _local_images_sha256(self, zip_path: Path) -> str | None:
        """Compute local zip SHA-256 once per (path, size, mtime)."""
        try:
            st = zip_path.stat()
            key = (str(zip_path.resolve()), st.st_size, st.st_mtime_ns)
        except OSError:
            return None
        cache = getattr(self, "_zip_sha_cache", None)
        if cache is not None and cache[0] == key:
            return cache[1]
        h = hashlib.sha256()
        with zip_path.open("rb") as fh:
            while chunk := fh.read(8 * 1024 * 1024):
                h.update(chunk)
        digest = h.hexdigest()
        self._zip_sha_cache = (key, digest)
        return digest

    @staticmethod
    def _entry_lfs_sha(entry: Any) -> str | None:
        lfs = getattr(entry, "lfs", None)
        sha = getattr(lfs, "sha256", None) if lfs is not None else None
        if not sha:
            oid = getattr(entry, "oid", None)
            # Plain LFS pointer oid (sha256 hex) is 64 hex chars.
            if isinstance(oid, str) and len(oid) == 64:
                sha = oid
        return str(sha).lower() if sha else None

    def _remote_zip_info(self, api: Any, repo_id: str) -> tuple[int | None, str | None]:
        """Return ``(size, lfs_sha256)`` for HF_IMAGES_ZIP_PATH in ``repo_id``."""
        remote_size: int | None = None
        remote_sha: str | None = None
        if hasattr(api, "get_paths_info"):
            try:
                entries = api.get_paths_info(
                    repo_id=repo_id,
                    paths=[HF_IMAGES_ZIP_PATH],
                    repo_type="model",
                    token=self.cfg.hf_token or None,
                )
                for e in entries or []:
                    if getattr(e, "size", None) is not None:
                        remote_size = int(e.size)
                    sha = self._entry_lfs_sha(e)
                    if sha:
                        remote_sha = sha
                    break
            except Exception as exc:
                self.log(
                    f"[images] HF get_paths_info failed for {repo_id} ({type(exc).__name__}); falling back to listing"
                )
        if remote_size is None:
            try:
                files = api.list_repo_files(
                    repo_id=repo_id,
                    repo_type="model",
                    token=self.cfg.hf_token or None,
                )
            except Exception:
                files = []
            if HF_IMAGES_ZIP_PATH in (files or []):
                try:
                    from huggingface_hub import get_hf_file_metadata, hf_hub_url

                    meta = get_hf_file_metadata(
                        hf_hub_url(repo_id, HF_IMAGES_ZIP_PATH, repo_type="model"),
                        token=self.cfg.hf_token or None,
                    )
                    remote_size = int(meta.size) if meta.size is not None else None
                    sha = getattr(getattr(meta, "lfs", None), "sha256", None)
                    if sha:
                        remote_sha = str(sha).lower()
                except Exception:
                    remote_size = None
        return remote_size, remote_sha

    def _try_cross_repo_copy_images(
        self, api: Any, donor_repo: str, local_size: int, local_sha: str | None
    ) -> bool:
        """Server-side LFS file copy from a public donor repo (zero local upload)."""
        if not donor_repo or donor_repo == self.cfg.hf_ckpt_repo:
            return False
        d_size, d_sha = self._remote_zip_info(api, donor_repo)
        if d_size != local_size or (local_sha and d_sha and d_sha != local_sha):
            return False
        try:
            from huggingface_hub import CommitOperationCopy

            make_public_repo(api, self.cfg.hf_ckpt_repo, self.cfg.hf_token)
            api.create_commit(
                repo_id=self.cfg.hf_ckpt_repo,
                repo_type="model",
                token=self.cfg.hf_token or None,
                commit_message=f"Copy {HF_IMAGES_ZIP_PATH} from {donor_repo}",
                operations=[
                    CommitOperationCopy(
                        src_path_in_repo=HF_IMAGES_ZIP_PATH,
                        path_in_repo=HF_IMAGES_ZIP_PATH,
                        src_repo_id=donor_repo,
                        src_repo_type="model",
                    )
                ],
            )
            t_size, t_sha = self._remote_zip_info(api, self.cfg.hf_ckpt_repo)
            if t_size == local_size and (not local_sha or not t_sha or t_sha == local_sha):
                self.log(
                    f"[images] reused {HF_IMAGES_ZIP_PATH} from public donor {donor_repo} "
                    "via server-side LFS copy (0 bytes uploaded locally)"
                )
                return True
        except Exception as exc:
            self.log(
                f"[images] server-side LFS copy from {donor_repo} unavailable ({type(exc).__name__}); "
                "will fall back to native LFS upload"
            )
        return False

    def ensure_images_zip_on_hf(self) -> tuple[int, bool]:
        """Ensure ``dataset/vision_images.zip`` exists in the public HF repo.

        Returns ``(size_bytes, uploaded_now)``. Idempotent: skips ``upload_file``
        when the remote LFS file already has the exact same byte size (and LFS
        SHA-256 when metadata is available). When switching to a new checkpoint
        repo (e.g. ``--finetune-vision``), reuses the donor repo's LFS file via
        a server-side commit copy first, then falls back to uploading the local zip.
        """
        zip_path = Path(self.cfg.images_zip)
        if not zip_path.is_file():
            raise ColabError(
                f"vision_images.zip not found at {zip_path}; pass --images-zip PATH"
            )
        local_size = zip_path.stat().st_size
        if not self.cfg.hf_ckpt_repo:
            return local_size, False
        factory = self.deps.hf_api_factory or default_hf_api_factory
        api = self._hf_api or factory(self.cfg.hf_token)
        self._hf_api = api
        make_public_repo(api, self.cfg.hf_ckpt_repo, self.cfg.hf_token)
        local_sha = self._local_images_sha256(zip_path)

        remote_size, remote_sha = self._remote_zip_info(api, self.cfg.hf_ckpt_repo)
        if remote_size == local_size and (not local_sha or not remote_sha or remote_sha == local_sha):
            self.log(
                f"[images] HF already has {HF_IMAGES_ZIP_PATH} "
                f"({local_size} bytes, size/SHA match), skipping upload"
            )
            return local_size, False

        # Cross-repo reuse from donor (default DB-aligned repo) before uploading 212 MB.
        donors = [VISION_IMAGES_DONOR_REPO, DEFAULT_HF_CKPT_REPO]
        for donor in donors:
            if self._try_cross_repo_copy_images(api, donor, local_size, local_sha):
                return local_size, False

        self.log(
            f"[images] uploading {HF_IMAGES_ZIP_PATH} ({local_size / (1024 * 1024):.1f} MB) "
            f"to public HF repo {self.cfg.hf_ckpt_repo} via native LFS resumable upload..."
        )
        api.upload_file(
            path_or_fileobj=str(zip_path),
            path_in_repo=HF_IMAGES_ZIP_PATH,
            repo_id=self.cfg.hf_ckpt_repo,
            repo_type="model",
            token=self.cfg.hf_token or None,
            commit_message="Update dataset/vision_images.zip for Colab fast pull",
        )
        self.log(f"[images] HF upload complete: {HF_IMAGES_ZIP_PATH}")
        return local_size, True

    def ensure_images_via_hf(self, zip_size: int) -> None:
        """Pull ``dataset/vision_images.zip`` on the Colab VM via ``hf_hub_download`` and extract."""
        hf_token = self.cfg.hf_token
        code = f"""
import pathlib, zipfile
from huggingface_hub import hf_hub_download

dest = pathlib.Path({REMOTE_IMAGES_DIR!r})
dest.mkdir(parents=True, exist_ok=True)
target = pathlib.Path('/content/vision_images.zip')
expected_size = {int(zip_size)}
need_fetch = True
if target.exists() and target.stat().st_size == expected_size:
    need_fetch = False
if need_fetch:
    local_zip = hf_hub_download(
        repo_id={self.cfg.hf_ckpt_repo!r},
        filename={HF_IMAGES_ZIP_PATH!r},
        repo_type='model',
        local_dir={REMOTE_IMAGES_ZIP_CACHE!r},
        token={hf_token!r} or None,
    )
    src = pathlib.Path(local_zip)
    assert src.is_file() and src.stat().st_size == expected_size, (str(src), src.stat().st_size if src.exists() else -1)
    target.unlink(missing_ok=True)
    try:
        src.replace(target)
    except OSError:
        import shutil
        shutil.copyfile(src, target)
if len(list(dest.rglob('*.jpg'))) < 2000:
    with zipfile.ZipFile(target) as zf:
        zf.extractall(dest)
print('IMAGES_HF_OK', target.stat().st_size, len(list(dest.rglob('*.jpg'))))
"""
        out = self._exec_code(code, timeout=900, check=False)
        if "IMAGES_HF_OK" in out:
            self.log("[images] pulled from HF repo and extracted on VM: " + " ".join(out.splitlines()[-2:]))
            return
        if is_session_lost(out):
            raise SessionLostError(sanitize_text(out[-300:], [self.cfg.hf_token]))
        # Never log raw remote output if it might echo the token.
        clean_out = sanitize_text(out[-400:], [self.cfg.hf_token])
        raise ColabError(f"failed to download/extract {HF_IMAGES_ZIP_PATH} on VM via HF: {clean_out}")

    def ensure_data(self) -> None:
        # 1) Data jsonl/json + manifest only (exclude _scratch/_remote/subdirs/logs; gzip compressed).
        sizes = {}
        for name in DATA_FILES:
            p = self.cfg.data_dir / name
            if (
                p.is_file()
                and not p.is_symlink()
                and p.parent.resolve() == self.cfg.data_dir.resolve()
                and p.suffix in (".jsonl", ".json")
            ):
                sizes[name] = p.stat().st_size
        if not sizes or "train.jsonl" not in sizes:
            raise ColabError(f"dataset missing in {self.cfg.data_dir}; run build_db_aligned_dataset.py first")

        probe = self._exec_code(remote_has_files_probe(REMOTE_DATA_DIR, sizes), check=False)
        if "DATA_PRESENT" in probe:
            self.log("[data] remote data files already present (size match), skipping upload")
        else:
            import tarfile

            fd, tmp_name = tempfile.mkstemp(
                prefix=f"qk_db_lora_data_{uuid.uuid4().hex[:8]}_", suffix=".tar.gz"
            )
            os.close(fd)
            local_tar = Path(tmp_name)
            try:
                with tarfile.open(str(local_tar), mode="w:gz", compresslevel=6) as tf:
                    for name in DATA_FILES:
                        if name not in sizes:
                            continue
                        info = tf.gettarinfo(
                            str(self.cfg.data_dir / name), arcname=name
                        )
                        info.uid = info.gid = 0
                        info.uname = info.gname = ""
                        info.mtime = 0
                        with (self.cfg.data_dir / name).open("rb") as f:
                            tf.addfile(info, f)
                self.log(
                    f"[data] packed {len(sizes)} files ({sum(sizes.values()) / 1024:.0f} KB) "
                    f"into {local_tar.name} ({local_tar.stat().st_size / 1024:.0f} KB gz)"
                )
                remote_tar = "/content/db_lora_data.tar.gz"
                self._upload_small(local_tar, remote_tar)
                extract_code = (
                    f"import subprocess, pathlib\n"
                    f"dest = pathlib.Path({REMOTE_DATA_DIR!r})\n"
                    f"dest.mkdir(parents=True, exist_ok=True)\n"
                    f"subprocess.run(['tar', '-xzf', {remote_tar!r}, '-C', str(dest)], check=True)\n"
                    f"print('DATA_EXTRACTED')\n"
                )
                self._exec_code(extract_code, timeout=180)
            finally:
                local_tar.unlink(missing_ok=True)
            self.log("[data] uploaded and extracted dataset files")

        # 1b) User real-photo images extracted by build_db_aligned_dataset.py into
        # <data_dir>/user_photos/ -> remote /content/vision_images/user_photos/.
        user_photos_dir = self.cfg.data_dir / "user_photos"
        if user_photos_dir.is_dir():
            self.ensure_user_photos()

        # 2) Images zip: skip entirely when train.jsonl only needs user_photos/ images.
        refs_user_only = True
        saw_image_ref = False
        try:
            with (self.cfg.data_dir / "train.jsonl").open("r", encoding="utf-8") as fh:
                for line in fh:
                    if not line.strip():
                        continue
                    row = json.loads(line)
                    content = row.get("messages", [{}, {}])[1].get("content")
                    if isinstance(content, list):
                        for part in content:
                            if isinstance(part, dict) and part.get("type") == "image":
                                saw_image_ref = True
                                if "/user_photos/" not in str(part.get("image") or ""):
                                    refs_user_only = False
                                    break
                    if not refs_user_only:
                        break
        except Exception:
            refs_user_only = False
        if refs_user_only and saw_image_ref:
            self.log("[images] train.jsonl only references user_photos/, skipping public vision_images.zip")
            return

        # Public Images zip: skip when extracted images already present.
        check_imgs = self._exec_code(
            """
import pathlib
d = pathlib.Path('/content/vision_images')
jpgs = list(d.rglob('*.jpg')) if d.exists() else []
print('IMAGES_COUNT', len(jpgs))
print('IMAGES_OK' if len(jpgs) >= 2000 else 'IMAGES_MISSING')
""",
            check=False,
        )
        if "IMAGES_OK" in check_imgs:
            self.log("[images] >=2000 jpgs already extracted on VM, skipping image upload")
            return

        # Route via public HF repo so fresh/reconnected Colab VMs pull in seconds
        # instead of pushing 212 MB through the Jupyter Contents API from local.
        zip_size, uploaded_now = self.ensure_images_zip_on_hf()
        self.ensure_images_via_hf(zip_size)

    def ensure_user_photos(self) -> None:
        """Pack and upload local ``user_photos/`` into VM ``vision_images/user_photos/``."""

        local_dir = self.cfg.data_dir / "user_photos"
        files = sorted(p for p in local_dir.rglob("*") if p.is_file() and not p.is_symlink())
        if not files:
            return
        expected_bytes = sum(p.stat().st_size for p in files)
        probe = self._exec_code(
            f"import pathlib\n"
            f"d = pathlib.Path({REMOTE_IMAGES_DIR!r}) / 'user_photos'\n"
            f"n = sum(p.stat().st_size for p in d.rglob('*') if p.is_file()) if d.is_dir() else -1\n"
            f"print('USER_PHOTOS_OK' if n == {expected_bytes} else 'USER_PHOTOS_MISSING', n)\n",
            check=False,
        )
        if "USER_PHOTOS_OK" in probe:
            self.log(f"[user-photos] {len(files)} files already present on VM (size match)")
            return
        fd, tmp_name = tempfile.mkstemp(prefix="qk_user_photos_", suffix=".tar.gz")
        os.close(fd)
        local_tar = Path(tmp_name)
        try:
            with tarfile.open(str(local_tar), mode="w:gz", compresslevel=6) as tf:
                for p in files:
                    rel = p.relative_to(local_dir).as_posix()
                    info = tf.gettarinfo(str(p), arcname=f"user_photos/{rel}")
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    info.mtime = 0
                    with p.open("rb") as fh:
                        tf.addfile(info, fh)
            remote_tar = "/content/user_photos.tar.gz"
            self._upload_small(local_tar, remote_tar)
            extract_code = (
                f"import subprocess, pathlib\n"
                f"dest = pathlib.Path({REMOTE_IMAGES_DIR!r})\n"
                f"dest.mkdir(parents=True, exist_ok=True)\n"
                f"subprocess.run(['tar', '-xzf', {remote_tar!r}, '-C', str(dest)], check=True)\n"
                f"print('USER_PHOTOS_EXTRACTED')\n"
            )
            self._exec_code(extract_code, timeout=300)
            self.log(f"[user-photos] uploaded and extracted {len(files)} files to VM")
        finally:
            local_tar.unlink(missing_ok=True)

    # ---- remote token + launch ----
    def write_remote_token_file(self) -> None:
        if not self.cfg.hf_token:
            self.log("[token] WARNING no HF token available; HF uploads may be rate-limited")
            return
        # Never pass token via argv, --env or log. Pipe a tiny script via stdin that
        # reads the token from its stdin? stdin is consumed by the code itself, so we
        # write a local temp script containing no literal token by embedding base64
        # chunks split so full token never appears as a substring in cmd/logs — and
        # never print the script content anywhere.
        tok_b64 = base64.b64encode(self.cfg.hf_token.encode("utf-8")).decode("ascii")
        parts = [tok_b64[i : i + 64] for i in range(0, len(tok_b64), 64)]
        code = (
            "import base64, os, pathlib\n"
            f"p = pathlib.Path({REMOTE_TOKEN_FILE!r})\n"
            f"p.write_bytes(base64.b64decode(''.join({parts!r})))\n"
            "os.chmod(p, 0o600)\n"
            "print('TOKEN_FILE_WRITTEN', p.exists())\n"
        )
        self._exec_code(code, check=True)
        self.log("[token] remote HF token file written (0600, not logged)")

    def launch_training(self) -> None:
        epochs_str = str(int(self.cfg.epochs)) if float(self.cfg.epochs).is_integer() else str(self.cfg.epochs)
        env_map = {
            "QK_MODEL_NAME": BASE_MODEL_ID,
            "QK_LOAD_IN_4BIT": "0",
            "QK_DATA_DIR": REMOTE_DATA_DIR,
            "QK_RUN_DIR": REMOTE_RUN_DIR,
            "QK_REPO_DIR": REMOTE_REPO_DIR,
            "QK_EPOCHS": epochs_str,
            "QK_PER_DEVICE_BATCH": str(int(self.cfg.per_device_batch)),
            "QK_GRAD_ACCUM": str(int(self.cfg.grad_accum)),
            "QK_LORA_R": str(int(os.environ.get("QK_LORA_R", "16"))),
            "QK_SAVE_STEPS": str(self.cfg.save_steps),
            "QK_LOGGING_STEPS": "1",
            "QK_EVAL_SAMPLES": "32",
            "QK_RESUME": "1",
            "QK_HF_CKPT_REPO": self.cfg.hf_ckpt_repo,
            "QK_FINETUNE_VISION": "1" if self.cfg.finetune_vision else "0",
            "QK_LANGUAGE_ONLY_LORA": "0" if self.cfg.finetune_vision else "1",
            "QK_RUN_DIR": self._run_dir(),
            "PYTORCH_CUDA_ALLOC_CONF": "expandable_segments:True",
            "HF_HUB_ENABLE_HF_TRANSFER": "0",
            "PYTHONUNBUFFERED": "1",
            "PYTHONIOENCODING": "utf-8",
        }
        train_mode_flag = "--finetune-vision-layers" if self.cfg.finetune_vision else "--language-only-lora"
        env_lit = json.dumps(env_map)
        code = f"""
import json, os, pathlib, subprocess
env = dict(os.environ)
env.update(json.loads({env_lit!r}))
tok_file = pathlib.Path({REMOTE_TOKEN_FILE!r})
if tok_file.is_file():
    env["HF_TOKEN"] = tok_file.read_text(encoding="utf-8").strip()
    try:
        pathlib.Path("/root/.cache/huggingface").mkdir(parents=True, exist_ok=True)
        pathlib.Path("/root/.cache/huggingface/token").write_text(env["HF_TOKEN"])
    except Exception:
        pass
# Rotate previous log so ALL_DONE from an earlier run is never mistaken for current.
log_path = pathlib.Path({REMOTE_LOG!r})
if log_path.exists():
    log_path.rename(str(log_path) + ".prev")
proc = subprocess.Popen(
    ["python", "-u", {REMOTE_SCRIPT!r}, {train_mode_flag!r}],
    stdout=open(log_path, "w", buffering=1),
    stderr=subprocess.STDOUT,
    stdin=subprocess.DEVNULL,
    cwd="/content",
    start_new_session=True,
    env=env,
)
try:
    tok_file.unlink(missing_ok=True)
except Exception:
    pass
print("LAUNCHED pid=", proc.pid)
"""
        out = self._exec_code(code, check=True)
        self.log(f"[launch] training process started: {out.strip().splitlines()[-1:]}")

    # ---- heartbeat / monitoring ----
    def check_heartbeat(self) -> dict[str, Any]:
        out = self._exec_code(HEARTBEAT_CODE, timeout=60, check=True)
        info = parse_status_output(out)
        parts = []
        if "step" in info:
            total = info.get("total_steps")
            parts.append(f"step={info['step']}/{total}" if total else f"step={info['step']}")
        if "loss" in info:
            parts.append(f"loss={info['loss']:.4f}")
        if "gpu_mem" in info:
            parts.append(f"vram={info['gpu_mem']}")
        if "process_alive" in info:
            parts.append(f"alive={int(info['process_alive'])}")
        if info.get("done"):
            parts.append("ALL_DONE")
        if info.get("failed"):
            parts.append("FAILED")
        if info.get("hf_synced_step") is not None:
            parts.append(f"hf_ckpt={info['hf_synced_step']}")
        summary = " | ".join(parts) or "no step line yet (model loading)"
        return {"summary": summary, "info": info}

    def ensure_lora_safetensors_remote(self) -> bool:
        out = self._exec_code(
            f"import pathlib; p = pathlib.Path({self._run_dir()!r})/'lora_adapter'/'adapter_model.safetensors'; print('LORA_OK' if p.is_file() and p.stat().st_size > 0 else 'LORA_MISSING')",
            check=False,
        )
        return "LORA_OK" in out

    # ---- final downloads (Colab + HF fallback) ----
    def download_final(self) -> Path:
        out_dir = self.cfg.data_dir
        adapter_local_dir = out_dir / "lora_adapter"
        adapter_local_dir.mkdir(parents=True, exist_ok=True)
        run_remote = self._run_dir()

        got_zip = self._download_remote(f"{run_remote}/artifacts.zip", out_dir / "artifacts.zip")
        got_safe = self._download_remote(
            f"{run_remote}/lora_adapter/adapter_model.safetensors",
            adapter_local_dir / "adapter_model.safetensors",
        )
        got_cfg = self._download_remote(
            f"{run_remote}/lora_adapter/adapter_config.json",
            adapter_local_dir / "adapter_config.json",
        )
        self.log(
            f"[download] colab direct: artifacts.zip={got_zip} safetensors={got_safe} config={got_cfg}"
        )
        if got_zip and got_safe and got_cfg:
            return self._finalize_summary(out_dir, source="colab")

        # Fallback to HF public repo final/
        self.log("[download] falling back to Hugging Face public repo final/ ...")
        hf_repo = self.cfg.hf_ckpt_repo
        try:
            from huggingface_hub import hf_hub_download

            for remote_name, dest in [
                ("final/artifacts.zip", out_dir / "artifacts.zip"),
                (
                    "final/lora_adapter/adapter_model.safetensors",
                    adapter_local_dir / "adapter_model.safetensors",
                ),
                (
                    "final/lora_adapter/adapter_config.json",
                    adapter_local_dir / "adapter_config.json",
                ),
            ]:
                src = hf_hub_download(
                    repo_id=hf_repo,
                    repo_type="model",
                    filename=remote_name,
                    token=self.cfg.hf_token or None,
                )
                shutil.copyfile(src, dest)
            self.log("[download] HF fallback complete")
            return self._finalize_summary(out_dir, source="huggingface")
        except Exception as exc:
            raise ColabError(
                f"failed to download final artifacts from both Colab and HF: {sanitize_text(exc, [self.cfg.hf_token])}"
            ) from exc

    def _finalize_summary(self, out_dir: Path, source: str) -> Path:
        # Extract artifacts.zip so eval_report.json and run_status.json are immediately usable.
        import zipfile

        zip_path = out_dir / "artifacts.zip"
        if zip_path.is_file():
            with zipfile.ZipFile(zip_path) as zf:
                zf.extractall(out_dir)
        summary = {
            "source": source,
            "artifacts_zip": str(out_dir / "artifacts.zip"),
            "adapter_safetensors": str(out_dir / "lora_adapter" / "adapter_model.safetensors"),
            "adapter_config": str(out_dir / "lora_adapter" / "adapter_config.json"),
            "hf_repo": self.cfg.hf_ckpt_repo,
        }
        status_path = out_dir / "run_status.json"
        if status_path.is_file():
            summary["run_status"] = json.loads(status_path.read_text(encoding="utf-8"))
        (out_dir / "download_summary.json").write_text(
            json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8"
        )
        self.log("[DONE] artifacts saved in " + str(out_dir))
        if "run_status" in summary:
            rs = summary["run_status"]
            self.log(
                f"[DONE] steps={rs.get('steps')} train_loss={rs.get('train_loss')} "
                f"train_min={rs.get('train_minutes')} peak_vram={rs.get('peak_vram_gb')}GB"
            )
        return out_dir

    # ---- main loop ----
    def run(self) -> int:
        self.cfg.log_path.parent.mkdir(parents=True, exist_ok=True)
        self._log_file = self.cfg.log_path.open("a", encoding="utf-8", buffering=1)
        tmp_dir = Path(tempfile.gettempdir()) / "qingka_colab_driver"
        tmp_dir.mkdir(parents=True, exist_ok=True)
        self._heartbeat_path = tmp_dir / f"heartbeat_{uuid.uuid4().hex[:8]}.py"

        try:
            self.check_git_clean()
            self.ensure_public_hf()
            force_new = False
            reconnects = 0
            while True:
                try:
                    self.ensure_session(force_new=force_new)
                    force_new = False
                    self.ensure_env_and_scripts()
                    self.ensure_data()
                    self.write_remote_token_file()
                    self.launch_training()

                    last_hb = 0.0
                    hb_errors = 0
                    while True:
                        now = time.time()
                        if now - last_hb < self.cfg.heartbeat_interval:
                            self.deps.sleep(
                                min(15.0, self.cfg.heartbeat_interval - (now - last_hb))
                            )
                            continue
                        last_hb = now
                        try:
                            hb = self.check_heartbeat()
                            hb_errors = 0
                        except SessionLostError:
                            raise
                        except Exception as exc:
                            hb_errors += 1
                            self.log(
                                f"[heartbeat] warning ({hb_errors}/4): "
                                f"{type(exc).__name__}: {str(exc)[:120]}"
                            )
                            if hb_errors >= 4:
                                raise SessionLostError(
                                    f"4 consecutive heartbeat failures: {type(exc).__name__}"
                                )
                            continue
                        self.log("[heartbeat] " + hb["summary"])
                        if hb["info"].get("done"):
                            if self.ensure_lora_safetensors_remote():
                                self.download_final()
                                if self.cfg.stop_session_on_success:
                                    self._run_colab(["stop", "-s", self.cfg.session_name], timeout=60)
                                return 0
                            self.log("[heartbeat] ALL_DONE seen but adapter missing; checking HF final/")
                            self.download_final()
                            return 0
                        if hb["info"].get("failed"):
                            raise ColabError("training reported FAILED; see remote /content/train.log")
                except SessionLostError as exc:
                    reconnects += 1
                    if reconnects > self.cfg.max_reconnects:
                        self.log(f"[reconnect] max reconnects ({self.cfg.max_reconnects}) exhausted: {exc}")
                        return 2
                    self.log(
                        f"[reconnect] session lost ({sanitize_text(str(exc), [self.cfg.hf_token])[:120]}); "
                        f"rebuilding session and resuming from HF checkpoint "
                        f"({reconnects}/{self.cfg.max_reconnects})"
                    )
                    force_new = True
                    self.deps.sleep(min(60, 15 * reconnects))
                    continue
        finally:
            self.close()


def parse_args(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--session", default=None, help="Colab session name (default qingka-full-vision with --finetune-vision, else qingka-db-lora)")
    p.add_argument("--hf-ckpt-repo", default=None, help="HF public checkpoint repo (default depends on --finetune-vision)")
    p.add_argument("--finetune-vision", action="store_true", help="Unfreeze vision tower (QK_FINETUNE_VISION=1, 282 modules)")
    p.add_argument("--data-dir", type=Path, default=DATA_DIR_LOCAL)
    p.add_argument("--images-zip", type=Path, default=IMAGES_ZIP_LOCAL)
    p.add_argument("--log", type=Path, default=None, help="Driver log path (default <data-dir>/driver.log)")
    p.add_argument("--max-reconnects", type=int, default=MAX_RECONNECTS)
    p.add_argument("--heartbeat-interval", type=float, default=HEARTBEAT_INTERVAL_SEC)
    p.add_argument("--save-steps", type=int, default=50)
    p.add_argument("--epochs", type=float, default=2.0)
    p.add_argument("--per-device-batch", type=int, default=2, help="Micro-batch size (auto-falls back to 1 on CUDA OOM)")
    p.add_argument("--grad-accum", type=int, default=4, help="Gradient accumulation steps (2x4 -> 1x8 on OOM)")
    p.add_argument("--colab-bin", default=None, help="Path to colab executable")
    p.add_argument("--stop-on-success", action="store_true", help="Stop the Colab session after downloading results")
    p.add_argument("--check-hf-only", action="store_true", help="Only verify HF token & public repo connectivity, then exit")
    return p.parse_args(argv)


def main(argv=None) -> int:
    args = parse_args(argv)
    token = read_hf_token()
    colab_bin = find_colab_cli(args.colab_bin) if not args.check_hf_only or True else ""
    hf_ckpt_repo = args.hf_ckpt_repo or os.environ.get("QK_HF_CKPT_REPO") or (
        FULL_VISION_HF_CKPT_REPO if args.finetune_vision else DEFAULT_HF_CKPT_REPO
    )
    session_name = args.session or (
        FULL_VISION_SESSION if args.finetune_vision else DEFAULT_SESSION
    )
    cfg = DriverConfig(
        session_name=session_name,
        hf_ckpt_repo=hf_ckpt_repo,
        hf_token=token,
        data_dir=args.data_dir,
        images_zip=args.images_zip,
        log_path=args.log or (args.data_dir / "driver.log"),
        colab_bin=colab_bin,
        heartbeat_interval=args.heartbeat_interval,
        max_reconnects=args.max_reconnects,
        save_steps=args.save_steps,
        epochs=args.epochs,
        finetune_vision=args.finetune_vision,
        stop_session_on_success=args.stop_on_success,
        per_device_batch=args.per_device_batch,
        grad_accum=args.grad_accum,
    )
    driver = ColabDriver(cfg)
    if args.check_hf_only:
        driver.ensure_public_hf()
        print("[check-hf-only] OK (repo public, token loaded, not printed)")
        return 0
    return driver.run()


if __name__ == "__main__":
    raise SystemExit(main())
