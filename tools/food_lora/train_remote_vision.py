# Runs in the Colab VM kernel via `colab exec --timeout 0 -f train_remote_vision.py`.
# Vision-mode Qwen3.5-2B LoRA training + eval for QingKa (mirrors the notebook's MODE="vision").
#
# Expected layout on the VM:
#   /content/vision_data/train.jsonl, val.jsonl, manifest.json   (from build_vision_dataset.py,
#       with every image path pointing at /content/vision_images/<class>/<file>.jpg)
#   /content/vision_images/...
#   /content/qingka/tools/food_lora/eval_utils.py
# Outputs under /content/qingka_vision_run: lora_adapter/, eval_report.json,
# eval_predictions.jsonl, eval_predictions_base.jsonl, run_status.json, artifacts.zip.
import os

os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")
os.environ.setdefault("PYTORCH_CUDA_ALLOC_CONF", "expandable_segments:True")

import argparse
import json
import random
import time
import traceback
from pathlib import Path

os.environ.setdefault("HF_HOME", str(Path.home() / ".cache" / "huggingface"))

# Defaults match the Colab CLI layout; override via env for Kaggle (see build/kaggle_vision).
REPO_DIR = Path(os.environ.get("QK_REPO_DIR", "/content/qingka"))
DATA_DIR = Path(os.environ.get("QK_DATA_DIR", "/content/vision_data"))
RUN_DIR = Path(os.environ.get("QK_RUN_DIR", "/content/qingka_vision_run"))
CKPT_DIR = RUN_DIR / "checkpoints"

MODEL_NAME = os.environ.get("QK_MODEL_NAME", "unsloth/Qwen3.5-2B")
# Measured on the 1991-image ChineseFoodNet subset: after the collator's default width<=512
# resize the longest row is 1634 tokens (median 990), so 2048 leaves headroom without padding waste.
MAX_SEQ_LENGTH = int(os.environ.get("QK_MAX_SEQ_LENGTH", "2048"))
EPOCHS = float(os.environ.get("QK_EPOCHS", "3"))
PER_DEVICE_BATCH = int(os.environ.get("QK_PER_DEVICE_BATCH", "2"))
GRAD_ACCUM = int(os.environ.get("QK_GRAD_ACCUM", "4"))
LEARNING_RATE = float(os.environ.get("QK_LEARNING_RATE", "2e-4"))
LORA_R = int(os.environ.get("QK_LORA_R", "16"))
LORA_ALPHA = int(os.environ.get("QK_LORA_ALPHA", "16"))
SAVE_STEPS = int(os.environ.get("QK_SAVE_STEPS", "50"))
LOGGING_STEPS = int(os.environ.get("QK_LOGGING_STEPS", "1"))
EVAL_SAMPLES = int(os.environ.get("QK_EVAL_SAMPLES", "32"))
# Public Hugging Face repo used to mirror checkpoints (every 50 steps by default) and final outputs.
HF_CKPT_REPO = os.environ.get(
    "QK_HF_CKPT_REPO", "yousa0624/qingka-food-db-aligned-lora"
).strip()
# Assistant answers on the val split run up to 761 tokens; 896 avoids truncating the longest dish list.
EVAL_MAX_NEW_TOKENS = 896
RUN_BASE_EVAL = os.environ.get("QK_RUN_BASE_EVAL", "1") == "1"
LOAD_IN_4BIT = os.environ.get("QK_LOAD_IN_4BIT", "0") == "1"
SEED = 3407
RESUME = os.environ.get("QK_RESUME", "0") == "1"
RUN_NAME = f"qwen35_2b_food_vision_r{LORA_R}_e{EPOCHS}"

try:
    import torch

    DEVICE = torch.device("cuda" if torch.cuda.is_available() else "cpu")
except Exception:
    DEVICE = None


def qk(msg):
    print(f"[QK] {msg}", flush=True)


def reset_torch_dynamo():
    """Clear TorchDynamo/Unsloth compiled graphs before eval (batch_size 2 -> 1).

    Training compiles with ``batch_size=2``; eval calls ``generate`` with a single
    sample, which trips Unsloth's cached FX graph ("Expected 0 in dimension 0 but
    got 1 ... apply_rotary_pos_emb"). Never let a reset failure abort the run.
    """

    try:
        torch._dynamo.reset()
        qk("TORCH_DYNAMO_RESET ok")
        return True
    except Exception as exc:
        qk(f"WARNING torch._dynamo.reset failed: {type(exc).__name__}: {exc}")
        return False


def read_jsonl(path):
    return [
        json.loads(line)
        for line in Path(path).read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]


class MessagesDataset:
    """Map-style dataset yielding {"messages": [...]} with fresh plain-Python dicts.

    Deliberately avoids HF datasets/Arrow (``load_dataset("json")``): in our rows the
    system/assistant ``content`` is a string while the user ``content`` is a list of
    {"type": "image"} / {"type": "text"} parts, so Arrow schema inference stores the
    assistant JSON string as a struct and ``apply_chat_template`` then raises
    "Unexpected content type". SFTTrainer with ``skip_prepare_dataset=True`` only needs
    ``__len__`` / ``__getitem__``.
    """

    def __init__(self, rows):
        self._rows = rows

    def __len__(self):
        return len(self._rows)

    def __getitem__(self, index):
        return {"messages": json.loads(json.dumps(self._rows[index]["messages"]))}


def image_path_from_sample(sample):
    content = sample["messages"][1]["content"]
    if not isinstance(content, list):
        return None
    for part in content:
        if isinstance(part, dict) and part.get("type") == "image":
            return part.get("image")
    return None


# ---------------------------------------------------------------------------
# Hugging Face checkpoint mirror / resume helpers (never log the token).
# ---------------------------------------------------------------------------

# Never import `transformers` at module import time: `import unsloth` must run first
# (in ``main``) so Unsloth's patches apply cleanly. Local unit tests have no
# transformers/torch installed, so module-level callback classes use a lightweight
# fallback base implementing the full TrainerCallback lifecycle; ``main`` rebinds
# ``HFCheckpointCallback`` onto the real ``transformers.TrainerCallback`` after
# importing unsloth/transformers (see ``bind_trainer_callbacks``).
TRAINER_CALLBACK_LIFECYCLE_EVENTS = (
    "on_init_end",
    "on_train_begin",
    "on_train_end",
    "on_epoch_begin",
    "on_epoch_end",
    "on_step_begin",
    "on_substep_end",
    "on_step_end",
    "on_evaluate",
    "on_predict",
    "on_prediction_step",
    "on_save",
    "on_log",
)


def _make_fallback_trainer_callback_base():
    namespace = {
        event: (lambda self, *args, **kwargs: None)
        for event in TRAINER_CALLBACK_LIFECYCLE_EVENTS
    }
    namespace["__doc__"] = "No-op stand-in for transformers.TrainerCallback (unit tests only)."
    return type("_FallbackTrainerCallbackBase", (object,), namespace)


_FallbackTrainerCallbackBase = _make_fallback_trainer_callback_base()


def load_trainer_callback_base():
    """Import the real ``TrainerCallback`` lazily (call only after ``import unsloth``)."""

    try:
        from transformers.trainer_callback import TrainerCallback
    except Exception:
        from transformers import TrainerCallback
    return TrainerCallback


def hf_token():
    return os.environ.get("HF_TOKEN", "").strip()


def redact_secret(text, secret=None):
    out = str(text)
    tok = secret if secret is not None else hf_token()
    if tok:
        out = out.replace(tok, "***REDACTED***")
    return out


def make_hf_api(token=None):
    from huggingface_hub import HfApi

    return HfApi(token=(token or hf_token() or None))


def ensure_public_ckpt_repo(api, repo_id, token=None):
    """Create (or flip) ``repo_id`` so it is always a PUBLIC model repo."""
    token = token or hf_token() or None
    api.create_repo(
        repo_id=repo_id,
        repo_type="model",
        private=False,
        exist_ok=True,
        token=token,
    )
    try:
        api.update_repo_settings(
            repo_id=repo_id, repo_type="model", private=False, token=token
        )
    except Exception as exc:
        qk(f"WARNING HF update_repo_settings failed: {redact_secret(exc, token)}")
    info = api.repo_info(repo_id=repo_id, repo_type="model", token=token)
    if getattr(info, "private", False):
        api.update_repo_settings(
            repo_id=repo_id, repo_type="model", private=False, token=token
        )
        info = api.repo_info(repo_id=repo_id, repo_type="model", token=token)
        if getattr(info, "private", False):
            raise RuntimeError(f"HF repo {repo_id} is still private; refusing to upload")
    return repo_id


def find_latest_local_checkpoint(ckpt_dir):
    ckpt_dir = Path(ckpt_dir)
    if not ckpt_dir.is_dir():
        return None
    checkpoints = sorted(
        (p for p in ckpt_dir.glob("checkpoint-*") if p.name.split("-")[-1].isdigit()),
        key=lambda p: int(p.name.split("-")[-1]),
    )
    return checkpoints[-1] if checkpoints else None


def download_hf_checkpoint(repo_id, ckpt_dir, token=None, api=None, snapshot_fn=None):
    """Download the newest ``checkpoint-<step>/`` (or ``latest_checkpoint/``) into ``ckpt_dir``.

    Returns the local ``checkpoint-<step>`` path string, or None when the repo has no checkpoint.
    """
    import shutil
    import tempfile

    token = token or hf_token() or None
    api = api or make_hf_api(token)
    try:
        files = api.list_repo_files(repo_id=repo_id, repo_type="model", token=token)
    except Exception as exc:
        msg = str(exc)
        if "404" in msg or "NotFound" in type(exc).__name__:
            return None
        raise
    import re

    remote_steps = sorted(
        {int(m.group(1)) for f in files if (m := re.match(r"^checkpoint-(\d+)/", f))},
        reverse=True,
    )
    has_latest = any(f.startswith("latest_checkpoint/") for f in files)
    if not remote_steps and not has_latest:
        return None

    if snapshot_fn is None:
        from huggingface_hub import snapshot_download

        snapshot_fn = snapshot_download

    ckpt_dir = Path(ckpt_dir)
    ckpt_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="qk_hf_ckpt_") as tmp:
        tmp_path = Path(tmp)
        candidates = []
        if has_latest:
            snapshot_fn(
                repo_id=repo_id,
                repo_type="model",
                allow_patterns=["latest_checkpoint/*"],
                local_dir=str(tmp_path / "latest_src"),
                token=token,
            )
            latest_dir = tmp_path / "latest_src" / "latest_checkpoint"
            candidates.append((-1, latest_dir))
        for s in remote_steps[:1]:
            snapshot_fn(
                repo_id=repo_id,
                repo_type="model",
                allow_patterns=[f"checkpoint-{s}/*"],
                local_dir=str(tmp_path / f"dir_{s}"),
                token=token,
            )
            candidates.append((s, tmp_path / f"dir_{s}" / f"checkpoint-{s}"))

        best_step, best_dir = None, None
        for hint_step, folder in candidates:
            if not folder.is_dir():
                continue
            step_val = hint_step if hint_step >= 0 else 0
            state_file = folder / "trainer_state.json"
            if state_file.is_file():
                try:
                    step_val = int(json.loads(state_file.read_text(encoding="utf-8")).get("global_step", step_val))
                except Exception:
                    pass
            if best_step is None or step_val > best_step:
                best_step, best_dir = step_val, folder

        if best_dir is None or best_step is None:
            return None
        dest = ckpt_dir / f"checkpoint-{best_step}"
        if dest.exists():
            shutil.rmtree(dest)
        shutil.copytree(best_dir, dest)
        return str(dest)


class _HFCheckpointCallbackImpl:
    """Mirror each saved Trainer checkpoint to a PUBLIC HF repo, keeping the newest few."""

    def __init__(self, repo_id=None, token=None, keep_remote=2, api=None):
        self.repo_id = (HF_CKPT_REPO if repo_id is None else repo_id).strip()
        self.token = token if token is not None else hf_token()
        self.keep_remote = max(1, int(keep_remote))
        self._api = api

    def _get_api(self):
        if self._api is None:
            self._api = make_hf_api(self.token)
        return self._api

    def _prune_old(self, api):
        import re

        files = api.list_repo_files(
            repo_id=self.repo_id, repo_type="model", token=self.token or None
        )
        steps = sorted(
            {int(m.group(1)) for f in files if (m := re.match(r"^checkpoint-(\d+)/", f))},
            reverse=True,
        )
        for old in steps[self.keep_remote :]:
            api.delete_files(
                repo_id=self.repo_id,
                repo_type="model",
                token=self.token or None,
                delete_patterns=[f"checkpoint-{old}/*"],
                commit_message=f"prune checkpoint-{old}",
            )

    def on_save(self, args, state, control, **kwargs):
        if not self.repo_id:
            return
        step = int(getattr(state, "global_step", 0) or 0)
        folder = (
            Path(kwargs["checkpoint"])
            if kwargs.get("checkpoint")
            else Path(args.output_dir) / f"checkpoint-{step}"
        )
        try:
            if not folder.is_dir():
                qk(f"WARNING HF checkpoint dir missing: {folder}")
                return
            api = self._get_api()
            ensure_public_ckpt_repo(api, self.repo_id, self.token)
            prefix = f"checkpoint-{step}"
            api.upload_folder(
                folder_path=str(folder),
                path_in_repo=prefix,
                repo_id=self.repo_id,
                repo_type="model",
                token=self.token or None,
                commit_message=f"checkpoint step {step}",
            )
            try:
                self._prune_old(api)
            except Exception as exc:
                qk(f"WARNING HF prune old ckpts failed: {redact_secret(exc, self.token)}")
            qk(f"HF_CKPT_SYNCED step={step} repo={self.repo_id} path={prefix}/")
        except Exception as exc:
            qk(
                f"WARNING HF_CKPT_UPLOAD_FAILED step={step}: "
                f"{redact_secret(f'{type(exc).__name__}: {exc}', self.token)}"
            )


def _make_hf_checkpoint_callback_class(base):
    return type(
        "HFCheckpointCallback",
        (_HFCheckpointCallbackImpl, base),
        {"__doc__": _HFCheckpointCallbackImpl.__doc__},
    )


HFCheckpointCallback = _make_hf_checkpoint_callback_class(_FallbackTrainerCallbackBase)


def bind_trainer_callbacks(trainer_callback_cls):
    """Rebind module-level callback classes onto the real ``TrainerCallback``.

    The module is imported before ``unsloth``/``transformers`` in training, so the
    initial class uses the fallback base. Calling this after ``import unsloth``
    guarantees ``isinstance(cb, transformers.TrainerCallback)`` and the full
    lifecycle event surface required by ``Trainer.__init__`` / ``call_event``.
    """

    global HFCheckpointCallback
    if not issubclass(HFCheckpointCallback, trainer_callback_cls):
        HFCheckpointCallback = _make_hf_checkpoint_callback_class(trainer_callback_cls)
    if not issubclass(HFCheckpointCallback, trainer_callback_cls):
        raise RuntimeError("HFCheckpointCallback must subclass transformers.TrainerCallback")
    missing = [
        event
        for event in TRAINER_CALLBACK_LIFECYCLE_EVENTS
        if not callable(getattr(HFCheckpointCallback, event, None))
    ]
    if missing:
        raise RuntimeError(f"HFCheckpointCallback missing lifecycle events: {missing}")
    return HFCheckpointCallback


def upload_final_artifacts(run_dir=RUN_DIR, repo_id=None, token=None, api=None):
    """Upload final adapter + artifacts.zip + eval summary to ``<repo>/final/``."""
    repo_id = (HF_CKPT_REPO if repo_id is None else repo_id).strip()
    if not repo_id:
        return False
    token = token if token is not None else (hf_token() or None)
    run_dir = Path(run_dir)
    adapter_dir = run_dir / "lora_adapter"
    api = api or make_hf_api(token)
    ensure_public_ckpt_repo(api, repo_id, token)
    if adapter_dir.is_dir():
        api.upload_folder(
            folder_path=str(adapter_dir),
            path_in_repo="final/lora_adapter",
            repo_id=repo_id,
            repo_type="model",
            token=token,
            commit_message="final LoRA adapter",
        )
    for rel, dest in [
        ("artifacts.zip", "final/artifacts.zip"),
        ("eval_report.json", "final/eval_report.json"),
        ("run_status.json", "final/run_status.json"),
    ]:
        path = run_dir / rel
        if path.is_file():
            api.upload_file(
                path_or_fileobj=str(path),
                path_in_repo=dest,
                repo_id=repo_id,
                repo_type="model",
                token=token,
                commit_message=f"final {rel}",
            )
    return True


def resolve_language_only(args):
    """Resolve whether vision tower LoRA is disabled from args / env."""

    if args.finetune_vision_layers and args.language_only_lora:
        raise SystemExit(
            "--finetune-vision-layers (QK_FINETUNE_VISION=1) and "
            "--language-only-lora (QK_LANGUAGE_ONLY_LORA=1) are mutually exclusive"
        )
    if args.finetune_vision_layers:
        return False
    return bool(args.language_only_lora)


def parse_args(argv=None):
    argv_list = list(argv) if argv is not None else None
    parser = argparse.ArgumentParser(
        description="Train the QingKa Qwen3.5-2B vision Chinese-food LoRA."
    )
    parser.add_argument(
        "--language-only-lora",
        action="store_true",
        default=os.environ.get("QK_LANGUAGE_ONLY_LORA", "0") == "1",
        help=(
            "Freeze the vision tower and train only the language layers. The "
            "resulting adapter can be exported as a ~33 MB external GGUF LoRA "
            "for the original 2B GGUF tier with export_vision_text_lora.py."
        ),
    )
    parser.add_argument(
        "--finetune-vision-layers",
        action="store_true",
        default=os.environ.get("QK_FINETUNE_VISION", "0") == "1",
        help=(
            "Unfreeze the vision tower LoRA targets (finetune_vision_layers=True, "
            "282 vision+language modules for Qwen3.5-2B). Overrides "
            "QK_LANGUAGE_ONLY_LORA unless both flags are explicitly passed."
        ),
    )
    args, _ = parser.parse_known_args(argv_list)
    explicit_list = argv_list if argv_list is not None else list(os.sys.argv[1:])
    if args.finetune_vision_layers and args.language_only_lora:
        # Allow CLI --finetune-vision-layers to override a stale QK_LANGUAGE_ONLY_LORA=1
        # environment variable unless both flags are explicitly on the command line.
        if "--language-only-lora" in explicit_list and "--finetune-vision-layers" in explicit_list:
            raise SystemExit("--language-only-lora and --finetune-vision-layers cannot be combined")
        args.language_only_lora = False
    return args


def main():
    global HFCheckpointCallback
    t_start = time.time()
    args = parse_args()
    language_only = resolve_language_only(args)
    run_name = f"{RUN_NAME}_lang" if language_only else RUN_NAME
    RUN_DIR.mkdir(parents=True, exist_ok=True)
    CKPT_DIR.mkdir(exist_ok=True)

    qk("STEP imports")
    import unsloth  # must come first so Unsloth patches transformers/trl
    import torch
    import transformers
    import trl

    qk(
        f"versions torch={torch.__version__} cuda={torch.cuda.is_available()} "
        f"bf16_supported={torch.cuda.is_bf16_supported()} transformers={transformers.__version__} "
        f"trl={trl.__version__} unsloth={getattr(unsloth, '__version__', '?')}"
    )
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA is not available on this VM")
    props = torch.cuda.get_device_properties(0)
    qk(f"gpu={props.name} vram={props.total_memory / 1024**3:.1f}GB")

    # Resolve TrainerCallback only after unsloth patched transformers, then bind the
    # module-level checkpoint callback onto the real class (fixes missing on_init_end).
    TrainerCallback = load_trainer_callback_base()
    HFCheckpointCallback = bind_trainer_callbacks(TrainerCallback)
    from trl import SFTConfig, SFTTrainer
    from unsloth import FastVisionModel
    from unsloth.trainer import UnslothVisionDataCollator

    manifest = json.loads((DATA_DIR / "manifest.json").read_text(encoding="utf-8"))
    qk("data " + json.dumps(manifest["splits"], ensure_ascii=False))
    train_file = DATA_DIR / "train.jsonl"
    val_file = DATA_DIR / "val.jsonl"
    val_vision_file = DATA_DIR / "val_vision.jsonl"
    val_text_file = DATA_DIR / "val_text.jsonl"
    val_user_file = DATA_DIR / "val_user.jsonl"

    train_rows = read_jsonl(train_file)
    val_vision_rows = read_jsonl(val_vision_file) if val_vision_file.is_file() else []
    val_text_rows = read_jsonl(val_text_file) if val_text_file.is_file() else []
    val_user_rows = read_jsonl(val_user_file) if val_user_file.is_file() else []
    val_rows = (
        val_vision_rows + val_text_rows
        if (val_vision_rows or val_text_rows)
        else read_jsonl(val_file)
    )
    missing = [
        path
        for row in (*train_rows, *val_rows, *val_user_rows)
        if (path := image_path_from_sample(row)) is not None and not Path(path).is_file()
    ]
    n_train_img = sum(1 for row in train_rows if image_path_from_sample(row))
    n_val_img = sum(1 for row in val_rows if image_path_from_sample(row))
    qk(
        f"images train_rows={len(train_rows)} (image={n_train_img} text={len(train_rows) - n_train_img}) "
        f"val_rows={len(val_rows)} (image={n_val_img} text={len(val_rows) - n_val_img}) missing={len(missing)}"
    )
    if missing:
        raise RuntimeError(f"{len(missing)} 张训练图片不存在，例如 {missing[:3]}")

    # T4 (sm75) has no native bf16: use fp16 with GradScaler (fp16=True in SFTConfig).
    bf16_ok = bool(torch.cuda.is_bf16_supported())
    compute_dtype = torch.bfloat16 if bf16_ok else torch.float16
    use_fp16 = not bf16_ok

    def load_fresh_model_and_collator():
        m, tok = FastVisionModel.from_pretrained(
            model_name=MODEL_NAME,
            max_seq_length=MAX_SEQ_LENGTH,
            load_in_4bit=LOAD_IN_4BIT,
            dtype=None if LOAD_IN_4BIT else compute_dtype,
            use_gradient_checkpointing="unsloth",
        )
        m = FastVisionModel.get_peft_model(
            m,
            finetune_vision_layers=not language_only,
            finetune_language_layers=True,
            finetune_attention_modules=True,
            finetune_mlp_modules=True,
            r=LORA_R,
            lora_alpha=LORA_ALPHA,
            lora_dropout=0,
            bias="none",
            random_state=SEED,
            use_rslora=False,
            loftq_config=None,
        )
        FastVisionModel.for_training(m)
        c = UnslothVisionDataCollator(
            m,
            tok,
            max_seq_length=MAX_SEQ_LENGTH,
            train_on_responses_only=True,
            instruction_part="<|im_start|>user\n",
            response_part="<|im_start|>assistant\n",
        )
        return m, tok, c

    qk("STEP load model")
    t0 = time.time()
    model, tokenizer, collator = load_fresh_model_and_collator()
    qk(f"lora_scope={'language-only' if language_only else 'vision+language'}")
    model.print_trainable_parameters()
    qk(
        f"model loaded in {time.time() - t0:.0f}s dtype={next(model.parameters()).dtype} "
        f"device={next(model.parameters()).device}"
    )

    train_ds = MessagesDataset(train_rows)
    val_ds = MessagesDataset(val_rows)
    qk(f"datasets train_rows={len(train_ds)} val_rows={len(val_ds)} (plain map-style, no Arrow)")

    def _decode_ids(ids):
        decoder = tokenizer
        while not hasattr(decoder, "decode"):
            decoder = getattr(decoder, "tokenizer", None)
            if decoder is None:
                raise AttributeError("tokenizer has no decode method")
        return decoder.decode(ids, skip_special_tokens=True).strip()

    def _image_from_sample(sample):
        path = image_path_from_sample(sample)
        if not path:
            raise ValueError(f"{sample.get('id')}: 缺少图片路径")
        from PIL import Image

        with Image.open(path) as image:
            img = image.convert("RGB")
        # Mirror UnslothVisionDataCollator's default image resize (resize="min",
        # resize_dimension=0, qwen3_5 falls back to image_size=512, snap off) so eval
        # feeds the same resolution the model was trained on instead of full-size photos.
        w, h = img.size
        if w > 512:
            new_h = max(1, (h * 512 + w // 2) // w)
            img = img.resize((512, new_h), Image.LANCZOS)
        return img

    # Pre-flight: pick one image row and one text row so both shapes go through the collator.
    probe_idx = []
    img_i = next((i for i in range(len(train_ds)) if image_path_from_sample(train_rows[i])), None)
    txt_i = next((i for i in range(len(train_ds)) if not image_path_from_sample(train_rows[i])), None)
    if img_i is not None:
        probe_idx.append(img_i)
    if txt_i is not None and txt_i not in probe_idx:
        probe_idx.append(txt_i)
    if not probe_idx:
        probe_idx = list(range(min(2, len(train_ds))))
    probe_batch = collator([train_ds[i] for i in probe_idx])
    labels = probe_batch["labels"]
    sup = labels != -100
    n_sup = int(sup.sum())
    seq_len = int(probe_batch["input_ids"].shape[1])
    sample_txt = _decode_ids(labels[sup][:260].tolist())
    qk(
        f"PREFLIGHT seq_len={seq_len} max_seq={MAX_SEQ_LENGTH} supervised_tokens={n_sup} "
        f"total_tokens={labels.numel()} sample={sample_txt[:220]!r}"
    )
    del probe_batch, labels, sup
    torch.cuda.empty_cache()
    if n_sup == 0:
        raise RuntimeError("preflight: no supervised tokens in labels")

    # Longest answers are the ones at risk of truncation; measure them with the real chat template.
    longest_idx = sorted(
        range(len(train_rows)),
        key=lambda i: len(train_rows[i]["messages"][2]["content"]),
        reverse=True,
    )[:6]
    lengths = []
    truncated = 0
    for idx in longest_idx:
        batch = collator([train_ds[idx]])
        n = int(batch["attention_mask"].sum()) if "attention_mask" in batch else int(
            batch["input_ids"].shape[1]
        )
        lengths.append(n)
        if n >= MAX_SEQ_LENGTH:
            truncated += 1
        del batch
    torch.cuda.empty_cache()
    qk(
        f"PREFLIGHT longest_answer_chars={[len(train_rows[i]['messages'][2]['content']) for i in longest_idx]} "
        f"seq_lens={lengths} truncated={truncated}"
    )
    if truncated:
        qk("WARNING truncated samples will lose part of their assistant answer; consider a larger MAX_SEQ_LENGTH")

    class ProgressCallback(TrainerCallback):
        def __init__(self):
            self.total = None
            self.last_step = -1

        def on_train_begin(self, args, state, control, **kwargs):
            self.total = state.max_steps
            qk(
                f"TRAIN_BEGIN total_steps={state.max_steps} epochs={args.num_train_epochs} "
                f"batch={args.per_device_train_batch_size}x{args.gradient_accumulation_steps} "
                f"lr={args.learning_rate}"
            )

        def on_log(self, args, state, control, logs=None, **kwargs):
            if not logs or state.global_step == self.last_step:
                return
            self.last_step = state.global_step
            step = state.global_step
            loss = logs.get("loss")
            parts = [
                f"step={step}/{self.total}",
                f"loss={loss:.4f}" if isinstance(loss, (int, float)) else f"loss={loss}",
                f"epoch={logs.get('epoch')}",
                f"lr={logs.get('learning_rate')}",
            ]
            if "grad_norm" in logs:
                parts.append(f"grad_norm={logs.get('grad_norm')}")
            elapsed = time.time() - t_start
            parts.append(f"elapsed_min={elapsed / 60:.1f}")
            qk(" ".join(parts))

        def on_save(self, args, state, control, **kwargs):
            qk(f"checkpoint saved step={state.global_step}")

        def on_train_end(self, args, state, control, **kwargs):
            qk(f"TRAIN_END step={state.global_step}")

    resume_from = None
    if RESUME:
        if HF_CKPT_REPO:
            qk(f"HF_RESUME checking {HF_CKPT_REPO}")
            try:
                hf_ckpt = download_hf_checkpoint(
                    HF_CKPT_REPO, CKPT_DIR, token=hf_token()
                )
                if hf_ckpt:
                    qk(f"HF_RESUME_DOWNLOADED {hf_ckpt}")
            except Exception as exc:
                qk(
                    "WARNING HF resume download failed, falling back to local: "
                    + redact_secret(f"{type(exc).__name__}: {exc}", hf_token())
                )
        latest_local = find_latest_local_checkpoint(CKPT_DIR)
        if latest_local is not None:
            resume_from = str(latest_local)
            qk(f"RESUME from {resume_from}")

    def build_trainer(active_model, active_tokenizer, active_collator, batch, accum, callback):
        return SFTTrainer(
            model=active_model,
            tokenizer=active_tokenizer,
            data_collator=active_collator,
            train_dataset=train_ds,
            args=SFTConfig(
                per_device_train_batch_size=batch,
                gradient_accumulation_steps=accum,
                num_train_epochs=EPOCHS,
                warmup_steps=5,
                learning_rate=LEARNING_RATE,
                logging_steps=LOGGING_STEPS,
                fp16=use_fp16,
                bf16=bf16_ok,
                optim="adamw_8bit",
                weight_decay=0.001,
                lr_scheduler_type="linear",
                seed=SEED,
                output_dir=str(CKPT_DIR),
                report_to="none",
                disable_tqdm=True,
                save_strategy="steps",
                save_steps=SAVE_STEPS,
                save_total_limit=2,
                remove_unused_columns=False,
                dataset_text_field="",
                dataset_kwargs={"skip_prepare_dataset": True},
                max_length=MAX_SEQ_LENGTH,
                # 3,343 rows / batch 2 = 1,671 full batches; drop the trailing
                # odd sample so Epoch 1 never emits a batch_size=1 batch that
                # breaks TorchDynamo's cached batch_size=2 FX graph (total steps
                # stay 836, aligned with checkpoint-400).
                dataloader_drop_last=True,
            ),
            callbacks=(
                [callback, HFCheckpointCallback(repo_id=HF_CKPT_REPO, token=hf_token())]
                if HF_CKPT_REPO
                else [callback]
            ),
        )

    def _is_cuda_oom(exc) -> bool:
        msg = f"{type(exc).__name__}: {exc}".lower()
        return (
            isinstance(exc, torch.cuda.OutOfMemoryError)
            or "out of memory" in msg
            or "cuda out of memory" in msg
            or "cublas_status_alloc_failed" in msg
        )

    # T4 16GB is tight with 16-bit weights + vision tower gradients: keep the same effective
    # batch (8) and fall back to micro-batch 1 automatically if the first attempt hits OOM.
    train_attempts = [(PER_DEVICE_BATCH, GRAD_ACCUM)]
    if PER_DEVICE_BATCH > 1:
        train_attempts.append((1, GRAD_ACCUM * PER_DEVICE_BATCH))
    stats = None
    train_seconds = 0.0
    train_metrics = {}
    peak_gb = 0.0
    used_batch, used_accum = PER_DEVICE_BATCH, GRAD_ACCUM
    trainer = None
    for attempt_index, (batch, accum) in enumerate(train_attempts):
        if attempt_index > 0:
            import gc
            import shutil

            qk(f"RETRY batch={batch} accum={accum} after OOM (fresh model reload, restarting from step 0)")
            # Drop the failed trainer/model before emptying cache so the caching
            # allocator releases all reserved blocks instead of fragmenting.
            trainer = None
            model = None
            collator = None
            gc.collect()
            torch.cuda.empty_cache()
            if CKPT_DIR.exists():
                shutil.rmtree(CKPT_DIR)
            CKPT_DIR.mkdir(parents=True, exist_ok=True)
            resume_from = None
            model, tokenizer, collator = load_fresh_model_and_collator()
        qk(f"STEP train batch={batch} accum={accum} max_seq={MAX_SEQ_LENGTH}")
        trainer = build_trainer(model, tokenizer, collator, batch, accum, ProgressCallback())
        torch.cuda.reset_peak_memory_stats()
        t0 = time.time()
        try:
            stats = trainer.train(resume_from_checkpoint=resume_from)
        except Exception as exc:
            if _is_cuda_oom(exc) and attempt_index + 1 < len(train_attempts):
                free_gb = (
                    (torch.cuda.get_device_properties(0).total_memory - torch.cuda.memory_reserved(0))
                    / 1024**3
                )
                qk(f"OOM_CAUGHT {type(exc).__name__}: {str(exc)[:200]} reserved_free_gb={free_gb:.2f}")
                continue
            raise
        train_seconds = time.time() - t0
        train_metrics = {k: float(v) for k, v in stats.metrics.items() if isinstance(v, (int, float))}
        peak_gb = torch.cuda.max_memory_reserved() / 1024**3
        used_batch, used_accum = batch, accum
        break
    qk(
        f"TRAIN_DONE minutes={train_seconds / 60:.1f} steps={stats.global_step} "
        f"loss={train_metrics.get('train_loss')} peak_vram={peak_gb:.2f}GB batch={used_batch}x{used_accum}"
    )

    qk("STEP save adapter")
    adapter_dir = RUN_DIR / "lora_adapter"
    model.save_pretrained(str(adapter_dir))
    tokenizer.save_pretrained(str(adapter_dir))
    qk(f"adapter saved: {adapter_dir}")

    # ---------------- eval: tuned vs base ----------------
    qk("STEP eval")
    import sys

    sys.path.insert(0, str(REPO_DIR / "tools" / "food_lora"))
    import eval_utils as eu

    model_device = next(model.parameters()).device

    @torch.inference_mode()
    def generate_answer(sample, max_new_tokens=EVAL_MAX_NEW_TOKENS):
        messages = sample["messages"][:2]
        prompt = tokenizer.apply_chat_template(
            messages, add_generation_prompt=True, tokenize=False
        )
        path = image_path_from_sample(sample)
        if path is not None:
            inputs = tokenizer(
                images=[_image_from_sample(sample)],
                text=[prompt],
                add_special_tokens=False,
                return_tensors="pt",
            )
        else:
            inputs = tokenizer(
                text=[prompt],
                add_special_tokens=False,
                return_tensors="pt",
            )
        inputs = inputs.to(model_device)
        output = model.generate(
            **inputs, max_new_tokens=max_new_tokens, do_sample=False, use_cache=True
        )
        return _decode_ids(output[0][inputs["input_ids"].shape[1] :])

    lib_matcher = None
    seed_json = REPO_DIR / "assets" / "seed_foods.json"
    if seed_json.is_file():
        try:
            from food_name_matcher import FoodLibraryMatcher

            lib_matcher = FoodLibraryMatcher(
                seed_json, REPO_DIR / "lib" / "core" / "data" / "meal_combos.dart"
            )
        except Exception as exc:
            qk(f"lib_matcher unavailable: {exc}")

    def _lib_hit_summary(samples, outputs):
        if lib_matcher is None:
            return None
        total, hits = 0, 0
        for sample, out in zip(samples, outputs):
            pred = eu.decode_json_object(out) or {}
            names = []
            if sample["task"] == "vision":
                names = []
                for d in (pred.get("dishes") or []):
                    if not isinstance(d, dict):
                        continue
                    names.append(d.get("name"))
                    for alt in d.get("alternatives") or []:
                        if alt:
                            names.append(alt)
            elif "name" in pred:
                names = [pred.get("name")]
            else:
                names = [it.get("name") for it in (pred.get("items") or []) if isinstance(it, dict)]
            for name in names:
                if not name:
                    continue
                total += 1
                if lib_matcher.find_local_match(str(name)) is not None:
                    hits += 1
        return {"names": total, "local_match_rate": round(hits / total, 4) if total else None}

    def run_eval(samples, label):
        outputs = []
        for index, sample in enumerate(samples, 1):
            outputs.append(generate_answer(sample))
            if index % 2 == 0 or index == len(samples):
                qk(
                    f"eval[{label}] {index}/{len(samples)} "
                    f"elapsed_min={(time.time() - t_start) / 60:.0f}"
                )
        scores, summary = eu.score_outputs(samples, outputs, matcher=lib_matcher)
        summary["local_library_match"] = _lib_hit_summary(samples, outputs)
        return scores, summary, outputs

    reset_torch_dynamo()
    FastVisionModel.for_inference(model)
    # Stratified deterministic sample across vision and text val splits.
    rng_eval = random.Random(SEED)
    if val_vision_rows or val_text_rows:
        per_group = max(4, EVAL_SAMPLES // 2)
        eval_samples = rng_eval.sample(val_vision_rows, min(per_group, len(val_vision_rows))) + (
            rng_eval.sample(val_text_rows, min(per_group, len(val_text_rows))) if val_text_rows else []
        )
        rng_eval.shuffle(eval_samples)
    else:
        eval_samples = rng_eval.sample(val_rows, min(EVAL_SAMPLES, len(val_rows)))
    eval_ids = [sample["id"] for sample in eval_samples]
    qk(f"eval samples={len(eval_samples)} distinct_classes={len({i.split('/')[0] for i in eval_ids})}")
    tuned_scores, tuned_summary, tuned_outputs = run_eval(eval_samples, "tuned")
    qk("TUNED " + json.dumps(tuned_summary["overall"], ensure_ascii=False))
    print(eu.to_markdown(tuned_summary), flush=True)

    base_summary = None
    base_outputs = None
    if RUN_BASE_EVAL:
        try:
            with model.disable_adapter():
                _, base_summary, base_outputs = run_eval(eval_samples, "base")
            qk("BASE " + json.dumps(base_summary["overall"], ensure_ascii=False))
            print(eu.to_markdown(base_summary), flush=True)
        except AttributeError as exc:
            qk(f"BASE_EVAL_SKIPPED {exc}")

    tuned_user_summary = None
    base_user_summary = None
    user_eval_samples: list = []
    if val_user_rows:
        qk(f"STEP eval val_user rows={len(val_user_rows)}")
        # Evaluate the full isolated user validation split by default (it is small).
        max_user_eval = int(os.environ.get("QK_EVAL_USER_SAMPLES", "0"))
        user_eval_samples = (
            rng_eval.sample(val_user_rows, max_user_eval)
            if max_user_eval > 0 and len(val_user_rows) > max_user_eval
            else list(val_user_rows)
        )
        _, tuned_user_summary, _ = run_eval(user_eval_samples, "tuned_user")
        qk("TUNED_USER " + json.dumps(tuned_user_summary["overall"], ensure_ascii=False))
        print(eu.to_markdown(tuned_user_summary), flush=True)
        if RUN_BASE_EVAL:
            try:
                with model.disable_adapter():
                    _, base_user_summary, _ = run_eval(user_eval_samples, "base_user")
                qk("BASE_USER " + json.dumps(base_user_summary["overall"], ensure_ascii=False))
            except AttributeError as exc:
                qk(f"BASE_USER_EVAL_SKIPPED {exc}")

    report = {
        "mode": "vision",
        "model": MODEL_NAME,
        "run_name": run_name,
        "language_only_lora": language_only,
        "finetune_vision_layers": not language_only,
        "val_file": str(val_file),
        "eval_samples": len(eval_samples),
        "eval_sample_ids": eval_ids,
        "max_seq_length": MAX_SEQ_LENGTH,
        "data": {
            "splits": manifest.get("splits"),
            "excluded": manifest.get("excluded"),
            "source": manifest.get("source"),
        },
        "train": {
            "steps": stats.global_step,
            "minutes": round(train_seconds / 60, 1),
            "metrics": train_metrics,
            "peak_vram_gb": round(peak_gb, 2),
            "epochs": EPOCHS,
            "per_device_batch": used_batch,
            "grad_accum": used_accum,
            "learning_rate": LEARNING_RATE,
            "lora_r": LORA_R,
            "lora_alpha": LORA_ALPHA,
        },
        "tuned": tuned_summary,
        "base": base_summary,
        "tuned_user": tuned_user_summary,
        "base_user": base_user_summary,
        "val_user_file": str(val_user_file) if val_user_rows else None,
        "val_user_samples": len(val_user_rows),
    }
    (RUN_DIR / "eval_report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    with (RUN_DIR / "eval_predictions.jsonl").open("w", encoding="utf-8") as handle:
        for sample, output in zip(eval_samples, tuned_outputs):
            handle.write(
                json.dumps(
                    {
                        "id": sample["id"],
                        "task": sample["task"],
                        "output": output,
                        "gold": sample["messages"][2]["content"],
                    },
                    ensure_ascii=False,
                )
                + "\n"
            )
    if base_outputs is not None:
        with (RUN_DIR / "eval_predictions_base.jsonl").open("w", encoding="utf-8") as handle:
            for sample, output in zip(eval_samples, base_outputs):
                handle.write(
                    json.dumps(
                        {
                            "id": sample["id"],
                            "task": sample["task"],
                            "output": output,
                            "gold": sample["messages"][2]["content"],
                        },
                        ensure_ascii=False,
                    )
                    + "\n"
                )
    qk("eval report saved")

    status = {
        "run_name": run_name,
        "language_only_lora": language_only,
        "total_minutes": round((time.time() - t_start) / 60, 1),
        "train_minutes": round(train_seconds / 60, 1),
        "steps": stats.global_step,
        "train_loss": train_metrics.get("train_loss"),
        "peak_vram_gb": round(peak_gb, 2),
        "tuned_overall": tuned_summary["overall"],
        "base_overall": base_summary["overall"] if base_summary else None,
        "finetune_vision_layers": not language_only,
        "tuned_user_overall": tuned_user_summary["overall"] if tuned_user_summary else None,
    }
    (RUN_DIR / "run_status.json").write_text(
        json.dumps(status, ensure_ascii=False, indent=2), encoding="utf-8"
    )

    qk("STEP artifacts")
    import zipfile

    artifacts = RUN_DIR / "artifacts.zip"
    with zipfile.ZipFile(artifacts, "w", zipfile.ZIP_DEFLATED) as zf:
        for name in (
            "eval_report.json",
            "eval_predictions.jsonl",
            "eval_predictions_base.jsonl",
            "run_status.json",
        ):
            path = RUN_DIR / name
            if path.is_file():
                zf.write(path, name)
        for path in sorted(adapter_dir.rglob("*")):
            if path.is_file():
                zf.write(path, f"lora_adapter/{path.relative_to(adapter_dir).as_posix()}")
    qk(f"ARTIFACTS {artifacts} size_mb={artifacts.stat().st_size / 1024**2:.1f}")
    if HF_CKPT_REPO:
        try:
            if upload_final_artifacts(RUN_DIR, repo_id=HF_CKPT_REPO, token=hf_token()):
                qk(f"HF_FINAL_SYNCED repo={HF_CKPT_REPO} path=final/")
        except Exception as exc:
            qk(
                "WARNING HF_FINAL_UPLOAD_FAILED: "
                + redact_secret(f"{type(exc).__name__}: {exc}", hf_token())
            )
    qk("ALL_DONE total_min=" + str(status["total_minutes"]))


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException:
        print("[QK] FAILED:\n" + traceback.format_exc(), flush=True)
        raise SystemExit(1)
