#!/usr/bin/env python3
"""Pure scoring helpers for evaluating Qwen3.5 food LoRA outputs.

The JSON extraction mirrors ``AiService.decodeJsonObject`` in
``lib/core/services/ai_service.dart`` so a prediction that the app would reject
is counted as a failure here too. Only the Python standard library is used, so
the module imports cleanly in a Colab notebook.
"""

from __future__ import annotations

import json
import math
import re
import statistics
from collections import Counter, defaultdict
from typing import Any

ALLOWED_CATEGORIES = (
    "主食",
    "肉蛋",
    "水产",
    "蔬菜",
    "水果",
    "豆奶",
    "菜品",
    "套餐",
    "汤粥",
    "零食",
    "饮品",
    "调味",
)
ALLOWED_MEALS = ("breakfast", "lunch", "dinner", "snack")
TASKS = ("profile", "estimate", "describe", "followup")


# ---------------------------------------------------------------------------
# Parsing (mirrors the Dart side)
# ---------------------------------------------------------------------------


def decode_json_object(content: str) -> dict[str, Any] | None:
    """Extract a JSON object like ``AiService.decodeJsonObject``.

    Strips a surrounding markdown fence, then parses from the first ``{`` to
    the last ``}``. Returns ``None`` when no object can be recovered.
    """

    text = (content or "").strip()
    if text.startswith("```"):
        text = re.sub(r"^```[a-zA-Z]*\s*", "", text, count=1)
        text = re.sub(r"\s*```$", "", text, count=1)
    start = text.find("{")
    end = text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        value = json.loads(text[start : end + 1])
    except (json.JSONDecodeError, ValueError):
        return None
    return value if isinstance(value, dict) else None


def is_strict_json(content: str) -> bool:
    """True only for a bare JSON object with no prose or markdown fence."""

    text = (content or "").strip()
    if not (text.startswith("{") and text.endswith("}")):
        return False
    try:
        value = json.loads(text)
    except (json.JSONDecodeError, ValueError):
        return False
    return isinstance(value, dict)


def _num(value: Any) -> float | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, (int, float)):
        return float(value) if math.isfinite(float(value)) else None
    if isinstance(value, str):
        try:
            parsed = float(value.strip())
        except ValueError:
            return None
        return parsed if math.isfinite(parsed) else None
    return None


def _non_negative(value: Any) -> bool:
    parsed = _num(value)
    return parsed is not None and parsed >= 0


# ---------------------------------------------------------------------------
# Schema checks
# ---------------------------------------------------------------------------


def schema_ok(pred: dict[str, Any], task: str) -> bool:
    """Loose contract check matching what the app parsers require."""

    if task in ("profile", "estimate"):
        if not isinstance(pred.get("name"), str) or not pred["name"].strip():
            return False
        if pred.get("category") not in ALLOWED_CATEGORIES:
            return False
        grams = _num(pred.get("grams"))
        if grams is None or not (1 <= grams <= 3000):
            return False
        calories = _num(pred.get("calories"))
        if calories is None or calories <= 0:
            return False
        for key in ("protein_g", "fat_g", "carbs_g", "sodium_mg"):
            if not _non_negative(pred.get(key)):
                return False
        confidence = _num(pred.get("confidence"))
        if confidence is None or not (0 <= confidence <= 1):
            return False
        if not isinstance(pred.get("assumptions"), list):
            return False
        if task == "profile":
            units = pred.get("units")
            if not isinstance(units, list):
                return False
            if units:
                first = units[0]
                if not isinstance(first, dict) or not first.get("label"):
                    return False
                first_grams = _num(first.get("grams"))
                if first_grams is None or abs(first_grams - grams) > 0.01:
                    return False
            elif not isinstance(pred.get("portion_label"), str) or not pred["portion_label"].strip():
                return False
        return True

    if task in ("describe", "followup"):
        items = pred.get("items")
        if not isinstance(items, list):
            return False
        if not isinstance(pred.get("reply"), str) or not pred["reply"].strip():
            return False
        meal = pred.get("meal_type")
        if meal is not None and meal not in ALLOWED_MEALS:
            return False
        for item in items:
            if not isinstance(item, dict):
                return False
            if not isinstance(item.get("name"), str) or not item["name"].strip():
                return False
            if item.get("category") not in ALLOWED_CATEGORIES:
                return False
            grams = _num(item.get("grams"))
            if grams is None or not (1 <= grams <= 3000):
                return False
            quantity = _num(item.get("quantity"))
            if quantity is None or quantity <= 0:
                return False
            if not isinstance(item.get("unit"), str) or not item["unit"].strip():
                return False
            if not _non_negative(item.get("calories")):
                return False
            for key in ("protein_g", "fat_g", "carbs_g", "sodium_mg"):
                if not _non_negative(item.get(key)):
                    return False
        return True

    return False


# ---------------------------------------------------------------------------
# Per-sample scoring
# ---------------------------------------------------------------------------


def _relative_error(pred: Any, gold: Any) -> float | None:
    pred_num, gold_num = _num(pred), _num(gold)
    if pred_num is None or gold_num is None or gold_num == 0:
        return None
    return abs(pred_num - gold_num) / abs(gold_num)


def _abs_error(pred: Any, gold: Any) -> float | None:
    pred_num, gold_num = _num(pred), _num(gold)
    if pred_num is None or gold_num is None:
        return None
    return abs(pred_num - gold_num)


def _score_nutrition(pred: dict[str, Any], gold: dict[str, Any], result: dict[str, Any]) -> None:
    result["grams_abs_err"] = _abs_error(pred.get("grams"), gold.get("grams"))
    ape = _relative_error(pred.get("calories"), gold.get("calories"))
    result["calories_ape"] = ape
    result["calories_within_10"] = None if ape is None else ape <= 0.10
    result["calories_within_20"] = None if ape is None else ape <= 0.20
    result["protein_abs_err"] = _abs_error(pred.get("protein_g"), gold.get("protein_g"))
    result["fat_abs_err"] = _abs_error(pred.get("fat_g"), gold.get("fat_g"))
    result["carbs_abs_err"] = _abs_error(pred.get("carbs_g"), gold.get("carbs_g"))
    result["sodium_abs_err"] = _abs_error(pred.get("sodium_mg"), gold.get("sodium_mg"))


def _score_units(pred: dict[str, Any], gold: dict[str, Any]) -> bool | None:
    gold_units = gold.get("units") or []
    pred_units = pred.get("units")
    if not isinstance(pred_units, list):
        return None
    if not gold_units:
        return len(pred_units) == 0
    if not pred_units or not isinstance(pred_units[0], dict):
        return False
    gold_first = gold_units[0]
    pred_first = pred_units[0]
    label_ok = str(pred_first.get("label", "")).strip() == str(gold_first.get("label", "")).strip()
    grams_err = _abs_error(pred_first.get("grams"), gold_first.get("grams"))
    grams_ok = grams_err is not None and grams_err <= 0.01
    return label_ok and grams_ok


def _score_items(
    pred: dict[str, Any], gold: dict[str, Any], result: dict[str, Any]
) -> None:
    pred_items = [item for item in (pred.get("items") or []) if isinstance(item, dict)]
    gold_items = [item for item in (gold.get("items") or []) if isinstance(item, dict)]
    result["item_count_ok"] = len(pred_items) == len(gold_items)
    result["item_names_ok"] = Counter(
        str(item.get("name", "")).strip() for item in pred_items
    ) == Counter(str(item.get("name", "")).strip() for item in gold_items)

    pool: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for item in pred_items:
        pool[str(item.get("name", "")).strip()].append(item)

    matched = 0
    missing = 0
    grams_errors: list[float] = []
    calorie_apes: list[float] = []
    within_20: list[bool] = []
    unit_ok: list[bool] = []
    quantity_errors: list[float] = []
    for gold_item in gold_items:
        name = str(gold_item.get("name", "")).strip()
        candidates = pool.get(name) or []
        if not candidates:
            missing += 1
            continue
        pred_item = candidates.pop(0)
        matched += 1
        gram_err = _abs_error(pred_item.get("grams"), gold_item.get("grams"))
        if gram_err is not None:
            grams_errors.append(gram_err)
        ape = _relative_error(pred_item.get("calories"), gold_item.get("calories"))
        if ape is not None:
            calorie_apes.append(ape)
            within_20.append(ape <= 0.20)
        unit_ok.append(
            str(pred_item.get("unit", "")).strip() == str(gold_item.get("unit", "")).strip()
        )
        qty_err = _abs_error(pred_item.get("quantity"), gold_item.get("quantity"))
        if qty_err is not None:
            quantity_errors.append(qty_err)

    result["items_matched"] = matched
    result["items_missing"] = missing
    result["items_extra"] = len(pred_items) - matched
    result["item_grams_mae"] = _mean(grams_errors)
    result["item_calories_ape"] = _mean(calorie_apes)
    result["item_calories_within_20"] = _mean([1.0 if ok else 0.0 for ok in within_20])
    result["item_unit_ok"] = _mean([1.0 if ok else 0.0 for ok in unit_ok])
    result["item_quantity_abs_err"] = _mean(quantity_errors)
    result["meal_type_ok"] = pred.get("meal_type") == gold.get("meal_type")
    result["reply_ok"] = bool(str(pred.get("reply", "")).strip())


def _mean(values: list[float]) -> float | None:
    return sum(values) / len(values) if values else None


def score_sample(sample: dict[str, Any], output: str) -> dict[str, Any]:
    """Score one generated answer against a gold chat sample."""

    task = sample["task"]
    gold = json.loads(sample["messages"][2]["content"])
    result: dict[str, Any] = {
        "id": sample.get("id"),
        "task": task,
        "strict_json": is_strict_json(output),
        "json_ok": False,
        "schema_ok": False,
    }
    pred = decode_json_object(output)
    if pred is None:
        return result
    result["json_ok"] = True
    result["schema_ok"] = schema_ok(pred, task)

    if task in ("profile", "estimate"):
        result["name_ok"] = str(pred.get("name", "")).strip() == gold["name"]
        result["category_ok"] = pred.get("category") == gold["category"]
        _score_nutrition(pred, gold, result)
        if task == "profile":
            result["units_ok"] = _score_units(pred, gold)
            result["portion_label_ok"] = (
                str(pred.get("portion_label", "")).strip() == gold["portion_label"]
            )
        return result

    if task in ("describe", "followup"):
        _score_items(pred, gold, result)
        return result

    return result


# ---------------------------------------------------------------------------
# Aggregation + report
# ---------------------------------------------------------------------------


def _rate(values: list[Any]) -> float | None:
    bools = [v for v in values if v is not None]
    if not bools:
        return None
    return sum(1 for v in bools if v) / len(bools)


def _avg(values: list[Any]) -> float | None:
    nums = [float(v) for v in values if v is not None]
    return sum(nums) / len(nums) if nums else None


def _median(values: list[Any]) -> float | None:
    nums = [float(v) for v in values if v is not None]
    return statistics.median(nums) if nums else None


def _summarise_group(rows: list[dict[str, Any]]) -> dict[str, Any]:
    def col(key: str) -> list[Any]:
        return [row.get(key) for row in rows]

    summary: dict[str, Any] = {
        "n": len(rows),
        "strict_json_rate": _rate(col("strict_json")),
        "json_ok_rate": _rate(col("json_ok")),
        "schema_ok_rate": _rate(col("schema_ok")),
    }
    tasks = {row["task"] for row in rows}
    if tasks & {"profile", "estimate"}:
        summary.update(
            {
                "name_ok_rate": _rate(col("name_ok")),
                "category_ok_rate": _rate(col("category_ok")),
                "grams_mae": _avg(col("grams_abs_err")),
                "calories_mape": _avg(col("calories_ape")),
                "calories_median_ape": _median(col("calories_ape")),
                "calories_within_10_rate": _rate(col("calories_within_10")),
                "calories_within_20_rate": _rate(col("calories_within_20")),
                "protein_mae": _avg(col("protein_abs_err")),
                "fat_mae": _avg(col("fat_abs_err")),
                "carbs_mae": _avg(col("carbs_abs_err")),
                "sodium_mae": _avg(col("sodium_abs_err")),
            }
        )
    if "profile" in tasks:
        summary["units_ok_rate"] = _rate(col("units_ok"))
        summary["portion_label_ok_rate"] = _rate(col("portion_label_ok"))
    if tasks & {"describe", "followup"}:
        summary.update(
            {
                "item_count_ok_rate": _rate(col("item_count_ok")),
                "item_names_ok_rate": _rate(col("item_names_ok")),
                "item_grams_mae": _avg(col("item_grams_mae")),
                "item_calories_mape": _avg(col("item_calories_ape")),
                "item_calories_median_ape": _median(col("item_calories_ape")),
                "item_calories_within_20_rate": _avg(col("item_calories_within_20")),
                "item_unit_ok_rate": _avg(col("item_unit_ok")),
                "item_quantity_mae": _avg(col("item_quantity_abs_err")),
                "meal_type_ok_rate": _rate(col("meal_type_ok")),
                "reply_ok_rate": _rate(col("reply_ok")),
            }
        )
    return summary


def aggregate(scores: list[dict[str, Any]]) -> dict[str, Any]:
    """Aggregate per-sample scores into overall + per-task summaries."""

    by_task: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for row in scores:
        by_task[str(row.get("task"))].append(row)
    return {
        "overall": _summarise_group(scores),
        "by_task": {
            task: _summarise_group(rows) for task, rows in sorted(by_task.items())
        },
    }


def _pct(value: float | None, digits: int = 1) -> str:
    if value is None:
        return "—"
    return f"{value * 100:.{digits}f}%"


def _num_fmt(value: float | None, digits: int = 1) -> str:
    if value is None:
        return "—"
    return f"{value:.{digits}f}"


def to_markdown(summary: dict[str, Any]) -> str:
    """Render the key metrics as a compact markdown table."""

    header = (
        "| task | n | strict JSON | JSON | schema | kcal MAPE | kcal ≤20% | grams MAE "
        "| name | unit | items exact | meal_type |"
    )
    sep = "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
    lines = [header, sep]
    rows = [("all", summary["overall"]), *summary["by_task"].items()]
    for label, group in rows:
        lines.append(
            "| {label} | {n} | {strict} | {json} | {schema} | {mape} | {w20} | {gmae} "
            "| {name} | {unit} | {items} | {meal} |".format(
                label=label,
                n=group.get("n", 0),
                strict=_pct(group.get("strict_json_rate")),
                json=_pct(group.get("json_ok_rate")),
                schema=_pct(group.get("schema_ok_rate")),
                mape=_pct(group.get("calories_mape")),
                w20=_pct(group.get("calories_within_20_rate")),
                gmae=_num_fmt(group.get("grams_mae")),
                name=_pct(group.get("name_ok_rate")),
                unit=_pct(group.get("units_ok_rate") or group.get("item_unit_ok_rate")),
                items=_pct(group.get("item_names_ok_rate")),
                meal=_pct(group.get("meal_type_ok_rate")),
            )
        )
    return "\n".join(lines)


def score_outputs(
    samples: list[dict[str, Any]], outputs: list[str]
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """Score a list of outputs aligned with ``samples`` and return both."""

    if len(samples) != len(outputs):
        raise ValueError(f"samples/outputs 数量不一致: {len(samples)} != {len(outputs)}")
    scores = [score_sample(sample, output) for sample, output in zip(samples, outputs)]
    return scores, aggregate(scores)
