#!/usr/bin/env python3
"""Build a Qwen3.5 chat SFT dataset for QingKa from ``assets/seed_foods.json``.

The generated examples reuse the exact system prompts shipped in
``lib/core/services/ai_service.dart``, so the LoRA learns the same JSON
contracts the app already parses (see ``AiService.parseFoodProfile``,
``AiService.parseFoodEstimate`` and ``AiService.parseDescribeResult``).

Tasks
-----
``profile``
    ``菜名：<name>`` -> one typical serving: grams, household units and
    nutrition for that serving.
``estimate``
    ``菜名：<name>\\n份量：<grams>g`` -> nutrition for exactly that portion.
``describe``
    one free-form Chinese meal sentence -> the structured item list.
``followup``
    current draft + a follow-up sentence (change / remove / add / small talk)
    -> the complete updated item list.

Outputs (JSONL, one chat sample per line):
    train.jsonl, val.jsonl, val_unseen_foods.jsonl, manifest.json

Only the Python standard library is used, so the script runs unchanged on
Google Colab. Generation is deterministic for a given ``--seed``.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import random
import re
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable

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

# Words that make the app's meal_type explicit in the user's sentence.
MEAL_WORDS = {
    "早餐": "breakfast",
    "早饭": "breakfast",
    "早上": "breakfast",
    "午餐": "lunch",
    "午饭": "lunch",
    "中午": "lunch",
    "晚餐": "dinner",
    "晚饭": "dinner",
    "晚上": "dinner",
    "加餐": "snack",
    "下午茶": "snack",
    "夜宵": "snack",
}

REQUIRED_PROMPTS = ("systemPrompt", "estimatePrompt", "profilePrompt", "describePrompt")

PROFILE_ASSUMPTION = "按本地食物库每100g数据换算"
ESTIMATE_ASSUMPTION = "按本地食物库每100g数据换算"
FOLLOWUP_NO_FOOD_REPLY = "这句话里没有可记录的食物，清单保持不变。"
NO_FOOD_MESSAGES = ("今天天气怎么样？", "谢谢", "你好", "嗯嗯，知道了", "我刚刚去散步了")


class DatasetError(RuntimeError):
    """Raised when the seed data or a generated sample breaks the contract."""


# ---------------------------------------------------------------------------
# Prompt extraction (single source of truth: ai_service.dart)
# ---------------------------------------------------------------------------


_PROMPT_KEYS = {
    "system": "systemPrompt",
    "estimate": "estimatePrompt",
    "profile": "profilePrompt",
    "describe": "describePrompt",
}


def _prompt_sources(ai_service_path: Path) -> list[Path]:
    """The prompt file(s) to read: legacy ``ai_service.dart`` or ``ai_prompts.dart``."""

    sources = [ai_service_path]
    if ai_service_path.name == "ai_service.dart":
        prompts_file = ai_service_path.with_name("ai_prompts.dart")
        if prompts_file.is_file():
            sources.append(prompts_file)
    return sources


def _category_rule(ai_service_path: Path) -> str:
    """Resolve the ``$categoryRule`` interpolation from ``food_categories.dart``."""

    candidates = [
        ai_service_path.parent / "food_categories.dart",
        ai_service_path.parent.parent / "data" / "food_categories.dart",
    ]
    for path in candidates:
        if not path.is_file():
            continue
        source = path.read_text(encoding="utf-8")
        values = re.search(
            r"static const values = <String>\[(?P<body>.*?)\];",
            source,
            re.DOTALL,
        )
        consts = dict(
            re.findall(r"static const (\w+) = '([^']+)';", source)
        )
        if not values:
            continue
        names = re.findall(r"\b([A-Za-z_]\w*)\b", values.group("body"))
        choices = "/".join(consts[name] for name in names if name in consts)
        if choices:
            return f"category 只能是：{choices}"
    return "category 只能是：主食/肉蛋/水产/蔬菜/水果/豆奶/菜品/套餐/汤粥/零食/饮品/调味"


def load_prompts(ai_service_path: Path) -> dict[str, str]:
    """Extract the four system prompts from the Dart sources.

    Supports the legacy ``static const _xxxPrompt = '''...''';`` declarations
    in ``ai_service.dart`` and the current ``AiPrompts`` class in the sibling
    ``ai_prompts.dart`` (``static final String system = '''...''';``).
    Reading them from source keeps training data in sync with the app; if the
    declaration style changes the script fails loudly instead of silently
    training on stale prompts.
    """

    prompts: dict[str, str] = {}
    legacy_pattern = re.compile(
        r"static const _(?P<key>[A-Za-z0-9_]+Prompt) =\s*'''(?P<body>.*?)''';",
        re.DOTALL,
    )
    modern_pattern = re.compile(
        r"static (?:const|final) String (?P<key>system|estimate|profile|describe) =\s*"
        r"'''(?P<body>.*?)''';",
        re.DOTALL,
    )
    for path in _prompt_sources(ai_service_path):
        source = path.read_text(encoding="utf-8")
        for match in legacy_pattern.finditer(source):
            prompts.setdefault(
                match.group("key"), match.group("body").strip("\n")
            )
        for match in modern_pattern.finditer(source):
            key = _PROMPT_KEYS[match.group("key")]
            prompts.setdefault(key, match.group("body").strip("\n"))
    category_rule = _category_rule(ai_service_path)
    prompts = {
        key: value.replace("$categoryRule", category_rule)
        for key, value in prompts.items()
    }
    missing = [key for key in REQUIRED_PROMPTS if key not in prompts]
    if missing:
        raise DatasetError(
            f"无法从 {ai_service_path} 提取提示词: {', '.join(missing)}。"
            "请确认 ai_service.dart 或 ai_prompts.dart 中仍使用 "
            "static const/final String xxx = '''...'''; 的写法。"
        )
    return {key: prompts[key] for key in REQUIRED_PROMPTS}


def load_photo_instruction(ai_service_path: Path) -> str:
    """Extract ``AiPrompts.photoInstruction`` (single-line Dart string).

    ``ai_service.dart`` passes ``AiPrompts.photoInstruction`` as the user text
    of the photo turn (both cloud and local paths), while the old
    ``PHOTO_USER_TEXT`` constant in ``build_vision_dataset.py`` predates the
    packaging/brand-reading rule. Fails loudly if not found.
    """

    pattern = re.compile(
        r"static const photoInstruction =\s*'(?P<body>(?:[^'\\]|\\.)+)';"
    )
    for path in _prompt_sources(ai_service_path):
        match = pattern.search(path.read_text(encoding="utf-8"))
        if match:
            body = match.group("body")
            return body.replace(r"\'", "'").replace(r"\\", "\\")
    raise DatasetError(
        f"无法从 {ai_service_path} 提取 photoInstruction，请确认 AiPrompts.photoInstruction 仍为单行字符串。"
    )


def _unescape_dart_single_quoted(raw: str) -> str:
    return (
        raw.replace(r"\n", "\n")
        .replace(r"\r", "\r")
        .replace(r"\t", "\t")
        .replace(r"\'", "'")
        .replace(r"\\", "\\")
    )


@dataclass(frozen=True)
class LocalPhotoPrompts:
    """Route-1 decoupled local photo prompts extracted verbatim from Dart."""

    system: str
    base: str
    ocr_prefix: str
    ocr_suffix: str

    def instruction(self, ocr_text: str | None = None) -> str:
        """Mirror ``AiPrompts.localPhotoInstruction({ocrText})``."""

        cleaned = (ocr_text or "").strip()
        if not cleaned:
            return self.base
        return f"{self.base}{self.ocr_prefix}{cleaned}{self.ocr_suffix}"

    def sha256_map(self) -> dict[str, str]:
        return {
            "localPhotoSystem": hashlib.sha256(self.system.encode("utf-8")).hexdigest(),
            "localPhotoInstruction": hashlib.sha256(self.base.encode("utf-8")).hexdigest(),
            "localPhotoInstructionWithOcrTemplate": hashlib.sha256(
                f"{self.ocr_prefix}OCR{self.ocr_suffix}".encode("utf-8")
            ).hexdigest(),
        }


def load_local_photo_prompts(ai_service_path: Path) -> LocalPhotoPrompts:
    """Extract ``AiPrompts.localPhotoSystem`` and ``localPhotoInstruction``.

    Reads ``ai_prompts.dart`` (or ``ai_service.dart`` directly when given a
    standalone prompt file) so training stays aligned with the on-device
    decoupled JSON contract (no 5 nutrition numbers, includes alternatives,
    unit/quantity and optional offline OCR text).
    """

    system: str | None = None
    instruction_parts: tuple[str, str, str] | None = None
    sys_re = re.compile(
        r"static const(?: String)? localPhotoSystem =\s*'''(?P<body>.*?)''';",
        re.DOTALL,
    )
    fn_re = re.compile(
        r"static String localPhotoInstruction\([^)]*\)\s*\{(?P<body>.*?)\n  \}",
        re.DOTALL,
    )
    base_re = re.compile(r"const base =\s*'(?P<base>(?:[^'\\]|\\.)*)';")
    tpl_re = re.compile(
        r"return\s+'\$base(?P<prefix>(?:[^'\\]|\\.)*)\$cleaned(?P<suffix>(?:[^'\\]|\\.)*)';"
    )
    for path in _prompt_sources(ai_service_path):
        if not path.is_file():
            continue
        source = path.read_text(encoding="utf-8")
        m_sys = sys_re.search(source)
        if m_sys and system is None:
            system = m_sys.group("body").strip("\n")
        m_fn = fn_re.search(source)
        if m_fn and instruction_parts is None:
            body = m_fn.group("body")
            m_base = base_re.search(body)
            m_tpl = tpl_re.search(body)
            if m_base and m_tpl:
                instruction_parts = (
                    _unescape_dart_single_quoted(m_base.group("base")),
                    _unescape_dart_single_quoted(m_tpl.group("prefix")),
                    _unescape_dart_single_quoted(m_tpl.group("suffix")),
                )
    if system is None or instruction_parts is None:
        raise DatasetError(
            f"无法从 {ai_service_path} 提取 localPhotoSystem / localPhotoInstruction，"
            "请确认 ai_prompts.dart 中的端侧拍照提示词声明格式未变。"
        )
    return LocalPhotoPrompts(
        system=system,
        base=instruction_parts[0],
        ocr_prefix=instruction_parts[1],
        ocr_suffix=instruction_parts[2],
    )


# ---------------------------------------------------------------------------
# Food data
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Unit:
    label: str
    grams: float

    def as_dict(self) -> dict[str, Any]:
        return {"label": self.label, "grams": number(self.grams, 2)}


@dataclass(frozen=True)
class Food:
    name: str
    category: str
    calories: float  # kcal per 100 g
    protein: float  # g per 100 g
    fat: float  # g per 100 g
    carbs: float  # g per 100 g
    sodium: float  # mg per 100 g
    portion_grams: float
    portion_label: str
    units: tuple[Unit, ...]
    source: str

    @property
    def first_unit(self) -> Unit:
        """The serving unit used for profile answers and default portions."""

        if self.units:
            return self.units[0]
        return Unit("克", 1.0)

    @property
    def serving_grams(self) -> float:
        if self.units:
            return self.units[0].grams
        return self.portion_grams

    @property
    def serving_label(self) -> str:
        if self.units:
            return f"1{self.units[0].label}"
        return self.portion_label or f"{number(self.portion_grams)}g"


def number(value: float, digits: int = 1) -> int | float:
    """Return an int when the rounded value is integral, else a float."""

    rounded = round(float(value), digits)
    if abs(rounded - round(rounded)) < 1e-9:
        return int(round(rounded))
    return rounded


def round_half_up(value: float) -> int:
    return int(math.floor(value + 0.5))


def clamp(value: float, low: float, high: float) -> float:
    return max(low, min(high, value))


def _finite(value: Any, default: float = 0.0) -> float:
    try:
        parsed = float(value)
    except (TypeError, ValueError):
        return default
    return parsed if math.isfinite(parsed) else default


def clean_units(raw_units: Any, portion_grams: float) -> tuple[Unit, ...]:
    if not isinstance(raw_units, list):
        return ()
    units: list[Unit] = []
    seen: set[str] = set()
    for entry in raw_units:
        if not isinstance(entry, dict):
            continue
        label = str(entry.get("label") or "").strip()
        grams = _finite(entry.get("grams"))
        if not label or label in seen or not (0.1 <= grams <= 3000):
            continue
        seen.add(label)
        units.append(Unit(label=label, grams=grams))
        if len(units) >= 6:
            break
    if units and not (1 <= units[0].grams <= 3000):
        return ()
    if not units and portion_grams >= 1:
        # The app falls back to ``portionGrams`` when units are absent; keep
        # the same behaviour here instead of inventing a household unit.
        return ()
    return tuple(units)


def load_foods(seed_path: Path) -> tuple[list[Food], list[str]]:
    """Load and validate ``seed_foods.json``.

    Returns ``(foods, skipped)`` where ``skipped`` lists foods that cannot be
    used for training (zero-calorie items such as water or salt, because the
    app's estimate parsers reject ``calories <= 0``).
    """

    raw = json.loads(seed_path.read_text(encoding="utf-8"))
    if not isinstance(raw, list):
        raise DatasetError(f"{seed_path} 应为 JSON 数组")
    foods: list[Food] = []
    skipped: list[str] = []
    seen_names: set[str] = set()
    for item in raw:
        if not isinstance(item, dict):
            raise DatasetError("seed_foods.json 含非对象条目")
        name = str(item.get("name") or "").strip()
        category = str(item.get("category") or "").strip()
        if not name or name in seen_names:
            raise DatasetError(f"食物名称为空或重复: {name!r}")
        if category not in ALLOWED_CATEGORIES:
            raise DatasetError(f"{name}: 未知分类 {category!r}")
        seen_names.add(name)
        calories = _finite(item.get("calories"))
        if calories <= 0:
            skipped.append(name)
            continue
        portion_grams = clamp(_finite(item.get("portionGrams"), 100.0), 1.0, 3000.0)
        foods.append(
            Food(
                name=name,
                category=category,
                calories=calories,
                protein=max(0.0, _finite(item.get("protein"))),
                fat=max(0.0, _finite(item.get("fat"))),
                carbs=max(0.0, _finite(item.get("carbs"))),
                sodium=max(0.0, _finite(item.get("sodium"))),
                portion_grams=portion_grams,
                portion_label=str(item.get("portionLabel") or "").strip(),
                units=clean_units(item.get("units"), portion_grams),
                source=str(item.get("source") or "unknown"),
            )
        )
    if not foods:
        raise DatasetError(f"{seed_path} 没有可用的食物")
    return foods, skipped


def nutrition_for(food: Food, grams: float) -> dict[str, Any]:
    """Nutrition for ``grams`` of ``food`` (per-portion totals, not per 100 g)."""

    factor = grams / 100.0
    calories = food.calories * factor
    return {
        "calories": max(1, round_half_up(calories)),
        "protein_g": number(food.protein * factor),
        "fat_g": number(food.fat * factor),
        "carbs_g": number(food.carbs * factor),
        "sodium_mg": max(0, round_half_up(food.sodium * factor)),
    }


# ---------------------------------------------------------------------------
# Answer builders (mirror AiService parsers)
# ---------------------------------------------------------------------------


def profile_answer(food: Food) -> dict[str, Any]:
    grams = food.serving_grams
    return {
        "name": food.name,
        "category": food.category,
        "grams": number(grams, 2),
        "portion_label": food.serving_label,
        "units": [unit.as_dict() for unit in food.units],
        **nutrition_for(food, grams),
        "confidence": 0.9,
        "assumptions": [PROFILE_ASSUMPTION],
    }


def estimate_answer(food: Food, grams: int) -> dict[str, Any]:
    return {
        "name": food.name,
        "category": food.category,
        "grams": grams,
        **nutrition_for(food, grams),
        "confidence": 0.9,
        "assumptions": [ESTIMATE_ASSUMPTION],
    }


def describe_item(food: Food, quantity: float, unit: Unit) -> dict[str, Any]:
    grams = int(clamp(round_half_up(quantity * unit.grams), 1, 3000))
    if unit.label == "克":
        assumption = f"按{grams}g估算"
    else:
        assumption = f"按1{unit.label}约{number(unit.grams, 2)}g估算"
    return {
        "name": food.name,
        "quantity": number(quantity, 2),
        "unit": unit.label,
        "grams": grams,
        **nutrition_for(food, grams),
        "category": food.category,
        "confidence": 0.9,
        "assumptions": [assumption],
    }


def compact_json(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


# ---------------------------------------------------------------------------
# Natural-language phrasing
# ---------------------------------------------------------------------------

CN_DIGITS = {1: "一", 2: "两", 3: "三", 4: "四", 5: "五"}


def quantity_text(quantity: float, unit_label: str, rng: random.Random) -> str:
    """Phrase a quantity the way a user would type it in a meal note."""

    if abs(quantity - 0.5) < 1e-9:
        return f"半{unit_label}"
    if unit_label == "克":
        return f"{number(quantity)}克"
    if quantity == int(quantity) and quantity in CN_DIGITS:
        whole = int(quantity)
        # Mix Arabic and Chinese numerals so the model sees both styles.
        if rng.random() < 0.3:
            return f"{CN_DIGITS[whole]}{unit_label}"
        return f"{whole}{unit_label}"
    return f"{number(quantity)}{unit_label}"


def reply_quantity(quantity: float, unit_label: str) -> str:
    """Reply style follows the app prompt example: ``2 碗米饭``."""

    if abs(quantity - 0.5) < 1e-9:
        return f"0.5 {unit_label}"
    return f"{number(quantity)} {unit_label}"


def join_names(names: list[str]) -> str:
    if len(names) == 1:
        return names[0]
    if len(names) == 2:
        return f"{names[0]}和{names[1]}"
    return "、".join(names[:-1]) + "和" + names[-1]


DRINK_UNITS = {"杯", "瓶", "罐", "听", "盒"}


def choose_verb(foods: Iterable[Food], units: Iterable[Unit] = ()) -> str:
    foods = list(foods)
    units = list(units)
    categories = {food.category for food in foods}
    if categories and categories <= {"饮品", "汤粥"}:
        return "喝了"
    if categories and categories <= {"豆奶"} and units and all(u.label in DRINK_UNITS for u in units):
        return "喝了"
    return "吃了"


def meal_from_message(message: str) -> str | None:
    for word, meal in MEAL_WORDS.items():
        if word in message:
            return meal
    return None


# ---------------------------------------------------------------------------
# Sample builders
# ---------------------------------------------------------------------------


def chat_sample(
    *,
    sample_id: str,
    task: str,
    food: str,
    system_prompt: str,
    user: str,
    answer: dict[str, Any],
) -> dict[str, Any]:
    return {
        "id": sample_id,
        "task": task,
        "food": food,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user},
            {"role": "assistant", "content": compact_json(answer)},
        ],
    }


def build_profile(food: Food, prompts: dict[str, str]) -> dict[str, Any]:
    return chat_sample(
        sample_id=f"profile:{food.name}",
        task="profile",
        food=food.name,
        system_prompt=prompts["profilePrompt"],
        user=f"菜名：{food.name}",
        answer=profile_answer(food),
    )


def portion_candidates(food: Food) -> list[int]:
    """Grams a user might ask about: one serving, two servings, 100 g."""

    base = food.serving_grams
    raw = [base, base * 2, 100.0, base * 0.5]
    out: list[int] = []
    for value in raw:
        grams = int(clamp(round_half_up(value), 1, 3000))
        if grams not in out:
            out.append(grams)
    return out


def build_estimate(food: Food, prompts: dict[str, str]) -> list[dict[str, Any]]:
    candidates = portion_candidates(food)
    # Keep two portions per food: the typical serving and one different size.
    chosen = [candidates[0]]
    for grams in candidates[1:]:
        if grams != chosen[0]:
            chosen.append(grams)
            break
    samples = []
    for index, grams in enumerate(chosen):
        samples.append(
            chat_sample(
                sample_id=f"estimate:{food.name}:{index}",
                task="estimate",
                food=food.name,
                system_prompt=prompts["estimatePrompt"],
                user=f"菜名：{food.name}\n份量：{grams}g",
                answer=estimate_answer(food, grams),
            )
        )
    return samples


def pick_quantity(food: Food, rng: random.Random, allow_half: bool = True) -> float:
    unit = food.first_unit
    options: list[float] = [1.0, 2.0]
    if allow_half and unit.grams * 0.5 >= 5:
        options.append(0.5)
    if unit.grams * 3 <= 1000:
        options.append(3.0)
    return rng.choice(options)


def pick_unit(food: Food, rng: random.Random) -> Unit:
    if not food.units:
        return food.first_unit
    return rng.choice(list(food.units))


def build_describe(
    food: Food,
    pool: list[Food],
    prompts: dict[str, str],
    rng: random.Random,
    variant: int,
) -> dict[str, Any]:
    """One ``describe`` sample: a single food (variant 0) or a 2-3 item meal."""

    chosen: list[tuple[Food, float, Unit]] = []
    if variant == 0:
        unit = pick_unit(food, rng)
        chosen.append((food, pick_quantity(food, rng), unit))
    else:
        partners = rng.sample([f for f in pool if f.name != food.name], k=rng.choice([1, 2]))
        for entry in [food, *partners]:
            unit = pick_unit(entry, rng)
            chosen.append((entry, pick_quantity(entry, rng), unit))

    items = [describe_item(entry, quantity, unit) for entry, quantity, unit in chosen]
    names = [quantity_text(q, u.label, rng) + entry.name for entry, q, u in chosen]
    verb = choose_verb((entry for entry, _, _ in chosen), (u for _, _, u in chosen))
    prefix = rng.choice([None, None, "早餐", "午饭", "晚饭", "加餐", "早上", "中午", "晚上"])
    if prefix:
        message = f"{prefix}{verb}{join_names(names)}"
    else:
        lead = rng.choice(["", "刚刚", "今天"])
        message = f"{lead}{verb}{join_names(names)}"

    reply_items = [
        f"{reply_quantity(item['quantity'], item['unit'])}{item['name']}" for item in items
    ]
    answer: dict[str, Any] = {
        "items": items,
        "reply": "已记下 " + "、".join(reply_items) + "。",
    }
    meal_type = meal_from_message(prefix or "")
    if meal_type:
        answer["meal_type"] = meal_type
    # Keep the same key order as the app prompt example: items, meal_type,
    # reply, note.
    ordered = {"items": answer["items"]}
    if "meal_type" in answer:
        ordered["meal_type"] = answer["meal_type"]
    ordered["reply"] = answer["reply"]

    return chat_sample(
        sample_id=f"describe:{food.name}:{variant}",
        task="describe",
        food=food.name,
        system_prompt=prompts["describePrompt"],
        user=f"当前待记录清单：[]\n最新一句话：{message}",
        answer=ordered,
    )


def draft_entry(food: Food, quantity: float, unit: Unit) -> dict[str, Any]:
    grams = int(clamp(round_half_up(quantity * unit.grams), 1, 3000))
    return {
        "name": food.name,
        "quantity": number(quantity, 2),
        "unit": unit.label,
        "grams": grams,
    }


def draft_json(draft: list[dict[str, Any]]) -> str:
    return compact_json(
        [
            {
                "name": entry["name"],
                "quantity": entry["quantity"],
                "unit": entry["unit"],
                "grams": entry["grams"],
            }
            for entry in draft
        ]
    )


def unit_for(food: Food, label: str) -> Unit:
    """Find the unit a draft refers to; fall back to grams/quantity."""

    for unit in food.units:
        if unit.label == label:
            return unit
    if label == "克":
        return Unit("克", 1.0)
    return food.first_unit


def draft_items(draft: list[dict[str, Any]], lookup: dict[str, Food]) -> list[dict[str, Any]]:
    """Turn a draft (name/quantity/unit/grams) into full item answers."""

    items = []
    for entry in draft:
        food = lookup[entry["name"]]
        unit = unit_for(food, entry["unit"])
        items.append(describe_item(food, entry["quantity"], unit))
    return items


def followup_sample(
    *,
    sample_id: str,
    food_name: str,
    prompts: dict[str, str],
    draft: list[dict[str, Any]],
    message: str,
    answer_items: list[dict[str, Any]],
    reply: str,
    meal_type: str | None = None,
) -> dict[str, Any]:
    answer: dict[str, Any] = {"items": answer_items}
    if meal_type:
        answer["meal_type"] = meal_type
    answer["reply"] = reply
    return chat_sample(
        sample_id=sample_id,
        task="followup",
        food=food_name,
        system_prompt=prompts["describePrompt"],
        user=f"当前待记录清单：{draft_json(draft)}\n最新一句话：{message}",
        answer=answer,
    )


def build_followup(
    food: Food,
    pool: list[Food],
    lookup: dict[str, Food],
    prompts: dict[str, str],
    rng: random.Random,
    kind: str,
) -> dict[str, Any]:
    """A follow-up over a 1-2 item draft: change, remove, add, no-food or both."""

    others = [f for f in pool if f.name != food.name]
    partner = rng.choice(others) if others and rng.random() < 0.6 else None
    draft_foods = [food] + ([partner] if partner else [])
    rng.shuffle(draft_foods)
    draft = [draft_entry(entry, pick_quantity(entry, rng), pick_unit(entry, rng)) for entry in draft_foods]
    by_name = {entry["name"]: entry for entry in draft}

    if kind == "nofood":
        message = rng.choice(NO_FOOD_MESSAGES)
        return followup_sample(
            sample_id=f"followup:{food.name}",
            food_name=food.name,
            prompts=prompts,
            draft=draft,
            message=message,
            answer_items=draft_items(draft, lookup),
            reply=FOLLOWUP_NO_FOOD_REPLY,
        )

    target = by_name[food.name]
    target_unit = unit_for(lookup[target["name"]], target["unit"])

    def changed_quantity(current: float) -> float:
        options = [0.5, 1.0, 2.0, 3.0]
        if target_unit.grams * 0.5 < 5:
            options.remove(0.5)
        options = [q for q in options if abs(q - current) > 1e-9]
        return rng.choice(options)

    if kind == "change":
        new_quantity = changed_quantity(float(target["quantity"]))
        q_text = quantity_text(new_quantity, target_unit.label, rng)
        message = rng.choice(
            [
                f"把{target['name']}改成{q_text}",
                f"{target['name']}改成{q_text}",
                f"{target['name']}来{q_text}就行",
            ]
        )
        updated = [dict(entry) for entry in draft]
        for entry in updated:
            if entry["name"] == target["name"]:
                entry["quantity"] = number(new_quantity, 2)
                entry["grams"] = int(
                    clamp(round_half_up(new_quantity * target_unit.grams), 1, 3000)
                )
        return followup_sample(
            sample_id=f"followup:{food.name}",
            food_name=food.name,
            prompts=prompts,
            draft=draft,
            message=message,
            answer_items=draft_items(updated, lookup),
            reply=f"已把{target['name']}改成{q_text}。",
        )

    if kind == "remove":
        message = rng.choice(
            [
                f"不要{target['name']}了",
                f"把{target['name']}去掉",
                f"{target['name']}不吃了",
            ]
        )
        remaining = [entry for entry in draft if entry["name"] != target["name"]]
        return followup_sample(
            sample_id=f"followup:{food.name}",
            food_name=food.name,
            prompts=prompts,
            draft=draft,
            message=message,
            answer_items=draft_items(remaining, lookup),
            reply=f"已去掉{target['name']}。",
        )

    if kind == "add":
        added_food = rng.choice(others)
        added_unit = pick_unit(added_food, rng)
        added_quantity = pick_quantity(added_food, rng)
        q_text = quantity_text(added_quantity, added_unit.label, rng)
        meal_word = rng.choice([None, None, "午饭", "晚饭", "早餐"])
        lead = f"{meal_word}再" if meal_word else rng.choice(["再", "还要", "再来"])
        message = f"{lead}{q_text}{added_food.name}"
        added = draft_entry(added_food, added_quantity, added_unit)
        updated = [*draft, added]
        return followup_sample(
            sample_id=f"followup:{food.name}",
            food_name=food.name,
            prompts=prompts,
            draft=draft,
            message=message,
            answer_items=draft_items(updated, lookup),
            reply=f"已加上 {reply_quantity(added_quantity, added_unit.label)}{added_food.name}。",
            meal_type=meal_from_message(meal_word or ""),
        )

    if kind == "combo":
        new_quantity = changed_quantity(float(target["quantity"]))
        q_text = quantity_text(new_quantity, target_unit.label, rng)
        added_food = rng.choice([f for f in others if f.name not in by_name])
        added_unit = pick_unit(added_food, rng)
        added_quantity = pick_quantity(added_food, rng)
        add_text = quantity_text(added_quantity, added_unit.label, rng)
        message = f"把{target['name']}改成{q_text}，再加{add_text}{added_food.name}"
        updated = []
        for entry in draft:
            entry = dict(entry)
            if entry["name"] == target["name"]:
                entry["quantity"] = number(new_quantity, 2)
                entry["grams"] = int(
                    clamp(round_half_up(new_quantity * target_unit.grams), 1, 3000)
                )
            updated.append(entry)
        added = draft_entry(added_food, added_quantity, added_unit)
        updated.append(added)
        return followup_sample(
            sample_id=f"followup:{food.name}",
            food_name=food.name,
            prompts=prompts,
            draft=draft,
            message=message,
            answer_items=draft_items(updated, lookup),
            reply=(
                f"已把{target['name']}改成{q_text}，并加上 "
                f"{reply_quantity(added_quantity, added_unit.label)}{added_food.name}。"
            ),
        )

    raise DatasetError(f"未知 followup 类型: {kind}")


FOLLOWUP_KINDS = ("change", "remove", "add", "nofood", "combo")


def build_food_samples(
    food: Food,
    pool: list[Food],
    lookup: dict[str, Food],
    prompts: dict[str, str],
    rng: random.Random,
    followup_kind: str,
) -> list[dict[str, Any]]:
    samples = [build_profile(food, prompts)]
    samples.extend(build_estimate(food, prompts))
    samples.append(build_describe(food, pool, prompts, rng, variant=0))
    samples.append(build_describe(food, pool, prompts, rng, variant=1))
    samples.append(build_followup(food, pool, lookup, prompts, rng, kind=followup_kind))
    return samples


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------


def _assert(condition: bool, sample_id: str, message: str) -> None:
    if not condition:
        raise DatasetError(f"{sample_id}: {message}")


def validate_sample(sample: dict[str, Any]) -> None:
    """Check a sample against the contracts enforced by the app parsers."""

    sid = sample.get("id", "<no id>")
    messages = sample.get("messages")
    _assert(isinstance(messages, list) and len(messages) == 3, sid, "messages 必须为 3 条")
    _assert(messages[0]["role"] == "system", sid, "缺少 system")
    _assert(messages[1]["role"] == "user", sid, "缺少 user")
    _assert(messages[2]["role"] == "assistant", sid, "缺少 assistant")
    try:
        answer = json.loads(messages[2]["content"])
    except json.JSONDecodeError as exc:
        raise DatasetError(f"{sid}: assistant 内容不是 JSON: {exc}") from exc
    _assert(isinstance(answer, dict), sid, "assistant JSON 应为对象")
    task = sample["task"]

    if task in ("profile", "estimate"):
        name = answer.get("name")
        _assert(isinstance(name, str) and name.strip() != "", sid, "name 为空")
        _assert(answer.get("category") in ALLOWED_CATEGORIES, sid, "category 非法")
        grams = answer.get("grams")
        _assert(isinstance(grams, (int, float)) and 1 <= grams <= 3000, sid, "grams 越界")
        _assert(answer.get("calories", 0) > 0, sid, "calories 必须 > 0")
        for key in ("protein_g", "fat_g", "carbs_g"):
            _assert(answer.get(key, -1) >= 0, sid, f"{key} 为负")
        _assert(answer.get("sodium_mg", -1) >= 0, sid, "sodium_mg 为负")
        _assert(0 <= answer.get("confidence", -1) <= 1, sid, "confidence 越界")
        _assert(isinstance(answer.get("assumptions"), list), sid, "assumptions 应为数组")
        if task == "profile":
            units = answer.get("units")
            _assert(isinstance(units, list), sid, "units 应为数组")
            if units:
                _assert(
                    abs(units[0]["grams"] - grams) < 1e-6,
                    sid,
                    "units[0].grams 必须等于 grams",
                )
                _assert(
                    answer.get("portion_label") == f"1{units[0]['label']}",
                    sid,
                    "portion_label 应与第一个单位一致",
                )
            else:
                _assert(
                    isinstance(answer.get("portion_label"), str)
                    and answer["portion_label"] != "",
                    sid,
                    "无单位时必须给出 portion_label",
                )
        else:
            user = messages[1]["content"]
            match = re.search(r"份量：(\d+)g", user)
            _assert(match is not None, sid, "estimate user 缺少份量")
            _assert(int(match.group(1)) == grams, sid, "grams 与用户份量不一致")
        return

    if task in ("describe", "followup"):
        items = answer.get("items")
        _assert(isinstance(items, list), sid, "items 应为数组")
        reply = answer.get("reply")
        _assert(isinstance(reply, str) and reply.strip() != "", sid, "reply 为空")
        if not items:
            _assert(task == "followup", sid, "describe 不应返回空清单")
        for item in items:
            _assert(isinstance(item, dict), sid, "item 应为对象")
            _assert(isinstance(item.get("name"), str) and item["name"], sid, "item.name 为空")
            _assert(item.get("category") in ALLOWED_CATEGORIES, sid, "item.category 非法")
            _assert(1 <= item.get("grams", 0) <= 3000, sid, "item.grams 越界")
            _assert(item.get("calories", -1) >= 0, sid, "item.calories 为负")
            _assert(item.get("quantity", 0) > 0, sid, "item.quantity 应 > 0")
            _assert(isinstance(item.get("unit"), str) and item["unit"], sid, "item.unit 为空")
            for key in ("protein_g", "fat_g", "carbs_g", "sodium_mg"):
                _assert(item.get(key, -1) >= 0, sid, f"item.{key} 为负")
        meal_type = answer.get("meal_type")
        _assert(
            meal_type is None or meal_type in ("breakfast", "lunch", "dinner", "snack"),
            sid,
            "meal_type 非法",
        )
        # The app requires the user's food name to be preserved verbatim.
        if task == "describe":
            user = messages[1]["content"]
            for item in items:
                _assert(item["name"] in user, sid, f"未保留用户菜名 {item['name']}")
        return

    raise DatasetError(f"{sid}: 未知 task {task!r}")


# ---------------------------------------------------------------------------
# Split + output
# ---------------------------------------------------------------------------


def pick_unseen_foods(foods: list[Food], ratio: float, rng: random.Random) -> set[str]:
    """Hold out whole foods per category so unseen-food metrics are honest."""

    by_category: dict[str, list[Food]] = defaultdict(list)
    for food in foods:
        by_category[food.category].append(food)
    unseen: set[str] = set()
    for category in sorted(by_category):
        names = sorted(food.name for food in by_category[category])
        count = int(round(len(names) * ratio))
        if len(names) >= 6:
            count = max(1, count)
        else:
            count = 0
        if count:
            unseen.update(rng.sample(names, k=min(count, len(names))))
    return unseen


def split_train_val(
    samples: list[dict[str, Any]], val_ratio: float, rng: random.Random
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Stratified-by-task random split (foods may appear on both sides)."""

    by_task: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for sample in samples:
        by_task[sample["task"]].append(sample)
    train: list[dict[str, Any]] = []
    val: list[dict[str, Any]] = []
    for task in sorted(by_task):
        group = sorted(by_task[task], key=lambda s: s["id"])
        rng.shuffle(group)
        count = int(round(len(group) * val_ratio))
        if len(group) > 1:
            count = max(1, min(count, len(group) - 1))
        val.extend(group[:count])
        train.extend(group[count:])
    return train, val


def write_jsonl(path: Path, samples: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as handle:
        for sample in samples:
            handle.write(compact_json(sample) + "\n")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_dataset(
    *,
    seed_path: Path,
    ai_service_path: Path,
    out_dir: Path,
    val_ratio: float,
    unseen_food_ratio: float,
    seed: int,
) -> dict[str, Any]:
    if not (0 < val_ratio < 1):
        raise DatasetError("--val-ratio 必须在 (0, 1) 之间")
    if not (0 <= unseen_food_ratio < 1):
        raise DatasetError("--unseen-food-ratio 必须在 [0, 1) 之间")

    prompts = load_prompts(ai_service_path)
    foods, skipped = load_foods(seed_path)
    foods.sort(key=lambda food: food.name)

    split_rng = random.Random(seed)
    unseen_names = pick_unseen_foods(foods, unseen_food_ratio, split_rng)
    train_pool = [food for food in foods if food.name not in unseen_names]
    unseen_pool = [food for food in foods if food.name in unseen_names]
    if len(train_pool) < 4:
        raise DatasetError("可用食物太少，无法构造组合餐示例")
    train_lookup = {food.name: food for food in train_pool}
    unseen_lookup = {food.name: food for food in unseen_pool}

    pool_samples: list[dict[str, Any]] = []
    for index, food in enumerate(train_pool):
        rng = random.Random(f"{seed}:{food.name}")
        kind = FOLLOWUP_KINDS[index % len(FOLLOWUP_KINDS)]
        pool_samples.extend(
            build_food_samples(food, train_pool, train_lookup, prompts, rng, followup_kind=kind)
        )

    unseen_samples: list[dict[str, Any]] = []
    for index, food in enumerate(unseen_pool):
        rng = random.Random(f"{seed}:unseen:{food.name}")
        kind = FOLLOWUP_KINDS[index % len(FOLLOWUP_KINDS)]
        unseen_samples.extend(
            build_food_samples(food, unseen_pool, unseen_lookup, prompts, rng, followup_kind=kind)
        )

    train, val = split_train_val(pool_samples, val_ratio, split_rng)
    train_rng = random.Random(f"{seed}:shuffle")
    train_rng.shuffle(train)
    val.sort(key=lambda s: s["id"])
    unseen_samples.sort(key=lambda s: s["id"])

    all_samples = [*train, *val, *unseen_samples]
    seen_ids: set[str] = set()
    for sample in all_samples:
        if sample["id"] in seen_ids:
            raise DatasetError(f"样本 id 重复: {sample['id']}")
        seen_ids.add(sample["id"])
        validate_sample(sample)
    overlap = {s["id"] for s in train} & {s["id"] for s in val}
    if overlap:
        raise DatasetError(f"train/val 重叠: {sorted(overlap)[:3]}")
    if {s["food"] for s in train} & unseen_names:
        raise DatasetError("unseen 食物泄漏进了训练集")

    out_dir.mkdir(parents=True, exist_ok=True)
    files = {
        "train": out_dir / "train.jsonl",
        "val": out_dir / "val.jsonl",
        "val_unseen_foods": out_dir / "val_unseen_foods.jsonl",
    }
    write_jsonl(files["train"], train)
    write_jsonl(files["val"], val)
    write_jsonl(files["val_unseen_foods"], unseen_samples)

    def stats(samples: list[dict[str, Any]]) -> dict[str, Any]:
        return {
            "count": len(samples),
            "by_task": dict(sorted(Counter(s["task"] for s in samples).items())),
            "foods": len({s["food"] for s in samples}),
        }

    manifest: dict[str, Any] = {
        "dataset_version": 1,
        "seed": seed,
        "val_ratio": val_ratio,
        "unseen_food_ratio": unseen_food_ratio,
        "source_foods": len(foods),
        "skipped_zero_calorie_foods": skipped,
        "unseen_foods": sorted(unseen_names),
        "splits": {
            "train": stats(train),
            "val": stats(val),
            "val_unseen_foods": stats(unseen_samples),
        },
        "prompt_sha256": {
            key: hashlib.sha256(value.encode("utf-8")).hexdigest()
            for key, value in prompts.items()
        },
        "files": {
            name: {"path": path.name, "sha256": sha256_file(path), "bytes": path.stat().st_size}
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
    parser.add_argument(
        "--seed-foods",
        type=Path,
        default=repo_root / "assets" / "seed_foods.json",
        help="path to assets/seed_foods.json",
    )
    parser.add_argument(
        "--ai-service",
        type=Path,
        default=repo_root / "lib" / "core" / "services" / "ai_service.dart",
        help="path to ai_service.dart (system prompts are extracted from it)",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=repo_root / "build" / "food_lora_data",
        help="output directory (default: build/food_lora_data, git-ignored)",
    )
    parser.add_argument("--val-ratio", type=float, default=0.1)
    parser.add_argument("--unseen-food-ratio", type=float, default=0.05)
    parser.add_argument("--seed", type=int, default=20261225)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        manifest = build_dataset(
            seed_path=args.seed_foods,
            ai_service_path=args.ai_service,
            out_dir=args.out_dir,
            val_ratio=args.val_ratio,
            unseen_food_ratio=args.unseen_food_ratio,
            seed=args.seed,
        )
    except (DatasetError, OSError, json.JSONDecodeError) as exc:
        print(f"构建失败: {exc}", file=sys.stderr)
        return 1
    print(f"输出目录: {args.out_dir}")
    for name, info in manifest["splits"].items():
        print(f"  {name}: {info['count']} 条 ({info['foods']} 种食物) {info['by_task']}")
    print(f"  unseen 食物: {len(manifest['unseen_foods'])} 种")
    print(f"  跳过 0 热量食物: {', '.join(manifest['skipped_zero_calorie_foods']) or '无'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
