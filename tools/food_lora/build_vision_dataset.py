#!/usr/bin/env python3
"""Build a Qwen3.5 vision SFT dataset for QingKa's photo-recognition prompt.

Input is a CSV with one row per dish and ``image`` pointing to a photo; rows
sharing the same ``image`` become one sample with several ``dishes`` (multi-dish
photos are supported). The system prompt and JSON contract mirror
``AiService._systemPrompt`` / ``AiService._parseContent`` in
``lib/core/services/ai_service.dart``.

Example::

    python tools/food_lora/build_vision_dataset.py \\
        --labels tools/food_lora/vision_labels.example.csv \\
        --images-dir /content/vision_images \\
        --out-dir /content/vision_food_lora_data

Required CSV columns:
    image, dish_name, category, grams, calories, protein_g, fat_g, carbs_g, sodium_mg

Optional CSV columns:
    portion_label, units ("个=35;份=200"), bbox ("x,y,w,h" normalized),
    confidence, assumptions ("按餐馆做法估算|未包含米饭"),
    grams_min, grams_max, calories_min, calories_max, note, image_quality

When labels come from ``auto_label.py``, pass ``--review-queue review_queue.csv
--exclude-flags name_no_majority,food_detection_disagrees,non_food,all_dishes_dropped``
to drop entire images whose silver labels are too uncertain for training.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import random
import sys
from collections import Counter
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402

# Legacy user text kept only as a fallback reference; default builds now use
# `bd.load_photo_instruction(...)` (AiPrompts.photoInstruction).
PHOTO_USER_TEXT = (
    "请分析这张食物照片，优先按整餐识别；盖饭、便当、面食套餐请合并成一条记录，"
    "再估算份量与营养。"
)
REQUIRED_COLUMNS = (
    "image",
    "dish_name",
    "category",
    "grams",
    "calories",
    "protein_g",
    "fat_g",
    "carbs_g",
    "sodium_mg",
)


class VisionDatasetError(bd.DatasetError):
    """Raised when the CSV or a generated vision sample breaks the contract."""


def _float(row: dict[str, str], key: str, *, required: bool = True) -> float | None:
    raw = (row.get(key) or "").strip()
    if not raw:
        if required:
            raise VisionDatasetError(f"第 {row.get('_line', '?')} 行缺少 {key}")
        return None
    try:
        value = float(raw)
    except ValueError as exc:
        raise VisionDatasetError(
            f"第 {row.get('_line', '?')} 行 {key}={raw!r} 不是数字"
        ) from exc
    if value != value or value in (float("inf"), float("-inf")):
        raise VisionDatasetError(f"第 {row.get('_line', '?')} 行 {key} 不是有限数字")
    return value


def parse_units(raw: str) -> list[dict[str, Any]]:
    units: list[dict[str, Any]] = []
    seen: set[str] = set()
    for part in (raw or "").split(";"):
        part = part.strip()
        if not part:
            continue
        if "=" not in part:
            raise VisionDatasetError(f"units 格式应为 标签=克数;标签=克数，收到 {part!r}")
        label, grams_text = part.split("=", 1)
        label = label.strip()
        try:
            grams = float(grams_text)
        except ValueError as exc:
            raise VisionDatasetError(f"units 中 {part!r} 的克数无效") from exc
        if not label or not (0.1 <= grams <= 3000):
            raise VisionDatasetError(f"units 中 {part!r} 超出范围")
        if label in seen:
            continue
        seen.add(label)
        units.append({"label": label, "grams": bd.number(grams, 2)})
        if len(units) >= 6:
            break
    return units


def parse_bbox(raw: str) -> list[float]:
    parts = [part.strip() for part in (raw or "").split(",")]
    if len(parts) != 4:
        raise VisionDatasetError(f"bbox 格式应为 x,y,w,h，收到 {raw!r}")
    try:
        x, y, w, h = (float(part) for part in parts)
    except ValueError as exc:
        raise VisionDatasetError(f"bbox 不是数字: {raw!r}") from exc
    if not (0 <= x <= 0.99 and 0 <= y <= 0.99 and 0.02 <= w <= 1 and 0.02 <= h <= 1):
        raise VisionDatasetError(f"bbox 超出范围（应为 0-1 归一化坐标）: {raw!r}")
    return [round(x, 4), round(y, 4), round(w, 4), round(h, 4)]


def build_dish(row: dict[str, str]) -> dict[str, Any]:
    line = row.get("_line", "?")
    name = (row.get("dish_name") or "").strip()
    category = (row.get("category") or "").strip()
    if not name:
        raise VisionDatasetError(f"第 {line} 行 dish_name 为空")
    if category not in bd.ALLOWED_CATEGORIES:
        raise VisionDatasetError(f"第 {line} 行分类非法: {category!r}")
    grams = _float(row, "grams")
    calories = _float(row, "calories")
    assert grams is not None and calories is not None
    if not (1 <= grams <= 3000):
        raise VisionDatasetError(f"第 {line} 行 grams 应在 1-3000，收到 {grams}")
    if calories <= 0:
        raise VisionDatasetError(f"第 {line} 行 calories 必须 > 0")
    confidence = _float(row, "confidence", required=False)
    if confidence is None:
        confidence = 0.7
    if not (0 <= confidence <= 1):
        raise VisionDatasetError(f"第 {line} 行 confidence 应在 0-1")

    dish: dict[str, Any] = {
        "name": name,
        "category": category,
        "grams": bd.number(grams, 1),
    }
    grams_min = _float(row, "grams_min", required=False)
    grams_max = _float(row, "grams_max", required=False)
    if grams_min is not None or grams_max is not None:
        if grams_min is None or grams_max is None or not (0 < grams_min <= grams_max <= 3000):
            raise VisionDatasetError(f"第 {line} 行 grams_min/grams_max 需成对且 0 < min <= max")
        dish["grams_range"] = [bd.number(grams_min, 1), bd.number(grams_max, 1)]

    dish["calories"] = bd.round_half_up(calories)
    calories_min = _float(row, "calories_min", required=False)
    calories_max = _float(row, "calories_max", required=False)
    if calories_min is not None or calories_max is not None:
        if calories_min is None or calories_max is None or not (0 <= calories_min <= calories_max):
            raise VisionDatasetError(f"第 {line} 行 calories_min/calories_max 需成对且 0 <= min <= max")
        dish["calories_range"] = [bd.round_half_up(calories_min), bd.round_half_up(calories_max)]

    for key, digits in (("protein_g", 1), ("fat_g", 1), ("carbs_g", 1), ("sodium_mg", 0)):
        value = _float(row, key)
        assert value is not None
        if value < 0:
            raise VisionDatasetError(f"第 {line} 行 {key} 不能为负")
        dish[key] = bd.number(value, digits) if digits else bd.round_half_up(value)

    dish["confidence"] = bd.number(confidence, 2)
    bbox_raw = (row.get("bbox") or "").strip()
    if bbox_raw:
        dish["bbox"] = parse_bbox(bbox_raw)
    portion_label = (row.get("portion_label") or "").strip()
    if portion_label:
        dish["portion_label"] = portion_label
    units_raw = (row.get("units") or "").strip()
    if units_raw:
        units = parse_units(units_raw)
        if units:
            dish["units"] = units
    assumptions_raw = (row.get("assumptions") or "").strip()
    dish["assumptions"] = (
        [part.strip() for part in assumptions_raw.split("|") if part.strip()]
        if assumptions_raw
        else ["按照片估算"]
    )
    return dish


def validate_vision_sample(sample: dict[str, Any]) -> None:
    sid = sample.get("id", "<no id>")
    messages = sample.get("messages")
    if not isinstance(messages, list) or len(messages) != 3:
        raise VisionDatasetError(f"{sid}: messages 必须为 3 条")
    if messages[0]["role"] != "system" or messages[1]["role"] != "user" or messages[2]["role"] != "assistant":
        raise VisionDatasetError(f"{sid}: 角色顺序应为 system/user/assistant")
    content = messages[1]["content"]
    if not isinstance(content, list) or not any(
        isinstance(part, dict) and part.get("type") == "image" and part.get("image")
        for part in content
    ):
        raise VisionDatasetError(f"{sid}: user 消息缺少图片")
    try:
        answer = json.loads(messages[2]["content"])
    except json.JSONDecodeError as exc:
        raise VisionDatasetError(f"{sid}: assistant 不是 JSON: {exc}") from exc
    dishes = answer.get("dishes")
    if not isinstance(dishes, list) or not dishes:
        raise VisionDatasetError(f"{sid}: dishes 不能为空")
    for dish in dishes:
        if not isinstance(dish.get("name"), str) or not dish["name"].strip():
            raise VisionDatasetError(f"{sid}: 菜名为空")
        if dish.get("category") not in bd.ALLOWED_CATEGORIES:
            raise VisionDatasetError(f"{sid}: category 非法")
        if not (1 <= dish.get("grams", 0) <= 3000):
            raise VisionDatasetError(f"{sid}: grams 越界")
        if dish.get("calories", 0) <= 0:
            raise VisionDatasetError(f"{sid}: calories 必须 > 0")
        for key in ("protein_g", "fat_g", "carbs_g", "sodium_mg"):
            if dish.get(key, -1) < 0:
                raise VisionDatasetError(f"{sid}: {key} 为负")
        if not (0 <= dish.get("confidence", -1) <= 1):
            raise VisionDatasetError(f"{sid}: confidence 越界")
        if not isinstance(dish.get("assumptions"), list):
            raise VisionDatasetError(f"{sid}: assumptions 应为数组")
        if "bbox" in dish:
            x, y, w, h = dish["bbox"]
            if not (0 <= x <= 1 and 0 <= y <= 1 and 0 < w <= 1 and 0 < h <= 1):
                raise VisionDatasetError(f"{sid}: bbox 越界")
        if "units" in dish:
            labels = [unit["label"] for unit in dish["units"]]
            if len(labels) != len(set(labels)) or len(labels) > 6:
                raise VisionDatasetError(f"{sid}: units 标签重复或超过 6 个")


def load_review_flags(path: Path) -> dict[str, set[str]]:
    """Read ``review_queue.csv`` from auto_label.py into ``{image: {flag, ...}}``."""

    if not path.exists():
        raise VisionDatasetError(f"找不到复核队列: {path}")
    result: dict[str, set[str]] = {}
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle)
        columns = reader.fieldnames or []
        if "image" not in columns or "flags" not in columns:
            raise VisionDatasetError(f"复核队列缺少 image/flags 列: {path}")
        for row in reader:
            image = (row.get("image") or "").strip()
            if not image:
                continue
            flags = {flag for flag in (row.get("flags") or "").split(";") if flag}
            if flags:
                result.setdefault(image, set()).update(flags)
    return result


def build_vision_dataset(
    *,
    labels_path: Path,
    images_dir: Path,
    ai_service_path: Path,
    out_dir: Path,
    val_ratio: float,
    seed: int,
    review_queue_path: Path | None = None,
    exclude_flags: tuple[str, ...] | list[str] = (),
    image_prefix: str | None = None,
) -> dict[str, Any]:
    if not (0 < val_ratio < 1):
        raise VisionDatasetError("--val-ratio 必须在 (0, 1) 之间")
    prompts = bd.load_prompts(ai_service_path)
    photo_instruction = bd.load_photo_instruction(ai_service_path)
    if not labels_path.exists():
        raise VisionDatasetError(f"找不到标注文件: {labels_path}")

    groups: dict[str, list[dict[str, str]]] = {}
    with labels_path.open("r", encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle)
        missing = [column for column in REQUIRED_COLUMNS if column not in (reader.fieldnames or [])]
        if missing:
            raise VisionDatasetError(f"CSV 缺少列: {', '.join(missing)}")
        for line_no, row in enumerate(reader, start=2):
            row["_line"] = str(line_no)
            image = (row.get("image") or "").strip()
            if not image:
                raise VisionDatasetError(f"第 {line_no} 行 image 为空")
            groups.setdefault(image, []).append(row)
    if not groups:
        raise VisionDatasetError(f"{labels_path} 没有数据行")

    exclude_set = {flag.strip() for flag in exclude_flags if flag and flag.strip()}
    excluded_images: list[str] = []
    if exclude_set:
        if review_queue_path is None:
            raise VisionDatasetError("--exclude-flags 需要同时提供 --review-queue")
        review_flags = load_review_flags(review_queue_path)
        excluded_images = sorted(
            image for image in groups if review_flags.get(image, set()) & exclude_set
        )
        for image in excluded_images:
            del groups[image]
        if not groups:
            raise VisionDatasetError("按复核标记排除后没有剩余样本，请检查 --exclude-flags")

    samples: list[dict[str, Any]] = []
    for image, rows in groups.items():
        image_path = Path(image)
        if not image_path.is_absolute():
            image_path = images_dir / image_path
        image_path = image_path.resolve()
        if not image_path.is_file():
            raise VisionDatasetError(f"找不到图片: {image_path}")
        dishes = [build_dish(row) for row in rows]
        first = rows[0]
        answer: dict[str, Any] = {"dishes": dishes}
        note = (first.get("note") or "").strip()
        if note:
            answer["note"] = note
        quality = (first.get("image_quality") or "").strip()
        if quality:
            answer["image_quality"] = quality
        stored_image = (
            f"{image_prefix.rstrip('/')}/{Path(image).as_posix()}"
            if image_prefix
            else str(image_path)
        )
        sample = {
            "id": f"vision:{image}",
            "task": "vision",
            "food": dishes[0]["name"],
            "messages": [
                {"role": "system", "content": prompts["systemPrompt"]},
                {
                    "role": "user",
                    "content": [
                        {"type": "text", "text": photo_instruction},
                        {"type": "image", "image": stored_image},
                    ],
                },
                {"role": "assistant", "content": bd.compact_json(answer)},
            ],
        }
        validate_vision_sample(sample)
        samples.append(sample)

    rng = random.Random(seed)
    samples.sort(key=lambda sample: sample["id"])
    rng.shuffle(samples)
    val_count = max(1, int(round(len(samples) * val_ratio))) if len(samples) > 1 else 0
    val = sorted(samples[:val_count], key=lambda sample: sample["id"])
    train = sorted(samples[val_count:], key=lambda sample: sample["id"])
    if not train:
        raise VisionDatasetError("训练集为空，请提供更多图片")

    out_dir.mkdir(parents=True, exist_ok=True)
    files = {"train": out_dir / "train.jsonl", "val": out_dir / "val.jsonl"}
    bd.write_jsonl(files["train"], train)
    bd.write_jsonl(files["val"], val)

    manifest: dict[str, Any] = {
        "dataset_version": 1,
        "kind": "vision",
        "seed": seed,
        "val_ratio": val_ratio,
        "images": len(samples),
        "dishes": sum(len(json.loads(s["messages"][2]["content"])["dishes"]) for s in samples),
        "splits": {
            "train": {"count": len(train), "images": len({s["id"] for s in train})},
            "val": {"count": len(val), "images": len({s["id"] for s in val})},
        },
        "by_category": dict(
            sorted(
                Counter(
                    dish["category"]
                    for sample in samples
                    for dish in json.loads(sample["messages"][2]["content"])["dishes"]
                ).items()
            )
        ),
        "excluded": {
            "flags": sorted(exclude_set),
            "images": len(excluded_images),
        },
        "prompt_sha256": {
            "systemPrompt": hashlib.sha256(prompts["systemPrompt"].encode("utf-8")).hexdigest()
        },
        "files": {
            name: {"path": path.name, "sha256": bd.sha256_file(path), "bytes": path.stat().st_size}
            for name, path in files.items()
        },
    }
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return manifest


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    repo_root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--labels", type=Path, required=True, help="CSV with one row per dish")
    parser.add_argument("--images-dir", type=Path, required=True, help="base dir for relative image paths")
    parser.add_argument(
        "--ai-service",
        type=Path,
        default=repo_root / "lib" / "core" / "services" / "ai_service.dart",
    )
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--val-ratio", type=float, default=0.1)
    parser.add_argument("--seed", type=int, default=20261225)
    parser.add_argument(
        "--image-prefix",
        default=None,
        help="写入 JSONL 的图片路径前缀（例如 /content/vision_images）；本地仍用 --images-dir 校验存在性",
    )
    parser.add_argument(
        "--review-queue",
        type=Path,
        default=None,
        help="auto_label.py 生成的 review_queue.csv",
    )
    parser.add_argument(
        "--exclude-flags",
        default="",
        help=(
            "配合 --review-queue：整张图丢弃带这些 flag（分号或逗号分隔）的样本，"
            "例如 name_no_majority,food_detection_disagrees,non_food,all_dishes_dropped"
        ),
    )
    return parser.parse_args(argv)


def parse_flag_list(raw: str) -> list[str]:
    return [part.strip() for part in raw.replace(";", ",").split(",") if part.strip()]


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        manifest = build_vision_dataset(
            labels_path=args.labels,
            images_dir=args.images_dir,
            ai_service_path=args.ai_service,
            out_dir=args.out_dir,
            val_ratio=args.val_ratio,
            seed=args.seed,
            review_queue_path=args.review_queue,
            exclude_flags=parse_flag_list(args.exclude_flags),
            image_prefix=args.image_prefix,
        )
    except (bd.DatasetError, OSError, json.JSONDecodeError) as exc:
        print(f"构建失败: {exc}", file=sys.stderr)
        return 1
    print(f"输出目录: {args.out_dir}")
    print(f"  图片: {manifest['images']} 张，菜品: {manifest['dishes']} 个")
    print(f"  train: {manifest['splits']['train']['count']} 张，val: {manifest['splits']['val']['count']} 张")
    excluded = manifest.get("excluded") or {}
    if excluded.get("flags"):
        print(f"  已排除: {excluded['images']} 张（flags: {', '.join(excluded['flags'])}）")
    print(f"  分类分布: {manifest['by_category']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
