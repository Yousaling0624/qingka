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

MODEL_NAME = "unsloth/Qwen3.5-2B"
# Measured on the 1991-image ChineseFoodNet subset: after the collator's default width<=512
# resize the longest row is 1634 tokens (median 990), so 2048 leaves headroom without padding waste.
MAX_SEQ_LENGTH = 2048
EPOCHS = 3
PER_DEVICE_BATCH = 2
GRAD_ACCUM = 4
LEARNING_RATE = 2e-4
LORA_R = 16
LORA_ALPHA = 16
SAVE_STEPS = 100
EVAL_SAMPLES = 32
# Assistant answers on the val split run up to 761 tokens; 896 avoids truncating the longest dish list.
EVAL_MAX_NEW_TOKENS = 896
RUN_BASE_EVAL = True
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


def parse_args(argv=None):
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
    args, _ = parser.parse_known_args(argv)
    return args


def main():
    t_start = time.time()
    args = parse_args()
    language_only = bool(args.language_only_lora)
    run_name = f"{RUN_NAME}_lang" if language_only else RUN_NAME
    RUN_DIR.mkdir(parents=True, exist_ok=True)
    CKPT_DIR.mkdir(exist_ok=True)

    qk("STEP imports")
    import torch
    import transformers
    import trl
    import unsloth

    qk(
        f"versions torch={torch.__version__} cuda={torch.cuda.is_available()} "
        f"bf16_supported={torch.cuda.is_bf16_supported()} transformers={transformers.__version__} "
        f"trl={trl.__version__} unsloth={getattr(unsloth, '__version__', '?')}"
    )
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA is not available on this VM")
    props = torch.cuda.get_device_properties(0)
    qk(f"gpu={props.name} vram={props.total_memory / 1024**3:.1f}GB")

    from transformers import TrainerCallback
    from trl import SFTConfig, SFTTrainer
    from unsloth import FastVisionModel
    from unsloth.trainer import UnslothVisionDataCollator

    manifest = json.loads((DATA_DIR / "manifest.json").read_text(encoding="utf-8"))
    qk("data " + json.dumps(manifest["splits"], ensure_ascii=False))
    train_file = DATA_DIR / "train.jsonl"
    val_file = DATA_DIR / "val.jsonl"

    train_rows = read_jsonl(train_file)
    val_rows = read_jsonl(val_file)
    missing = [
        path
        for row in (*train_rows, *val_rows)
        if not (path := image_path_from_sample(row)) or not Path(path).is_file()
    ]
    qk(f"images train_rows={len(train_rows)} val_rows={len(val_rows)} missing={len(missing)}")
    if missing:
        raise RuntimeError(f"{len(missing)} 张训练图片不存在，例如 {missing[:3]}")

    qk("STEP load model")
    t0 = time.time()
    model, tokenizer = FastVisionModel.from_pretrained(
        model_name=MODEL_NAME,
        max_seq_length=MAX_SEQ_LENGTH,
        load_in_4bit=False,
        use_gradient_checkpointing="unsloth",
    )
    qk(f"lora_scope={'language-only' if language_only else 'vision+language'}")
    model = FastVisionModel.get_peft_model(
        model,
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
    model.print_trainable_parameters()
    qk(
        f"model loaded in {time.time() - t0:.0f}s dtype={next(model.parameters()).dtype} "
        f"device={next(model.parameters()).device}"
    )

    train_ds = MessagesDataset(train_rows)
    val_ds = MessagesDataset(val_rows)
    qk(f"datasets train_rows={len(train_ds)} val_rows={len(val_ds)} (plain map-style, no Arrow)")

    FastVisionModel.for_training(model)
    collator = UnslothVisionDataCollator(
        model,
        tokenizer,
        max_seq_length=MAX_SEQ_LENGTH,
        train_on_responses_only=True,
        instruction_part="<|im_start|>user\n",
        response_part="<|im_start|>assistant\n",
    )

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

    # Pre-flight: the collator must decode the photo, see the image tokens, and keep the assistant JSON.
    probe_rows = [train_ds[i] for i in range(min(2, len(train_ds)))]
    probe_batch = collator(probe_rows)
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
            if step <= 10 or step % 25 == 0 or (self.total and step >= self.total):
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
                parts.append(f"elapsed_min={elapsed / 60:.0f}")
                qk(" ".join(parts))

        def on_save(self, args, state, control, **kwargs):
            qk(f"checkpoint saved step={state.global_step}")

        def on_train_end(self, args, state, control, **kwargs):
            qk(f"TRAIN_END step={state.global_step}")

    resume_from = None
    if RESUME and CKPT_DIR.exists():
        checkpoints = sorted(
            (p for p in CKPT_DIR.glob("checkpoint-*") if p.name.split("-")[-1].isdigit()),
            key=lambda p: int(p.name.split("-")[-1]),
        )
        if checkpoints:
            resume_from = str(checkpoints[-1])
            qk(f"RESUME from {resume_from}")

    def build_trainer(batch, accum, callback):
        return SFTTrainer(
            model=model,
            tokenizer=tokenizer,
            data_collator=collator,
            train_dataset=train_ds,
            args=SFTConfig(
                per_device_train_batch_size=batch,
                gradient_accumulation_steps=accum,
                num_train_epochs=EPOCHS,
                warmup_steps=5,
                learning_rate=LEARNING_RATE,
                logging_steps=10,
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
            ),
            callbacks=[callback],
        )

    # T4 16GB is tight with float32 weights + vision tower gradients: keep the same effective
    # batch (8) and fall back to micro-batch 1 automatically if the first attempt hits OOM.
    train_attempts = [(PER_DEVICE_BATCH, GRAD_ACCUM)]
    if PER_DEVICE_BATCH > 1:
        train_attempts.append((1, GRAD_ACCUM * PER_DEVICE_BATCH))
    stats = None
    train_seconds = 0.0
    train_metrics = {}
    peak_gb = 0.0
    used_batch, used_accum = PER_DEVICE_BATCH, GRAD_ACCUM
    for attempt_index, (batch, accum) in enumerate(train_attempts):
        if attempt_index > 0:
            import gc
            import shutil

            qk(f"RETRY batch={batch} accum={accum} after OOM (restarting from step 0)")
            trainer = None
            torch.cuda.empty_cache()
            gc.collect()
            torch.cuda.empty_cache()
            if CKPT_DIR.exists():
                shutil.rmtree(CKPT_DIR)
            CKPT_DIR.mkdir(parents=True, exist_ok=True)
            resume_from = None
        qk(f"STEP train batch={batch} accum={accum} max_seq={MAX_SEQ_LENGTH}")
        trainer = build_trainer(batch, accum, ProgressCallback())
        torch.cuda.reset_peak_memory_stats()
        t0 = time.time()
        try:
            stats = trainer.train(resume_from_checkpoint=resume_from)
        except Exception as exc:
            is_oom = isinstance(exc, torch.cuda.OutOfMemoryError) or "out of memory" in str(exc).lower()
            if is_oom and attempt_index + 1 < len(train_attempts):
                qk(f"OOM_CAUGHT {type(exc).__name__}: {str(exc)[:200]}")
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
        inputs = tokenizer(
            images=[_image_from_sample(sample)],
            text=[prompt],
            add_special_tokens=False,
            return_tensors="pt",
        ).to(model_device)
        output = model.generate(
            **inputs, max_new_tokens=max_new_tokens, do_sample=False, use_cache=True
        )
        return _decode_ids(output[0][inputs["input_ids"].shape[1] :])

    def run_eval(samples, label):
        outputs = []
        for index, sample in enumerate(samples, 1):
            outputs.append(generate_answer(sample))
            if index % 2 == 0 or index == len(samples):
                qk(
                    f"eval[{label}] {index}/{len(samples)} "
                    f"elapsed_min={(time.time() - t_start) / 60:.0f}"
                )
        scores, summary = eu.score_outputs(samples, outputs)
        return scores, summary, outputs

    FastVisionModel.for_inference(model)
    # val.jsonl is ordered by class folder; taking the first N would evaluate only ~8 classes.
    # Deterministic random sample across the full val split keeps dish classes representative.
    eval_samples = random.Random(SEED).sample(val_rows, min(EVAL_SAMPLES, len(val_rows)))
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
    qk("ALL_DONE total_min=" + str(status["total_minutes"]))


try:
    main()
except SystemExit:
    raise
except BaseException:
    print("[QK] FAILED:\n" + traceback.format_exc(), flush=True)
    raise SystemExit(1)
