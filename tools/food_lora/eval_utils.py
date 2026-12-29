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
TASKS = ("profile", "estimate", "describe", "followup", "vision")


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

    if task == "vision":
        dishes = pred.get("dishes")
        if not isinstance(dishes, list):
            return False
        if not dishes:
            # Decoupled local prompt explicitly allows {"dishes":[],"note":"未识别到食物"}.
            return is_decoupled_prediction(pred) and bool(str(pred.get("note") or "").strip())
        if is_decoupled_prediction(pred):
            return all(_decoupled_dish_schema_ok(dish) for dish in dishes)
        return all(_dish_schema_ok(dish) for dish in dishes)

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


def is_decoupled_dish(dish: Any) -> bool:
    """Whether a gold/pred dish uses route-1 decoupled (no-nutrition) fields."""

    if not isinstance(dish, dict):
        return False
    if "calories" in dish:
        return False
    return "unit" in dish or "alternatives" in dish or "quantity" in dish


def is_decoupled_sample(sample_or_gold: Any) -> bool:
    """Detect decoupled schema from a chat sample or its parsed gold JSON."""

    if not isinstance(sample_or_gold, dict):
        return False
    gold = sample_or_gold
    if isinstance(sample_or_gold.get("messages"), list):
        try:
            gold = json.loads(sample_or_gold["messages"][2]["content"])
        except Exception:
            return False
    dishes = gold.get("dishes")
    if isinstance(dishes, list) and dishes:
        return is_decoupled_dish(dishes[0])
    return "dishes" in gold and "image_quality" not in gold


def is_decoupled_prediction(pred: dict[str, Any]) -> bool:
    dishes = pred.get("dishes")
    if isinstance(dishes, list) and dishes:
        return any(is_decoupled_dish(d) for d in dishes if isinstance(d, dict))
    if isinstance(dishes, list) and not dishes and "image_quality" not in pred:
        return bool(str(pred.get("note") or "").strip())
    return False


def _decoupled_dish_schema_ok(dish: Any) -> bool:
    if not isinstance(dish, dict):
        return False
    if not isinstance(dish.get("name"), str) or not dish["name"].strip():
        return False
    if not isinstance(dish.get("unit"), str) or not dish["unit"].strip():
        return False
    qty = _num(dish.get("quantity"))
    if qty is None or qty <= 0:
        return False
    grams = _num(dish.get("grams"))
    if grams is None or not (1 <= grams <= 3000):
        return False
    conf = _num(dish.get("confidence"))
    if conf is None or not (0 <= conf <= 1):
        return False
    alts = dish.get("alternatives")
    if alts is not None and (
        not isinstance(alts, list) or not all(isinstance(a, str) for a in alts)
    ):
        return False
    bbox = dish.get("bbox")
    if bbox is not None:
        if not isinstance(bbox, list) or len(bbox) != 4:
            return False
        values = [_num(v) for v in bbox]
        if any(v is None for v in values):
            return False
        x, y, w, h = values  # type: ignore[misc]
        if not (0 <= x <= 1 and 0 <= y <= 1 and 0 < w <= 1 and 0 < h <= 1):
            return False
    return True


def _dish_schema_ok(dish: Any) -> bool:
    """Contract check for one ``dishes[]`` entry from the photo prompt."""

    if not isinstance(dish, dict):
        return False
    if not isinstance(dish.get("name"), str) or not dish["name"].strip():
        return False
    if dish.get("category") not in ALLOWED_CATEGORIES:
        return False
    grams = _num(dish.get("grams"))
    if grams is None or not (1 <= grams <= 3000):
        return False
    calories = _num(dish.get("calories"))
    if calories is None or calories <= 0:
        return False
    for key in ("protein_g", "fat_g", "carbs_g", "sodium_mg"):
        if not _non_negative(dish.get(key)):
            return False
    confidence = _num(dish.get("confidence"))
    if confidence is None or not (0 <= confidence <= 1):
        return False
    if not isinstance(dish.get("assumptions"), list):
        return False
    for key in ("grams_range", "calories_range"):
        value = dish.get(key)
        if value is None:
            continue
        if not isinstance(value, list) or len(value) != 2:
            return False
        low, high = _num(value[0]), _num(value[1])
        if low is None or high is None or low < 0 or low > high:
            return False
    bbox = dish.get("bbox")
    if bbox is not None:
        if not isinstance(bbox, list) or len(bbox) != 4:
            return False
        values = [_num(v) for v in bbox]
        if any(v is None for v in values):
            return False
        x, y, w, h = values  # type: ignore[misc]
        if not (0 <= x <= 1 and 0 <= y <= 1 and 0 < w <= 1 and 0 < h <= 1):
            return False
    return True


def _score_dishes(
    pred: dict[str, Any], gold: dict[str, Any], result: dict[str, Any]
) -> None:
    """Match predicted dishes to gold dishes by exact name (silver label)."""

    pred_dishes = [dish for dish in (pred.get("dishes") or []) if isinstance(dish, dict)]
    gold_dishes = [dish for dish in (gold.get("dishes") or []) if isinstance(dish, dict)]
    result["dish_count_ok"] = len(pred_dishes) == len(gold_dishes)
    result["dish_names_ok"] = Counter(
        str(dish.get("name", "")).strip() for dish in pred_dishes
    ) == Counter(str(dish.get("name", "")).strip() for dish in gold_dishes)

    pool: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for dish in pred_dishes:
        pool[str(dish.get("name", "")).strip()].append(dish)

    matched = 0
    missing = 0
    grams_errors: list[float] = []
    calorie_apes: list[float] = []
    within_20: list[bool] = []
    category_ok: list[bool] = []
    nutrient_errors: dict[str, list[float]] = {
        "protein": [],
        "fat": [],
        "carbs": [],
        "sodium": [],
    }
    for gold_dish in gold_dishes:
        name = str(gold_dish.get("name", "")).strip()
        candidates = pool.get(name) or []
        if not candidates:
            missing += 1
            continue
        pred_dish = candidates.pop(0)
        matched += 1
        gram_err = _abs_error(pred_dish.get("grams"), gold_dish.get("grams"))
        if gram_err is not None:
            grams_errors.append(gram_err)
        ape = _relative_error(pred_dish.get("calories"), gold_dish.get("calories"))
        if ape is not None:
            calorie_apes.append(ape)
            within_20.append(ape <= 0.20)
        category_ok.append(pred_dish.get("category") == gold_dish.get("category"))
        for key, label in (
            ("protein_g", "protein"),
            ("fat_g", "fat"),
            ("carbs_g", "carbs"),
            ("sodium_mg", "sodium"),
        ):
            err = _abs_error(pred_dish.get(key), gold_dish.get(key))
            if err is not None:
                nutrient_errors[label].append(err)

    result["dishes_matched"] = matched
    result["dishes_missing"] = missing
    result["dishes_extra"] = len(pred_dishes) - matched
    result["dish_name_match_rate"] = matched / len(gold_dishes) if gold_dishes else None
    result["dish_category_ok"] = _mean([1.0 if ok else 0.0 for ok in category_ok])
    result["dish_grams_mae"] = _mean(grams_errors)
    result["dish_calories_ape"] = _mean(calorie_apes)
    result["dish_calories_within_20"] = (
        _mean([1.0 if ok else 0.0 for ok in within_20]) if within_20 else None
    )
    for label, errors in nutrient_errors.items():
        result[f"dish_{label}_abs_err"] = _mean(errors)


def _mean(values: list[float]) -> float | None:
    return sum(values) / len(values) if values else None


def _library_hit(name: str, matcher: Any | None, gold_names: set[str]) -> bool:
    name = (name or "").strip()
    if not name:
        return False
    if matcher is not None:
        return matcher.find_local_match(name) is not None
    return name in gold_names


def _score_vision_library_and_portion(
    sample: dict[str, Any],
    gold: dict[str, Any],
    pred: dict[str, Any],
    result: dict[str, Any],
    matcher: Any | None,
) -> None:
    gold_dishes = [d for d in (gold.get("dishes") or []) if isinstance(d, dict)]
    pred_dishes = [d for d in (pred.get("dishes") or []) if isinstance(d, dict)]
    gold_names = {str(d.get("name") or "").strip() for d in gold_dishes}

    if not gold_dishes:
        result["top1_library_hit"] = None
        result["top3_with_alts_hit"] = None
        result["unit_match"] = None
        result["grams_ape"] = None
        return

    top1_hits: list[float] = []
    top3_hits: list[float] = []
    unit_flags: list[bool] = []
    gram_apes: list[float] = []

    for idx, g in enumerate(gold_dishes):
        p = pred_dishes[idx] if idx < len(pred_dishes) else None
        if p is None:
            top1_hits.append(0.0)
            top3_hits.append(0.0)
            unit_flags.append(False)
            continue
        pname = str(p.get("name") or "").strip()
        alts = [str(a).strip() for a in (p.get("alternatives") or []) if isinstance(a, str) and a.strip()]
        candidates = [pname] + [a for a in alts[:2] if a != pname]
        top1 = _library_hit(pname, matcher, gold_names)
        top3 = any(_library_hit(c, matcher, gold_names) for c in candidates)
        top1_hits.append(1.0 if top1 else 0.0)
        top3_hits.append(1.0 if top3 else 0.0)

        g_unit = str(g.get("unit") or "").strip()
        if g_unit:
            unit_flags.append(str(p.get("unit") or "").strip() == g_unit)
        ape = _relative_error(p.get("grams"), g.get("grams"))
        if ape is not None:
            gram_apes.append(ape)

    result["top1_library_hit"] = _mean(top1_hits)
    result["top3_with_alts_hit"] = _mean(top3_hits)
    result["unit_match"] = _mean([1.0 if ok else 0.0 for ok in unit_flags]) if unit_flags else None
    result["grams_ape"] = _mean(gram_apes)


def score_sample(sample: dict[str, Any], output: str, matcher: Any | None = None) -> dict[str, Any]:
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
    if task == "vision" and is_decoupled_sample(sample) and is_decoupled_prediction(pred):
        # Decoupled schema judged against route-1 contract even if model emitted extras.
        result["schema_ok"] = (
            isinstance(pred.get("dishes"), list)
            and all(_decoupled_dish_schema_ok(d) for d in pred["dishes"])
            and (bool(pred["dishes"]) or bool(str(pred.get("note") or "").strip()))
        )
    result["schema_valid"] = result["schema_ok"]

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

    if task == "vision":
        _score_dishes(pred, gold, result)
        _score_vision_library_and_portion(sample, gold, pred, result, matcher)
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
        "schema_valid_rate": _rate(col("schema_ok")),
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
    if "vision" in tasks:
        summary.update(
            {
                "dish_count_ok_rate": _rate(col("dish_count_ok")),
                "dish_names_ok_rate": _rate(col("dish_names_ok")),
                "dish_name_match_rate": _avg(col("dish_name_match_rate")),
                "dish_category_ok_rate": _avg(col("dish_category_ok")),
                "dish_grams_mae": _avg(col("dish_grams_mae")),
                "dish_calories_mape": _avg(col("dish_calories_ape")),
                "dish_calories_median_ape": _median(col("dish_calories_ape")),
                "dish_calories_within_20_rate": _avg(col("dish_calories_within_20")),
                "dish_protein_mae": _avg(col("dish_protein_abs_err")),
                "dish_fat_mae": _avg(col("dish_fat_abs_err")),
                "dish_carbs_mae": _avg(col("dish_carbs_abs_err")),
                "dish_sodium_mae": _avg(col("dish_sodium_abs_err")),
                "top1_library_match_rate": _avg(col("top1_library_hit")),
                "top3_with_alternatives_match_rate": _avg(col("top3_with_alts_hit")),
                "unit_match_rate": _avg(col("unit_match")),
                "grams_mape": _avg(col("grams_ape")),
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

    by_task = summary.get("by_task") or {}
    if by_task and set(by_task) == {"vision"}:
        return _vision_markdown(summary)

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


def _vision_markdown(summary: dict[str, Any]) -> str:
    header = (
        "| task | n | strict JSON | JSON | schema | dish name | exact dishes | count ok "
        "| category | kcal MAPE | kcal ≤20% | grams MAE | lib top1 | lib top3(+alt) | unit | grams MAPE |"
    )
    sep = "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
    lines = [header, sep]
    rows = [("all", summary["overall"]), *summary["by_task"].items()]
    for label, group in rows:
        lines.append(
            "| {label} | {n} | {strict} | {json} | {schema} | {name} | {exact} | {count} "
            "| {category} | {mape} | {w20} | {gmae} | {ltop1} | {ltop3} | {umatch} | {gm} |".format(
                label=label,
                n=group.get("n", 0),
                strict=_pct(group.get("strict_json_rate")),
                json=_pct(group.get("json_ok_rate")),
                schema=_pct(group.get("schema_ok_rate")),
                name=_pct(group.get("dish_name_match_rate")),
                exact=_pct(group.get("dish_names_ok_rate")),
                count=_pct(group.get("dish_count_ok_rate")),
                category=_pct(group.get("dish_category_ok_rate")),
                mape=_pct(group.get("dish_calories_mape")),
                w20=_pct(group.get("dish_calories_within_20_rate")),
                gmae=_num_fmt(group.get("dish_grams_mae")),
                ltop1=_pct(group.get("top1_library_match_rate")),
                ltop3=_pct(group.get("top3_with_alternatives_match_rate")),
                umatch=_pct(group.get("unit_match_rate")),
                gm=_pct(group.get("grams_mape")),
            )
        )
    return "\n".join(lines)


def score_outputs(
    samples: list[dict[str, Any]],
    outputs: list[str],
    matcher: Any | None = None,
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """Score a list of outputs aligned with ``samples`` and return both."""

    if len(samples) != len(outputs):
        raise ValueError(f"samples/outputs 数量不一致: {len(samples)} != {len(outputs)}")
    scores = [score_sample(sample, output, matcher=matcher) for sample, output in zip(samples, outputs)]
    return scores, aggregate(scores)
