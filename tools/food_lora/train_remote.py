# Runs in the Colab VM kernel via `colab exec --timeout 0 -f train_remote.py`.
# Text-mode Qwen3.5-2B LoRA training + eval for QingKa (mirrors tools/food_lora/train_qwen35_food_lora.ipynb).
import os

os.environ.setdefault("HF_HOME", "/content/.cache/huggingface")
os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")

import json
import time
import traceback
from collections import defaultdict
from pathlib import Path

REPO_DIR = Path("/content/qingka")
RUN_DIR = Path("/content/qingka_run")
CKPT_DIR = RUN_DIR / "checkpoints"
DATA_DIR = Path("/content/food_lora_data")

MODEL_NAME = "unsloth/Qwen3.5-2B"
MAX_SEQ_LENGTH = 2048
EPOCHS = 3
PER_DEVICE_BATCH = 2
GRAD_ACCUM = 4
LEARNING_RATE = 2e-4
LORA_R = 16
LORA_ALPHA = 16
SAVE_STEPS = 100
EVAL_PER_TASK = 10
RUN_BASE_EVAL = True
SEED = 3407
RUN_NAME = f"qwen35_2b_food_text_r{LORA_R}_e{EPOCHS}"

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


def main():
    t_start = time.time()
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

    from datasets import load_dataset
    from transformers import TrainerCallback
    from trl import SFTConfig, SFTTrainer
    from unsloth import FastVisionModel
    from unsloth.trainer import UnslothVisionDataCollator

    manifest = json.loads((DATA_DIR / "manifest.json").read_text(encoding="utf-8"))
    qk("data " + json.dumps(manifest["splits"], ensure_ascii=False))
    train_file = DATA_DIR / "train.jsonl"
    val_file = DATA_DIR / "val.jsonl"

    qk("STEP load model")
    t0 = time.time()
    model, tokenizer = FastVisionModel.from_pretrained(
        model_name=MODEL_NAME,
        max_seq_length=MAX_SEQ_LENGTH,
        load_in_4bit=False,
        use_gradient_checkpointing="unsloth",
    )
    model = FastVisionModel.get_peft_model(
        model,
        finetune_vision_layers=False,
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

    train_ds = load_dataset("json", data_files=str(train_file), split="train").select_columns(
        ["messages"]
    )
    val_ds = load_dataset("json", data_files=str(val_file), split="train").select_columns(
        ["messages"]
    )
    qk(f"datasets train_rows={len(train_ds)} val_rows={len(val_ds)}")

    FastVisionModel.for_training(model)
    collator = UnslothVisionDataCollator(
        model,
        tokenizer,
        train_on_responses_only=True,
        instruction_part="<|im_start|>user\n",
        response_part="<|im_start|>assistant\n",
    )

    # Pre-flight: make sure the response masker keeps the assistant JSON labels.
    try:
        probe = [train_ds[i] for i in range(min(2, len(train_ds)))]
        probe_batch = collator(probe)
        labels = probe_batch["labels"]
        sup = labels != -100
        n_sup = int(sup.sum())
        dec = tokenizer
        while not hasattr(dec, "decode"):
            dec = dec.tokenizer
        sample_txt = dec.decode(labels[sup][:260], skip_special_tokens=False)
        qk(
            f"PREFLIGHT supervised_tokens={n_sup} total_tokens={labels.numel()} "
            f"sample={sample_txt[:220]!r}"
        )
        del probe_batch, labels, sup
        torch.cuda.empty_cache()
        if n_sup == 0:
            raise SystemExit("preflight: no supervised tokens in labels")
    except SystemExit:
        raise
    except Exception as exc:
        qk(f"PREFLIGHT_WARN {type(exc).__name__}: {exc}")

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
            if step == 10 or step % 100 == 0 or (self.total and step >= self.total):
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

    trainer = SFTTrainer(
        model=model,
        tokenizer=tokenizer,
        data_collator=collator,
        train_dataset=train_ds,
        args=SFTConfig(
            per_device_train_batch_size=PER_DEVICE_BATCH,
            gradient_accumulation_steps=GRAD_ACCUM,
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
        callbacks=[ProgressCallback()],
    )

    qk("STEP train")
    t0 = time.time()
    stats = trainer.train()
    train_seconds = time.time() - t0
    train_metrics = {k: float(v) for k, v in stats.metrics.items() if isinstance(v, (int, float))}
    peak_gb = torch.cuda.max_memory_reserved() / 1024**3
    qk(
        f"TRAIN_DONE minutes={train_seconds / 60:.1f} steps={stats.global_step} "
        f"loss={train_metrics.get('train_loss')} peak_vram={peak_gb:.2f}GB"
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

    def _decode_ids(ids):
        decoder = tokenizer
        while not hasattr(decoder, "decode"):
            decoder = getattr(decoder, "tokenizer", None)
            if decoder is None:
                raise AttributeError("tokenizer has no decode method")
        return decoder.decode(ids, skip_special_tokens=True).strip()

    @torch.inference_mode()
    def generate_answer(sample, max_new_tokens=384):
        messages = sample["messages"][:2]
        prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True, tokenize=False)
        inputs = tokenizer(text=[prompt], add_special_tokens=False, return_tensors="pt").to(model_device)
        output = model.generate(
            **inputs, max_new_tokens=max_new_tokens, do_sample=False, use_cache=True
        )
        return _decode_ids(output[0][inputs["input_ids"].shape[1]:])

    def pick_eval_samples(path, per_task):
        rows = read_jsonl(path)
        by_task = defaultdict(list)
        for row in rows:
            by_task[row["task"]].append(row)
        chosen = []
        for task in sorted(by_task):
            chosen.extend(by_task[task][:per_task])
        return chosen

    def run_eval(samples, label):
        outputs = []
        for index, sample in enumerate(samples, 1):
            outputs.append(generate_answer(sample))
            if index % 10 == 0 or index == len(samples):
                qk(f"eval[{label}] {index}/{len(samples)} elapsed_min={(time.time() - t_start) / 60:.0f}")
        scores, summary = eu.score_outputs(samples, outputs)
        return scores, summary, outputs

    FastVisionModel.for_inference(model)
    eval_samples = pick_eval_samples(val_file, EVAL_PER_TASK)
    qk(f"eval samples={len(eval_samples)}")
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
        "mode": "text",
        "model": MODEL_NAME,
        "run_name": RUN_NAME,
        "val_file": str(val_file),
        "eval_per_task": EVAL_PER_TASK,
        "train": {
            "steps": stats.global_step,
            "minutes": round(train_seconds / 60, 1),
            "metrics": train_metrics,
            "peak_vram_gb": round(peak_gb, 2),
            "epochs": EPOCHS,
            "per_device_batch": PER_DEVICE_BATCH,
            "grad_accum": GRAD_ACCUM,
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
                        {"id": sample["id"], "task": sample["task"], "output": output},
                        ensure_ascii=False,
                    )
                    + "\n"
                )
    qk("eval report saved")

    # ---------------- demo ----------------
    qk("STEP demo")
    describe_prompt = next(
        s for s in read_jsonl(train_file) if s["task"] == "describe"
    )["messages"][0]["content"]
    demo_message = "中午吃了两碗米饭、一份番茄炒蛋，再加一根油条"
    demo_messages = [
        {"role": "system", "content": describe_prompt},
        {"role": "user", "content": f"当前待记录清单：[]\n最新一句话：{demo_message}"},
    ]
    demo_prompt = tokenizer.apply_chat_template(
        demo_messages, add_generation_prompt=True, tokenize=False
    )
    demo_inputs = tokenizer(text=[demo_prompt], add_special_tokens=False, return_tensors="pt").to(
        model_device
    )
    with torch.inference_mode():
        demo_out = model.generate(
            **demo_inputs, max_new_tokens=384, do_sample=False, use_cache=True
        )
    demo_text = _decode_ids(demo_out[0][demo_inputs["input_ids"].shape[1]:])
    qk("DEMO " + demo_text.replace("\n", " ")[:500])

    status = {
        "run_name": RUN_NAME,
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
    qk("ALL_DONE total_min=" + str(status["total_minutes"]))


try:
    main()
except SystemExit:
    raise
except BaseException:
    print("[QK] FAILED:\n" + traceback.format_exc(), flush=True)
    raise SystemExit(1)
