#!/usr/bin/env python3
"""Build a database-aligned vision + text LoRA dataset for QingKa.

Supports two photo schemas:
* ``legacy``: cloud-style ``system`` + ``photoInstruction`` with 5 nutrition
  fields (for external language-only GGUF LoRA on the quantized 2B base);
* ``decoupled`` (CLI default, route 3 full-modality): on-device
  ``localPhotoSystem`` + ``localPhotoInstruction`` emitting only ``name``,
  ``alternatives``, ``unit``, ``quantity``, ``grams``, ``confidence``, ``bbox``
  (nutrition comes from the local food library after matching).

Also imports App ``TrainingExportService`` ZIP exports (``--user-export-zip``)
with per-photo train/``val_user.jsonl`` isolation, oversampling and simulated
offline-OCR prompt augmentation for packaged / long brand names.

Text prompts still come verbatim from ``ai_prompts.dart`` (``describe`` /
``profile`` / ``estimate``);
* vision gold ``name`` values are rewritten to canonical library names only when a
  strict, hand-reviewed synonym table (or exact match) applies — never loose-matched
  into a brand or combo dish — and nutrition is recomputed from the library row;
* text ``describe`` / ``followup`` gold ``name`` keeps the user's spoken wording
  (as required by ``AiPrompts.describe``) and every alias is verified through
  ``FoodLibraryMatcher.find_local_match`` to resolve to the target library row.

Pure standard library; outputs JSONL + manifest.json + alignment_report.json.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import random
import re
import sys
import zipfile
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402
import build_vision_dataset as bvd  # noqa: E402
from food_name_matcher import (  # noqa: E402
    BRAND_ALIASES,
    FoodLibraryMatcher,
    LibraryFood,
    dice_similarity,
    extract_brand,
    modifiers_in,
    split_brackets,
)

# Hand-reviewed, semantically strict synonyms: colloquial cooking phrasing ->
# a brand-free exact row in seed_foods.json. Entries that would bind to a
# brand row or a rice/combo meal (e.g. 木须肉 -> 木须肉饭) are intentionally absent.
VISION_SYNONYMS: dict[str, str] = {
    "韭菜炒鸡蛋": "韭菜炒蛋",
    "木耳炒肉丝": "木耳炒肉",
    "土豆炖牛腩": "土豆炖牛肉",
    "肉酱意大利面": "意大利面（煮）",
    "玉米棒": "玉米（煮）",
    "小笼汤包": "小笼包",
    "葱花手抓饼": "手抓饼",
    "冰激凌": "冰淇淋",
    "曲奇饼干": "曲奇",
    "凉拌腐竹": "腐竹",
    "凉拌木耳": "木耳",
    "凉拌海带丝": "海带（泡发）",
    "炒豆芽": "绿豆芽",
    "清炒绿豆芽": "绿豆芽",
    "清炒菠菜": "菠菜",
    "清炒山药": "山药",
    "拔丝山药": "山药",
    "清炒苦瓜": "苦瓜",
    "炒苦瓜": "苦瓜",
    "蒜蓉油麦菜": "油麦菜",
    "蚝油西兰花": "蒜蓉西兰花",
    "蚝油杏鲍菇": "杏鲍菇",
    "上汤娃娃菜": "娃娃菜",
    "蒜蓉娃娃菜": "娃娃菜",
    "重庆酸辣粉": "酸辣粉",
    "蒸蛋": "蒸蛋羹",
    "鸡蛋羹": "蒸蛋羹",
    "水蒸蛋": "蒸蛋羹",
    "肉末蒸蛋羹": "蒸蛋羹",
    "荷包蛋": "煎蛋",
    "水煮蛋": "鸡蛋",
    "煮鸡蛋": "鸡蛋",
    "白粥": "白米粥",
    "红薯粥": "白米粥",
    "面包": "白面包",
    "吐司": "吐司面包",
    "白吐司": "吐司面包",
    "酱牛肉": "卤牛肉",
    "白斩鸡": "白切鸡",
    "炒青菜": "小白菜",
    "青菜": "小白菜",
    "香菇青菜": "小白菜",
    "香菇炒青菜": "小白菜",
    "腊肠炒油菜": "小白菜",
    "炒花菜": "花菜",
    "炒蚕豆": "蚕豆",
    "凉拌黄瓜": "黄瓜",
    "口水黄瓜": "黄瓜",
    "拍黄瓜": "黄瓜",
    "凉拌猪耳": "猪耳",
    "烤鸡翅": "鸡翅",
    "炸鸡腿": "鸡腿",
    "红烧鸡爪": "卤鸡爪",
    "红烧带鱼": "带鱼（熟）",
    "带鱼": "带鱼（熟）",
    "蒜泥茄子": "茄子",
    "烤茄子": "茄子",
    "蒜蓉茄子": "茄子",
    "煎豆腐": "豆腐",
    "家常煎豆腐": "豆腐",
    "家常豆腐": "豆腐",
    "红烧豆腐": "豆腐",
    "蒸豆腐": "豆腐",
    "剁椒蒸豆腐": "豆腐",
    "青椒炒豆腐": "豆腐",
    "煎豆腐炖香菇": "豆腐",
    "白菜豆腐汤": "豆腐",
    "豆腐金针菇汤": "豆腐",
    "金针菇肉片汤": "金针菇",
    "凉拌胡萝卜丝": "胡萝卜",
    "南瓜杂粮饭团": "杂粮饭",
}

# Brands/food families from seed_foods.json for chain coverage.
PRIORITY_BRANDS = (
    "汉堡王",
    "麦当劳",
    "肯德基",
    "星巴克",
    "瑞幸",
    "老乡鸡",
    "蜜雪冰城",
    "霸王茶姬",
    "喜茶",
    "奈雪",
    "一点点",
    "茶百道",
    "古茗",
    "华莱士",
    "德克士",
    "必胜客",
    "达美乐",
    "萨莉亚",
    "吉野家",
    "食其家",
    "真功夫",
    "永和大王",
    "沙县小吃",
    "张亮麻辣烫",
    "杨国福麻辣烫",
    "海底捞",
    "太二酸菜鱼",
    "库迪",
    "幸运咖",
    "甜啦啦",
    "沪上阿姨",
    "益禾堂",
    "书亦烧仙草",
)

DEFAULT_EXCLUDE_FLAGS = ("non_food",)

# Chain / packaged brands seen in real exports or seed_foods rows whose names do
# not appear in food_name_matcher.BRAND_ALIASES (e.g. 肯德基, 便利蜂, 三品王).
EXTRA_CHAIN_BRANDS: tuple[str, ...] = (
    "肯德基",
    "德克士",
    "汉堡王",
    "麦当劳",
    "必胜客",
    "星巴克",
    "奈雪的茶",
    "霸王茶姬",
    "蜜雪冰城",
    "茶百道",
    "古茗",
    "沪上阿姨",
    "益禾堂",
    "书亦烧仙草",
    "甜啦啦",
    "幸运咖",
    "库迪",
    "瑞幸",
    "老乡鸡",
    "真功夫",
    "永和大王",
    "吉野家",
    "食其家",
    "萨莉亚",
    "达美乐",
    "赛百味",
    "华莱士",
    "塔斯汀",
    "正新鸡排",
    "周黑鸭",
    "绝味鸭脖",
    "三品王",
    "费大厨",
    "便利蜂",
    "罗森",
    "全家",
    "711",
    "7-Eleven",
    "海底捞",
    "小龙坎",
    "呷哺呷哺",
    "太二",
    "西贝",
    "外婆家",
    "绿茶餐厅",
    "农夫山泉",
    "怡宝",
    "百岁山",
    "元气森林",
    "可口可乐",
    "百事可乐",
    "康师傅",
    "统一",
    "娃哈哈",
    "伊利",
    "蒙牛",
    "光明",
    "安慕希",
    "特仑苏",
    "君乐宝",
    "雀巢",
    "卫龙",
    "良品铺子",
    "三只松鼠",
    "百草味",
)
_ALL_BRAND_KEYS: tuple[str, ...] = tuple(
    sorted(
        {*BRAND_ALIASES.keys(), *PRIORITY_BRANDS, *EXTRA_CHAIN_BRANDS},
        key=lambda b: (-len(b), b),
    )
)


def detect_brand(text: str) -> str | None:
    """Brand detection covering BRAND_ALIASES plus common chain/retail prefixes."""

    b = extract_brand(text)
    if b is not None:
        return b
    compact = re.sub(r"\s+", "", text or "").lower()
    for key in _ALL_BRAND_KEYS:
        if key and key.lower() in compact:
            return key
    return None


def _sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _library_units(food: LibraryFood) -> list[dict[str, Any]]:
    return [dict(u) for u in food.units]


def _scale_range(value: Any, ratio: float, is_calorie: bool) -> list[int | float] | None:
    if not isinstance(value, list) or len(value) != 2:
        return None
    out = []
    for item in value:
        try:
            scaled = float(item) * ratio
        except (TypeError, ValueError):
            return None
        out.append(max(1, bd.round_half_up(scaled)) if is_calorie else bd.number(scaled, 1))
    return out


def align_vision_dish(
    dish: dict[str, Any],
    matcher: FoodLibraryMatcher,
    stats: Counter[str],
) -> dict[str, Any]:
    """Map a silver-label vision dish to a canonical library name when safe."""

    out = dict(dish)
    raw_name = str(out["name"]).strip()
    original_cal = float(out.get("calories") or 1)
    target_name: str | None = None
    target_food: LibraryFood | None = None

    if raw_name in matcher.by_name:
        target_name = raw_name
        target_food = matcher.by_name[raw_name]
        stats["vision_name_exact"] += 1
    elif raw_name in VISION_SYNONYMS:
        cand = VISION_SYNONYMS[raw_name]
        cand_food = matcher.by_name.get(cand)
        if cand_food is None:
            raise bvd.VisionDatasetError(f"同义词目标不在 seed_foods.json: {raw_name} -> {cand}")
        if extract_brand(cand_food.name) is not None and extract_brand(raw_name) is None:
            raise bvd.VisionDatasetError(f"同义词目标带品牌但原名无品牌: {raw_name} -> {cand}")
        target_name = cand
        target_food = cand_food
        stats["vision_name_synonym"] += 1
    else:
        stats["vision_name_unmapped"] += 1

    # Clean noisy teacher assumption concatenations down to 1-2 short items.
    raw_assumptions = [str(a).strip() for a in (out.get("assumptions") or []) if str(a).strip()]
    clean_assumptions: list[str] = []
    for item in raw_assumptions:
        if item not in clean_assumptions:
            clean_assumptions.append(item)
        if len(clean_assumptions) >= 2:
            break

    if target_food is not None and target_food.calories > 0:
        grams = float(out["grams"])
        out["name"] = target_name
        out["category"] = target_food.category
        out.update(target_food.nutrition_for(grams))
        ratio = out["calories"] / original_cal if original_cal > 0 else 1.0
        if "grams_range" in out and out["grams_range"]:
            out["grams_range"] = [bd.number(g, 1) for g in out["grams_range"]]
        cal_range = _scale_range(out.get("calories_range"), ratio, True)
        if cal_range is not None:
            out["calories_range"] = cal_range
        else:
            out.pop("calories_range", None)
        out.pop("units", None)
        if target_food.units and "portion_label" not in out:
            out["portion_label"] = f"1{target_food.units[0]['label']}"
        assumptions = clean_assumptions or ["按菜品图片估算"]
        if raw_name != target_name:
            assumptions = [a for a in assumptions if "对齐食物库" not in a][:1] or ["参考本地食物库每100g营养"]
        out["assumptions"] = assumptions
        # Exact lookup must hold for the rewritten canonical name.
        tier, matched = matcher.match_kind(out["name"])
        assert tier == "exact" and matched is not None and matched.name == target_name
    else:
        out["assumptions"] = clean_assumptions or ["按照片估算"]

    # Keep stable key order for readability and consistent schema.
    ordered_keys = [
        "name",
        "category",
        "grams",
        "grams_range",
        "calories",
        "calories_range",
        "protein_g",
        "fat_g",
        "carbs_g",
        "sodium_mg",
        "confidence",
        "bbox",
        "portion_label",
        "assumptions",
    ]
    return {k: out[k] for k in ordered_keys if k in out and out[k] is not None}


# ---------------------------------------------------------------------------
# Spoken alias generation for describe / followup
# ---------------------------------------------------------------------------

BRACKET_RE = re.compile(r"[（(][^）)]*[）)]")


def strip_brackets_text(name: str) -> str:
    return BRACKET_RE.sub("", name).strip()


def build_brand_spoken_candidates(
    matcher: FoodLibraryMatcher,
) -> list[tuple[LibraryFood, str]]:
    """Generate (target_food, spoken_name) pairs verified by find_local_match.

    Only pairs whose spoken name is NOT already an exact row of a *different*
    food and which `find_local_match(spoken)` resolves to `target_food` survive.
    """

    out: list[tuple[LibraryFood, str]] = []
    seen: set[tuple[str, str]] = set()
    for food in matcher.bundled:
        brand = extract_brand(food.name)
        base_no_bracket = strip_brackets_text(food.name)
        candidates: set[str] = set()
        if brand and food.name.startswith(brand):
            short = food.name[len(brand) :].strip()
            short_base = strip_brackets_text(short)
            # Full brand + no-bracket name (e.g. 汉堡王大皇堡) and bare base (only
            # when unambiguous so `find_local_match` lands on this exact row).
            candidates.add(brand + short_base)
            candidates.add(short)
            if 2 <= len(short_base) <= 10:
                candidates.add(short_base)
        else:
            # Non-brand curated dishes: colloquial spoken forms via suffixes.
            pass
        for spoken in sorted(candidates):
            spoken = spoken.strip()
            if len(spoken) < 2 or spoken == food.name:
                continue
            if spoken in matcher.by_name:
                continue  # already exact for another row; skip
            matched = matcher.find_local_match(spoken)
            if matched is None or matched.name != food.name:
                continue
            key = (spoken, food.name)
            if key not in seen:
                seen.add(key)
                out.append((food, spoken))
    return out


def _item_with_spoken_name(food: LibraryFood, spoken: str, quantity: float, unit_label: str, unit_grams: float) -> dict[str, Any]:
    grams = int(bd.clamp(bd.round_half_up(quantity * unit_grams), 1, 3000))
    assumption = f"按{grams}g估算" if unit_label == "克" else f"按1{unit_label}约{bd.number(unit_grams, 2)}g估算"
    return {
        "name": spoken,
        "quantity": bd.number(quantity, 2),
        "unit": unit_label,
        "grams": grams,
        **food.nutrition_for(grams),
        "category": food.category,
        "confidence": 0.85,
        "assumptions": [assumption],
    }


def _pick_unit_for(food: LibraryFood, rng: random.Random) -> tuple[str, float]:
    if food.units and rng.random() < 0.7:
        u = rng.choice(list(food.units))
        label = str(u.get("label") or "").strip()
        grams = float(u.get("grams") or 0)
        if label and 1 <= grams <= 1500:
            return label, grams
    label = (food.portion_label or "1份").lstrip("0123456789.份 ").strip() or "份"
    grams = food.portion_grams if 10 <= food.portion_grams <= 1500 else 100.0
    return label, grams


def _message_with_spoken(food: LibraryFood, spoken: str, quantity: float, unit_label: str, rng: random.Random) -> str:
    q_text = bd.quantity_text(quantity, unit_label, rng)
    verb = "喝了" if food.category == "饮品" or (food.category == "豆奶" and unit_label in {"杯", "瓶", "盒"}) else "吃了"
    prefix = rng.choice(["", "", "早上", "中午", "晚上", "刚刚", "早餐", "午饭", "晚饭", "下午茶"])
    return f"{prefix}{verb}{q_text}{spoken}"


def _draft_json_entry(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "name": item["name"],
        "quantity": item["quantity"],
        "unit": item["unit"],
        "grams": item["grams"],
    }


def generate_text_samples(
    *,
    prompts: dict[str, str],
    matcher: FoodLibraryMatcher,
    target_text_count: int,
    rng: random.Random,
) -> list[dict[str, Any]]:
    """Generate text profile / estimate / describe / followup aligned to the DB."""

    candidates = build_brand_spoken_candidates(matcher)
    # Prefer well-known brands for the spoken-alias pool.
    priority_set = set(PRIORITY_BRANDS)
    priority_pairs = [
        (f, s) for f, s in candidates if any(f.name.startswith(b) for b in priority_set)
    ]
    other_pairs = [(f, s) for f, s in candidates if (f, s) not in priority_pairs]

    usable = [f for f in matcher.bundled if f.calories > 0 and 1 <= f.portion_grams <= 1500]
    brand_usable = [f for f in usable if extract_brand(f.name) is not None]
    plain_usable = [f for f in usable if extract_brand(f.name) is None]

    # Pools for multi-item meals: ordinary non-staple side dishes + staple + drink.
    side_pool = [f for f in plain_usable if f.category in {"菜品", "蔬菜", "肉蛋"}]
    staple_pool = [f for f in plain_usable if f.category == "主食"]
    drink_pool = [f for f in usable if f.category == "饮品" and f.portion_grams <= 700]
    combo_pool = [f for f in matcher.bundled if f.category == "套餐" and f.calories > 0]

    samples: list[dict[str, Any]] = []
    seen_ids: set[str] = set()

    def add_text(task: str, sys_key: str, user: str, answer: dict[str, Any], tag: str) -> None:
        sid = f"text:{task}:{tag}:{len(samples)}"
        if sid in seen_ids:
            return
        seen_ids.add(sid)
        samples.append(
            bd.chat_sample(
                sample_id=sid,
                task=task,
                food=tag,
                system_prompt=prompts[sys_key],
                user=user,
                answer=answer,
            )
        )

    # 1) profile + estimate with canonical library names (brand + non-brand balance).
    profile_foods = rng.sample(brand_usable, min(380, len(brand_usable))) + rng.sample(
        plain_usable, min(220, len(plain_usable))
    )
    for food in profile_foods:
        grams = food.portion_grams if food.portion_grams >= 1 else 100.0
        label = food.portion_label or f"1份"
        units = _library_units(food)
        answer = {
            "name": food.name,
            "category": food.category,
            "grams": bd.number(grams, 2),
            "portion_label": label,
            "units": units,
            **food.nutrition_for(grams),
            "confidence": 0.9,
            "assumptions": ["按本地食物库每100g数据换算"],
        }
        add_text("profile", "profilePrompt", f"菜名：{food.name}", answer, food.name)
        est_grams = bd.clamp(bd.round_half_up(grams), 20, 800)
        est_answer = {
            "name": food.name,
            "category": food.category,
            "grams": est_grams,
            **food.nutrition_for(est_grams),
            "confidence": 0.9,
            "assumptions": ["按本地食物库每100g数据换算"],
        }
        add_text("estimate", "estimatePrompt", f"菜名：{food.name}\n份量：{est_grams}g", est_answer, food.name)

    # 2) describe with verified spoken brand aliases (gold name = user's wording).
    rng.shuffle(priority_pairs)
    rng.shuffle(other_pairs)
    selected_pairs = (priority_pairs[:1100] + other_pairs[:500])
    rng.shuffle(selected_pairs)
    for food, spoken in selected_pairs:
        unit_label, unit_grams = _pick_unit_for(food, rng)
        qty = rng.choice([1.0, 1.0, 2.0, 0.5]) if unit_grams * 0.5 >= 5 else 1.0
        message = _message_with_spoken(food, spoken, qty, unit_label, rng)
        item = _item_with_spoken_name(food, spoken, qty, unit_label, unit_grams)
        answer: dict[str, Any] = {"items": [item]}
        meal_type = bd.meal_from_message(message)
        if meal_type:
            answer["meal_type"] = meal_type
        answer["reply"] = f"已记下 {bd.reply_quantity(qty, unit_label)}{spoken}。"
        add_text("describe", "describePrompt", f"当前待记录清单：[]\n最新一句话：{message}", answer, spoken)

    # 3) Multi-item meal describe: spoken chain item + staple / side / drink, or 2 dishes.
    alias_by_food: dict[str, list[str]] = defaultdict(list)
    for food, spoken in priority_pairs:
        alias_by_food[food.name].append(spoken)

    chain_foods = [f for f in brand_usable if alias_by_food.get(f.name)]
    for _ in range(220):
        f1 = rng.choice(chain_foods if chain_foods else brand_usable)
        f2 = rng.choice(staple_pool + side_pool)
        spoken1 = rng.choice(alias_by_food.get(f1.name, [f1.name]))
        spoken2 = f2.name
        u1, ug1 = _pick_unit_for(f1, rng)
        u2, ug2 = _pick_unit_for(f2, rng)
        q1, q2 = 1.0, 1.0
        msg = f"中午吃了{spoken1}，还吃了{q2:.0f}{u2}{spoken2}" if "吃了" in _message_with_spoken(f1, spoken1, 1, u1, rng) else f"{spoken1}一份加{spoken2}一份"
        msg = f"中午吃了1{u1}{spoken1}和1{u2}{spoken2}"
        it1 = _item_with_spoken_name(f1, spoken1, q1, u1, ug1)
        it2 = _item_with_spoken_name(f2, spoken2, q2, u2, ug2)
        answer = {"items": [it1, it2], "meal_type": "lunch", "reply": f"已记下 {spoken1} 和 {spoken2}。"}
        add_text("describe", "describePrompt", f"当前待记录清单：[]\n最新一句话：{msg}", answer, f"{spoken1}+{spoken2}")

    # Combo / meal item spoken directly (kept intact, resolves via combo or exact).
    for food in rng.sample(combo_pool, min(120, len(combo_pool))):
        u, ug = _pick_unit_for(food, rng)
        message = f"午饭吃了1{u}{food.name}"
        item = _item_with_spoken_name(food, food.name, 1.0, u, ug)
        answer = {"items": [item], "meal_type": "lunch", "reply": f"已记下 1 {u}{food.name}。"}
        add_text("describe", "describePrompt", f"当前待记录清单：[]\n最新一句话：{message}", answer, food.name)

    # 4) followup over draft with spoken items: change / add / remove / no-food.
    followup_source = selected_pairs[:600]
    for food, spoken in followup_source[:360]:
        u, ug = _pick_unit_for(food, rng)
        item = _item_with_spoken_name(food, spoken, 1.0, u, ug)
        draft = [_draft_json_entry(item)]
        kind = rng.choice(["change", "add", "remove", "nofood"])
        if kind == "change":
            new_q = 2.0
            message = f"把{spoken}改成2{u}"
            upd = [dict(item, quantity=2, grams=int(min(3000, ug * 2)), **food.nutrition_for(ug * 2))]
            add_text("followup", "describePrompt", f"当前待记录清单：{bd.compact_json(draft)}\n最新一句话：{message}",
                     {"items": upd, "reply": f"已把{spoken}改成2{u}。"}, spoken)
        elif kind == "add" and staple_pool:
            extra = rng.choice(staple_pool)
            u2, ug2 = _pick_unit_for(extra, rng)
            item2 = _item_with_spoken_name(extra, extra.name, 1.0, u2, ug2)
            message = f"再加一{u2}{extra.name}"
            add_text("followup", "describePrompt", f"当前待记录清单：{bd.compact_json(draft)}\n最新一句话：{message}",
                     {"items": [item, item2], "reply": f"已加上{extra.name}。"}, f"{spoken}+{extra.name}")
        elif kind == "remove":
            message = f"{spoken}不记了"
            add_text("followup", "describePrompt", f"当前待记录清单：{bd.compact_json(draft)}\n最新一句话：{message}",
                     {"items": [], "reply": f"已移除{spoken}。"}, spoken)
        else:
            msg = rng.choice(bd.NO_FOOD_MESSAGES)
            add_text("followup", "describePrompt", f"当前待记录清单：{bd.compact_json(draft)}\n最新一句话：{msg}",
                     {"items": [item], "reply": bd.FOLLOWUP_NO_FOOD_REPLY}, spoken)

    # 5) Subsample or pad deterministically to target count while keeping task mix.
    rng.shuffle(samples)
    if len(samples) > target_text_count:
        samples = samples[:target_text_count]
    return samples


def _describe_local_match_rate(samples: list[dict[str, Any]], matcher: FoodLibraryMatcher) -> dict[str, float | int]:
    items_total = 0
    items_exact = 0
    items_resolved = 0
    samples_all_resolved = 0
    for s in samples:
        answer = json.loads(s["messages"][2]["content"])
        items = answer.get("items") or ([answer] if "name" in answer else [])
        if not items:
            continue
        all_ok = True
        for it in items:
            name = str(it.get("name") or "").strip()
            items_total += 1
            if name in matcher.by_name:
                items_exact += 1
            if matcher.find_local_match(name) is not None:
                items_resolved += 1
            else:
                all_ok = False
        if all_ok:
            samples_all_resolved += 1
    n = len(samples) or 1
    return {
        "items": items_total,
        "item_exact_rate": round(items_exact / (items_total or 1), 4),
        "item_local_match_rate": round(items_resolved / (items_total or 1), 4),
        "sample_all_match_rate": round(samples_all_resolved / n, 4),
    }


def _vision_hit_rates(dishes: list[str], matcher: FoodLibraryMatcher) -> dict[str, float | int]:
    exact = sum(1 for n in dishes if n in matcher.by_name)
    resolved = sum(1 for n in dishes if matcher.find_local_match(n) is not None)
    return {
        "dishes": len(dishes),
        "exact_hits": exact,
        "exact_rate": round(exact / (len(dishes) or 1), 4),
        "local_match_hits": resolved,
        "local_match_rate": round(resolved / (len(dishes) or 1), 4),
    }


def _has_image(sample: dict[str, Any]) -> bool:
    content = sample["messages"][1]["content"]
    return isinstance(content, list) and any(
        isinstance(p, dict) and p.get("type") == "image" for p in content
    )



# ---------------------------------------------------------------------------
# Route-1 decoupled photo schema + user TrainingExportService ZIP import
# ---------------------------------------------------------------------------

NUTRITION_KEYS = ("calories", "protein_g", "fat_g", "carbs_g", "sodium_mg")
PHOTO_SCHEMAS = ("legacy", "decoupled")

# English packaging / signboard hints mirrored from PhotoOcrService & common chains.
BRAND_ENGLISH_ALIASES: dict[str, tuple[str, ...]] = {
    "汉堡王": ("BURGER KING", "BURGERKING"),
    "麦当劳": ("McDonald's", "MCDONALDS"),
    "肯德基": ("KFC",),
    "星巴克": ("STARBUCKS",),
    "瑞幸": ("luckin coffee",),
    "蜜雪冰城": ("MIXUE",),
    "霸王茶姬": ("CHAGEE",),
    "喜茶": ("HEYTEA",),
    "奈雪": ("NAYUKI",),
    "华莱士": ("Wallace",),
    "德克士": ("Dicos",),
    "必胜客": ("Pizza Hut",),
    "达美乐": ("Domino's",),
    "赛百味": ("SUBWAY",),
}

PRODUCT_ENGLISH_ALIASES: dict[str, str] = {
    "大皇堡": "WHOPPER",
    "皇堡": "WHOPPER",
    "小皇堡": "WHOPPER JR",
    "巨无霸": "BIG MAC",
    "麦辣鸡腿堡": "McSPICY",
    "麦香鱼": "Filet-O-Fish",
    "麦乐鸡": "McNUGGETS",
    "麦旋风": "McFLURRY",
    "伯牙绝弦": "Jasmine Green Milk Tea",
}

PACKAGING_KEYWORDS = ("包装", "袋装", "盒装", "瓶装", "罐装", "净含量", "规格", "g装", "ml", "mL")


def needs_ocr_clue(name: str) -> bool:
    """Whether a dish name is likely to benefit from offline OCR text clues."""

    text = (name or "").strip()
    if not text:
        return False
    if detect_brand(text) is not None:
        return True
    upper = text.upper()
    if any(alias in text or alias.upper() in upper for aliases in BRAND_ENGLISH_ALIASES.values() for alias in aliases):
        return True
    return any(key in text for key in PACKAGING_KEYWORDS)


def simulate_ocr_text(dishes: list[dict[str, Any]], rng: random.Random) -> str:
    """Build realistic, short packaging/tray-paper OCR text for a photo."""

    chunks: list[str] = []

    def push(token: str) -> None:
        token = token.strip()
        if token and token not in chunks:
            chunks.append(token)

    brands_seen: set[str] = set()
    for dish in dishes[:2]:
        name = str(dish.get("name") or "")
        brand = extract_brand(name)
        if brand is None:
            for b in BRAND_ENGLISH_ALIASES:
                if b in name:
                    brand = b
                    break
        if brand and brand not in brands_seen:
            brands_seen.add(brand)
            en_aliases = BRAND_ENGLISH_ALIASES.get(brand)
            if en_aliases and rng.random() < 0.8:
                push(rng.choice(en_aliases))
            push(brand)
            no_brand = name[len(brand) :] if name.startswith(brand) else name
        else:
            no_brand = name

        for zh_key, en_val in PRODUCT_ENGLISH_ALIASES.items():
            if zh_key in name and rng.random() < 0.6:
                push(en_val)
                break

        base, _ = split_brackets(no_brand)
        short = strip_brackets_text(no_brand)
        push(base.strip() or short or no_brand)
        tags = [t for t in BRACKET_RE.findall(name)]
        if tags and rng.random() < 0.5:
            push(re.findall(r"[^（）()]+", tags[0])[0] if re.findall(r"[^（）()]+", tags[0]) else "")

    if not chunks:
        push(dishes[0]["name"] if dishes else "食物")
    text = " ".join(chunks)
    return text[:220]


def _dish_brand(name: str) -> str | None:
    brand = detect_brand(name)
    if brand:
        return brand
    for zh in BRAND_ENGLISH_ALIASES:
        if zh in name:
            return zh
    return None


def related_library_alternatives(
    canonical_name: str,
    matcher: FoodLibraryMatcher,
    limit: int = 2,
) -> list[str]:
    """Pick up to ``limit`` related library names for ``alternatives``.

    Every candidate is an exact row in ``matcher`` (so alternatives always help
    local library fallback), shares category or brand with the primary dish,
    never conflicts on flavour modifiers, and never introduces a brand on a
    brand-free dish (even when ``find_local_match`` loosely matched a branded row).
    Unrelated same-category rows with near-zero name overlap are not emitted.
    """

    food = matcher.by_name.get(canonical_name) or matcher.find_local_match(canonical_name)
    anchor = food.name if food is not None else canonical_name
    target_food = food or matcher.by_name.get(anchor)
    # Brand purity is judged on what the dish name actually says, NOT on a loose
    # library match (e.g. 水煮玉米段 -> 海底捞玉米段 must stay brand-free).
    anchor_brand = _dish_brand(canonical_name)
    anchor_mods = modifiers_in(canonical_name)
    anchor_core = strip_brackets_text(canonical_name)
    limit = max(0, int(limit))
    if limit == 0:
        return []

    scored: list[tuple[float, int, str]] = []
    pool = matcher.bundled or []
    for cand in pool:
        if cand.name == anchor or cand.name == canonical_name:
            continue
        cand_brand = _dish_brand(cand.name)
        cand_is_branded = cand_brand is not None or cand.source == "chain"
        if anchor_brand is None and cand_is_branded:
            continue  # never pull a brand-free dish into a brand / chain item
        same_brand = anchor_brand is not None and cand_brand == anchor_brand
        if anchor_brand is not None and not same_brand:
            continue
        cand_mods = modifiers_in(cand.name)
        if anchor_mods and cand_mods and anchor_mods != cand_mods:
            # Both sides specify explicit flavour modifiers and disagree.
            shared = anchor_mods & cand_mods
            if not shared and not (anchor_mods <= cand_mods):
                continue
        same_cat = target_food is not None and cand.category == target_food.category
        core = strip_brackets_text(cand.name)
        sim = dice_similarity(anchor_core, core)
        if not same_brand:
            # Require genuine lexical overlap, not merely a shared coarse category.
            contained = len(anchor_core) >= 2 and len(core) >= 2 and (
                anchor_core in core or core in anchor_core
            )
            if not (same_cat and (sim >= 0.3 or contained)):
                continue
        score = 10.0 + (35.0 if same_brand else 0.0) + (12.0 if same_cat else 0.0)
        score += sim * 30.0 + 4.0 * len(anchor_mods & cand_mods)
        score -= abs(len(core) - len(anchor_core)) * 1.5
        if target_food is not None and target_food.portion_grams > 0:
            rel_diff = abs(cand.portion_grams - target_food.portion_grams) / target_food.portion_grams
            score -= min(rel_diff, 3.0) * 4.0
        scored.append((score, len(cand.name), cand.name))

    scored.sort(key=lambda item: (-item[0], item[1], item[2]))
    out: list[str] = []
    for _, _, name in scored:
        if name != anchor and name != canonical_name and name not in out:
            out.append(name)
        if len(out) >= limit:
            break
    return out


def _bbox_or_none(value: Any) -> list[int | float] | None:
    if not isinstance(value, list) or len(value) != 4:
        return None
    vals: list[float] = []
    for v in value:
        if isinstance(v, bool) or not isinstance(v, (int, float)):
            return None
        vals.append(float(v))
    x, y, w, h = vals
    if not (0 <= x <= 1 and 0 <= y <= 1 and 0 < w <= 1 and 0 < h <= 1):
        return None
    return [bd.number(v, 4) for v in vals]


def _unit_quantity_from_aligned(
    raw_dish: dict[str, Any], aligned_dish: dict[str, Any], matcher: FoodLibraryMatcher
) -> tuple[str, int | float]:
    grams = float(aligned_dish.get("grams") or 100.0)
    label = ""
    portion_label = str(aligned_dish.get("portion_label") or raw_dish.get("portion_label") or "")
    m = re.match(r"^\s*\d+(?:\.\d+)?\s*(.+?)\s*$", portion_label)
    if m:
        label = m.group(1)
    units = aligned_dish.get("units") or []
    food = matcher.find_local_match(aligned_dish["name"])
    if food is not None and not units:
        units = list(food.units)
    if not label and units and isinstance(units[0], dict):
        label = str(units[0].get("label") or "").strip()
    if not label:
        label = "份"
    if label == "克":
        return label, bd.number(grams, 2)
    unit_grams = 0.0
    for u in units:
        if isinstance(u, dict) and str(u.get("label") or "").strip() == label:
            unit_grams = float(u.get("grams") or 0)
            break
    if unit_grams <= 0 and food is not None and food.units:
        unit_grams = float(food.units[0].get("grams") or 0)
    if unit_grams <= 0 and food is not None and food.portion_grams > 0:
        unit_grams = food.portion_grams
    if unit_grams <= 0:
        unit_grams = grams if grams > 0 else 100.0
    qty = max(0.05, round(grams / unit_grams, 2))
    return label, bd.number(qty, 2)


def to_decoupled_dish(
    raw_dish: dict[str, Any],
    aligned_dish: dict[str, Any],
    matcher: FoodLibraryMatcher,
) -> dict[str, Any]:
    name = str(aligned_dish["name"]).strip()
    unit, quantity = _unit_quantity_from_aligned(raw_dish, aligned_dish, matcher)
    grams = bd.number(float(bd.clamp(float(aligned_dish.get("grams") or 1), 1, 3000)), 1)
    raw_conf = raw_dish.get("confidence")
    conf = float(raw_conf) if isinstance(raw_conf, (int, float)) and not isinstance(raw_conf, bool) else 0.85
    conf = float(bd.clamp(conf, 0.05, 1.0))
    out: dict[str, Any] = {
        "name": name,
        "alternatives": related_library_alternatives(name, matcher, limit=2),
        "unit": unit,
        "quantity": quantity,
        "grams": grams,
        "confidence": bd.number(conf, 2),
    }
    bbox = _bbox_or_none(aligned_dish.get("bbox") or raw_dish.get("bbox"))
    if bbox is not None:
        out["bbox"] = bbox
    return out


def user_item_to_dish(item: dict[str, Any], matcher: FoodLibraryMatcher) -> dict[str, Any] | None:
    """Convert one App `meal_entries` export item into a decoupled gold dish."""

    name = str(item.get("name") or "").strip()
    if not name:
        return None
    try:
        grams_f = float(item.get("grams"))
    except (TypeError, ValueError):
        return None
    if not (grams_f > 0):
        return None
    grams = bd.number(bd.clamp(grams_f, 1, 3000), 1)
    unit = str(item.get("unit") or "克").strip() or "克"
    qty: float | None = None
    try:
        raw_amt = item.get("unit_amount")
        if raw_amt is not None and float(raw_amt) > 0:
            qty = float(raw_amt)
    except (TypeError, ValueError):
        qty = None
    if unit == "克":
        qty = grams_f
    elif qty is None:
        try:
            ug = float(item.get("unit_grams"))
        except (TypeError, ValueError):
            ug = 0.0
        qty = grams_f / ug if ug > 0 else (grams_f if unit == "克" else 1.0)
    quantity = bd.number(max(0.01, qty), 2)
    return {
        "name": name,
        "alternatives": related_library_alternatives(name, matcher, limit=2),
        "unit": unit,
        "quantity": quantity,
        "grams": grams,
        "confidence": 0.95,
    }


def validate_decoupled_sample(sample: dict[str, Any]) -> None:
    sid = sample.get("id", "<no id>")
    messages = sample.get("messages")
    if not isinstance(messages, list) or len(messages) != 3:
        raise bvd.VisionDatasetError(f"{sid}: messages 必须为 3 条")
    if messages[0]["role"] != "system" or not str(messages[0]["content"]).strip():
        raise bvd.VisionDatasetError(f"{sid}: 缺少 system")
    user_content = messages[1].get("content")
    if messages[1]["role"] != "user" or not isinstance(user_content, list):
        raise bvd.VisionDatasetError(f"{sid}: user content 必须为图文数组")
    texts = [p.get("text") for p in user_content if isinstance(p, dict) and p.get("type") == "text"]
    imgs = [p.get("image") for p in user_content if isinstance(p, dict) and p.get("type") == "image"]
    if len(texts) != 1 or not texts[0].strip() or len(imgs) != 1 or not str(imgs[0]).strip():
        raise bvd.VisionDatasetError(f"{sid}: user content 需要恰好 1 条 text 与 1 张 image")
    try:
        answer = json.loads(messages[2]["content"])
    except (json.JSONDecodeError, KeyError) as exc:
        raise bvd.VisionDatasetError(f"{sid}: assistant 不是合法 JSON: {exc}") from exc
    if not isinstance(answer, dict) or not isinstance(answer.get("dishes"), list):
        raise bvd.VisionDatasetError(f"{sid}: 缺少 dishes 数组")
    if not answer["dishes"] and not answer.get("note"):
        raise bvd.VisionDatasetError(f"{sid}: 空 dishes 需带 note")
    for dish in answer["dishes"]:
        if not isinstance(dish, dict) or not str(dish.get("name") or "").strip():
            raise bvd.VisionDatasetError(f"{sid}: dish.name 为空")
        for bad_key in NUTRITION_KEYS:
            if bad_key in dish:
                raise bvd.VisionDatasetError(f"{sid}: decoupled schema 不应含 {bad_key}")
        alts = dish.get("alternatives")
        if not isinstance(alts, list) or len(alts) > 2 or any(not isinstance(a, str) or not a.strip() for a in alts):
            raise bvd.VisionDatasetError(f"{sid}: alternatives 必须为最多 2 个非空字符串")
        if len(set(alts)) != len(alts) or dish["name"] in alts:
            raise bvd.VisionDatasetError(f"{sid}: alternatives 重复或包含主名")
        unit = dish.get("unit")
        if not isinstance(unit, str) or not unit.strip():
            raise bvd.VisionDatasetError(f"{sid}: unit 为空")
        qty = dish.get("quantity")
        if not isinstance(qty, (int, float)) or isinstance(qty, bool) or qty <= 0:
            raise bvd.VisionDatasetError(f"{sid}: quantity 非法")
        grams = dish.get("grams")
        if not isinstance(grams, (int, float)) or isinstance(grams, bool) or not (1 <= grams <= 3000):
            raise bvd.VisionDatasetError(f"{sid}: grams 越界")
        conf = dish.get("confidence")
        if not isinstance(conf, (int, float)) or isinstance(conf, bool) or not (0 <= conf <= 1):
            raise bvd.VisionDatasetError(f"{sid}: confidence 越界")
        if "bbox" in dish and _bbox_or_none(dish["bbox"]) is None:
            raise bvd.VisionDatasetError(f"{sid}: bbox 非法")


def _safe_zip_rel(name: str) -> str | None:
    norm = name.replace("\\", "/")
    p = Path(norm)
    if norm.startswith("/") or p.is_absolute() or any(part in ("..", "") for part in norm.split("/")):
        # Allow trailing slash directory entries separately; reject traversal.
        if any(part == ".." for part in norm.split("/")) or norm.startswith("/"):
            return None
    parts = [part for part in norm.split("/") if part]
    if not parts or any(part == ".." for part in parts):
        return None
    return "/".join(parts)


def load_user_export_records(
    *,
    user_export_zips: list[Path],
    images_out_dir: Path,
    image_prefix: str,
    matcher: FoodLibraryMatcher,
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Read App export ZIPs, extract deduplicated photos and convert dishes.

    Returns ``(photos, zip_summaries)`` where each photo dict holds unique
    ``photo_id``, absolute ``local_path``, ``stored_image`` (for chat messages),
    ``dishes`` (decoupled gold list) and ``ocr_eligible``.
    """

    import hashlib as _hashlib

    images_out_dir.mkdir(parents=True, exist_ok=True)
    photos: list[dict[str, Any]] = []
    zip_summaries: list[dict[str, Any]] = []
    seen_photo_sha: dict[str, int] = {}  # content sha256 -> index in photos

    for zip_index, zip_path in enumerate(user_export_zips):
        zip_path = Path(zip_path)
        if not zip_path.is_file():
            raise FileNotFoundError(f"用户导出 ZIP 不存在: {zip_path}")
        with zipfile.ZipFile(zip_path, "r") as zf:
            safe_names = {info.filename: _safe_zip_rel(info.filename) for info in zf.infolist()}
            if "records.jsonl" not in safe_names or safe_names["records.jsonl"] != "records.jsonl":
                raise bvd.VisionDatasetError(f"{zip_path} 缺少 records.jsonl")
            raw_lines = zf.read("records.jsonl").decode("utf-8-sig").splitlines()
            zip_manifest = {}
            if "manifest.json" in safe_names and safe_names["manifest.json"] == "manifest.json":
                zip_manifest = json.loads(zf.read("manifest.json").decode("utf-8-sig"))
            records_count = 0
            skipped_items = 0
            for line in raw_lines:
                if not line.strip():
                    continue
                record = json.loads(line)
                photo_rel = _safe_zip_rel(str(record.get("photo") or ""))
                if not photo_rel or photo_rel not in safe_names or safe_names[photo_rel] != photo_rel:
                    raise bvd.VisionDatasetError(f"{zip_path}: 非法或不存在的照片路径 {photo_rel!r}")
                photo_bytes = zf.read(photo_rel)
                if not photo_bytes:
                    continue
                sha = _hashlib.sha256(photo_bytes).hexdigest()
                items = record.get("items") if isinstance(record.get("items"), list) else []
                dishes: list[dict[str, Any]] = []
                for item in items:
                    if not isinstance(item, dict):
                        skipped_items += 1
                        continue
                    dish = user_item_to_dish(item, matcher)
                    if dish is None:
                        skipped_items += 1
                    else:
                        dishes.append(dish)
                if not dishes:
                    continue
                if sha in seen_photo_sha:
                    # Identical photo bytes: keep single photo record, merge new unique names.
                    existing = photos[seen_photo_sha[sha]]
                    existing_names = {d["name"] for d in existing["dishes"]}
                    for d in dishes:
                        if d["name"] not in existing_names:
                            existing["dishes"].append(d)
                            existing_names.add(d["name"])
                    continue
                ext = Path(photo_rel).suffix.lower() or ".jpg"
                dest_name = f"u{zip_index:02d}_{len(photos):05d}{ext}"
                dest_path = images_out_dir / dest_name
                dest_path.write_bytes(photo_bytes)
                photo_id = f"user:{zip_index}:{sha[:16]}"
                entry = {
                    "photo_id": photo_id,
                    "local_path": dest_path,
                    "stored_image": f"{image_prefix.rstrip('/')}/user_photos/{dest_name}",
                    "rel_image": f"user_photos/{dest_name}",
                    "dishes": dishes,
                    "food": "+".join(d["name"] for d in dishes)[:60],
                    "ocr_eligible": any(needs_ocr_clue(d["name"]) for d in dishes),
                    "date": str(record.get("date") or ""),
                    "meal_type": str(record.get("meal_type") or ""),
                    "zip": zip_path.name,
                }
                seen_photo_sha[sha] = len(photos)
                photos.append(entry)
                records_count += 1
            zip_summaries.append(
                {
                    "zip": str(zip_path),
                    "format_version": zip_manifest.get("format_version"),
                    "unique_photos_imported": records_count,
                    "skipped_invalid_items": skipped_items,
                }
            )
    return photos, zip_summaries


def make_decoupled_vision_sample(
    *,
    sample_id: str,
    system_prompt: str,
    instruction: str,
    stored_image: str,
    dishes: list[dict[str, Any]],
    food_label: str,
) -> dict[str, Any]:
    answer: dict[str, Any] = {"dishes": dishes}
    sample = {
        "id": sample_id,
        "task": "vision",
        "food": food_label,
        "messages": [
            {"role": "system", "content": system_prompt},
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": instruction},
                    {"type": "image", "image": stored_image},
                ],
            },
            {"role": "assistant", "content": bd.compact_json(answer)},
        ],
    }
    validate_decoupled_sample(sample)
    return sample


def _user_legacy_sample(
    photo: dict[str, Any],
    system_prompt: str,
    instruction: str,
    matcher: FoodLibraryMatcher,
    tag: str,
) -> dict[str, Any] | None:
    dishes = []
    for d in photo["dishes"]:
        food = matcher.find_local_match(d["name"])
        grams = float(d["grams"])
        item = {
            "name": d["name"],
            "category": food.category if food else "菜品",
            "grams": bd.number(grams, 1),
        }
        if food is not None and food.calories > 0:
            item.update(food.nutrition_for(grams))
        else:
            item.update({"calories": 150, "protein_g": 5.0, "fat_g": 5.0, "carbs_g": 20.0, "sodium_mg": 200})
        item.update({"confidence": 0.9, "assumptions": ["用户确认份量"]})
        dishes.append(item)
    sample = {
        "id": f"{photo['photo_id']}:{tag}",
        "task": "vision",
        "food": photo["food"],
        "messages": [
            {"role": "system", "content": system_prompt},
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": instruction},
                    {"type": "image", "image": photo["stored_image"]},
                ],
            },
            {"role": "assistant", "content": bd.compact_json({"dishes": dishes, "image_quality": "good"})},
        ],
    }
    bvd.validate_vision_sample(sample)
    return sample


def build_db_aligned_dataset(
    *,
    labels_path: Path | None,
    images_dir: Path,
    review_queue_path: Path | None,
    ai_service_path: Path,
    seed_path: Path,
    meal_combos_path: Path,
    out_dir: Path,
    image_prefix: str,
    val_vision_ratio: float = 0.08,
    val_text_ratio: float = 0.1,
    text_ratio_target: float = 0.4,
    seed: int = 3407,
    exclude_flags: tuple[str, ...] = DEFAULT_EXCLUDE_FLAGS,
    check_images: bool = True,
    photo_schema: str = "legacy",
    user_export_zips: list[Path] | None = None,
    user_oversample: int = 8,
    user_val_ratio: float = 0.15,
    user_ocr_aug_prob: float = 0.5,
) -> dict[str, Any]:
    if photo_schema not in PHOTO_SCHEMAS:
        raise ValueError(f"未知 photo_schema={photo_schema!r}，可选 {PHOTO_SCHEMAS}")
    if not (0.0 <= user_val_ratio < 1.0):
        raise ValueError(f"user_val_ratio 需在 [0, 1) 内，当前 {user_val_ratio}")
    if user_oversample < 1:
        raise ValueError(f"user_oversample 需 >= 1，当前 {user_oversample}")
    if not (0.0 <= user_ocr_aug_prob <= 1.0):
        raise ValueError(f"user_ocr_aug_prob 需在 [0, 1] 内，当前 {user_ocr_aug_prob}")

    prompts = bd.load_prompts(ai_service_path)
    photo_instruction = bd.load_photo_instruction(ai_service_path)
    local_photo_prompts = (
        bd.load_local_photo_prompts(ai_service_path) if photo_schema == "decoupled" else None
    )
    matcher = FoodLibraryMatcher(seed_path, meal_combos_path)

    review_flags = (
        bvd.load_review_flags(review_queue_path)
        if review_queue_path is not None and review_queue_path.is_file()
        else {}
    )
    excl = {f.strip() for f in exclude_flags if f and f.strip()}

    groups: dict[str, list[dict[str, str]]] = {}
    if labels_path is not None and Path(labels_path).is_file():
        with Path(labels_path).open("r", encoding="utf-8-sig", newline="") as handle:
            reader = csv.DictReader(handle)
            for line_no, row in enumerate(reader, start=2):
                row["_line"] = str(line_no)
                image = (row.get("image") or "").strip()
                if not image or review_flags.get(image, set()) & excl:
                    continue
                groups.setdefault(image, []).append(row)

    rng = random.Random(seed)
    vision_samples: list[dict[str, Any]] = []
    raw_dish_names: list[str] = []
    aligned_dish_names: list[str] = []
    synonym_counter: Counter[str] = Counter()
    stat_counter: Counter[str] = Counter()

    for image in sorted(groups):
        rows = groups[image]
        image_path = Path(image)
        if not image_path.is_absolute():
            image_path = images_dir / image_path
        if check_images and not image_path.is_file():
            continue
        stored_image = f"{image_prefix.rstrip('/')}/{Path(image).as_posix()}"
        aligned_dishes: list[dict[str, Any]] = []
        for row in rows:
            raw_dish = bvd.build_dish(row)
            raw_dish_names.append(raw_dish["name"])
            aligned = align_vision_dish(raw_dish, matcher, stat_counter)
            aligned_dish_names.append(aligned["name"])
            if aligned["name"] != raw_dish["name"]:
                synonym_counter[f"{raw_dish['name']}->{aligned['name']}"] += 1
            aligned_dishes.append(aligned)

        answer: dict[str, Any] = {"dishes": aligned_dishes}
        first = rows[0]
        quality = (first.get("image_quality") or "").strip()
        if quality and quality in {"good", "fair", "poor"}:
            answer["image_quality"] = quality
        else:
            answer["image_quality"] = "good"
        if photo_schema == "decoupled":
            assert local_photo_prompts is not None
            dec_dishes = [
                to_decoupled_dish(raw_d, al_d, matcher)
                for raw_d, al_d in zip(
                    [bvd.build_dish(r) for r in rows], aligned_dishes
                )
            ]
            sample = make_decoupled_vision_sample(
                sample_id=f"vision:{image}",
                system_prompt=local_photo_prompts.system,
                instruction=local_photo_prompts.instruction(None),
                stored_image=stored_image,
                dishes=dec_dishes,
                food_label=dec_dishes[0]["name"],
            )
        else:
            sample = {
                "id": f"vision:{image}",
                "task": "vision",
                "food": aligned_dishes[0]["name"],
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
            bvd.validate_vision_sample(sample)
        vision_samples.append(sample)

    # Split vision deterministically by image (already sorted by image path).
    if vision_samples:
        rng.shuffle(vision_samples)
        val_vis_n = max(1, int(round(len(vision_samples) * val_vision_ratio))) if len(vision_samples) > 1 else 0
        val_vision = sorted(vision_samples[:val_vis_n], key=lambda s: s["id"])
        train_vision = sorted(vision_samples[val_vis_n:], key=lambda s: s["id"])
    else:
        val_vision, train_vision = [], []

    # ---- User real-photo export ZIPs (isolated by photo into val_user.jsonl) ----
    assert local_photo_prompts is not None or photo_schema != "decoupled"
    user_photos: list[dict[str, Any]] = []
    user_zip_summaries: list[dict[str, Any]] = []
    train_user: list[dict[str, Any]] = []
    val_user: list[dict[str, Any]] = []
    user_ocr_variant_samples = 0
    user_ocr_eligible_photos = 0
    user_train_unique_photos = 0

    if user_export_zips:
        user_photos, user_zip_summaries = load_user_export_records(
            user_export_zips=list(user_export_zips),
            images_out_dir=out_dir / "user_photos",
            image_prefix=image_prefix,
            matcher=matcher,
        )
        # Deterministic shuffle of unique user photos, then split by photo_id.
        # Pre-sort by photo_id first so input record ordering never leaks into split.
        user_photos.sort(key=lambda p: p["photo_id"])
        rng.shuffle(user_photos)
        n_u = len(user_photos)
        if n_u >= 2 and user_val_ratio > 0:
            n_u_val = min(n_u - 1, max(1, int(round(n_u * user_val_ratio))))
        else:
            n_u_val = 0
        val_u_photos = sorted(user_photos[:n_u_val], key=lambda p: p["photo_id"])
        train_u_photos = user_photos[n_u_val:]
        user_train_unique_photos = len(train_u_photos)

        if photo_schema == "decoupled":
            sys_p = local_photo_prompts.system
            instr_plain = local_photo_prompts.instruction(None)
            for p in val_u_photos:
                val_user.append(
                    make_decoupled_vision_sample(
                        sample_id=f"{p['photo_id']}:val",
                        system_prompt=sys_p,
                        instruction=instr_plain,
                        stored_image=p["stored_image"],
                        dishes=p["dishes"],
                        food_label=p["food"],
                    )
                )
            # Build one base sample + probabilistic OCR variant per copy, then repeat.
            copy_groups: list[list[dict[str, Any]]] = []
            for p in train_u_photos:
                group_samples: list[dict[str, Any]] = [
                    make_decoupled_vision_sample(
                        sample_id=f"{p['photo_id']}:base",
                        system_prompt=sys_p,
                        instruction=instr_plain,
                        stored_image=p["stored_image"],
                        dishes=p["dishes"],
                        food_label=p["food"],
                    )
                ]
                if p["ocr_eligible"]:
                    user_ocr_eligible_photos += 1
                for copy_idx in range(user_oversample):
                    if p["ocr_eligible"] and rng.random() < user_ocr_aug_prob:
                        ocr_text = simulate_ocr_text(p["dishes"], rng)
                        group_samples.append(
                            make_decoupled_vision_sample(
                                sample_id=f"{p['photo_id']}:ocr:{copy_idx}",
                                system_prompt=sys_p,
                                instruction=local_photo_prompts.instruction(ocr_text),
                                stored_image=p["stored_image"],
                                dishes=p["dishes"],
                                food_label=p["food"],
                            )
                        )
                        user_ocr_variant_samples += 1
                    else:
                        group_samples.append(
                            make_decoupled_vision_sample(
                                sample_id=f"{p['photo_id']}:plain:{copy_idx}",
                                system_prompt=sys_p,
                                instruction=instr_plain,
                                stored_image=p["stored_image"],
                                dishes=p["dishes"],
                                food_label=p["food"],
                            )
                        )
                copy_groups.append(group_samples)
            # Round-robin interleave across distinct user photos before mixing
            # with public data so oversampled copies are not adjacent repeats.
            for round_idx in range(max((len(g) for g in copy_groups), default=0)):
                for group_samples in copy_groups:
                    if round_idx < len(group_samples):
                        train_user.append(group_samples[round_idx])
        else:
            # In legacy mode user real photos still use legacy prompts via decoupled
            # dish data enriched with library nutrition when available.
            for p in val_u_photos:
                leg = _user_legacy_sample(p, prompts["systemPrompt"], photo_instruction, matcher, "val")
                if leg is not None:
                    val_user.append(leg)
            for p in train_u_photos:
                for copy_idx in range(user_oversample):
                    leg = _user_legacy_sample(p, prompts["systemPrompt"], photo_instruction, matcher, f"copy{copy_idx}")
                    if leg is not None:
                        train_user.append(leg)
            user_ocr_eligible_photos = sum(1 for p in train_u_photos if p["ocr_eligible"])

    # Text samples (~text_ratio_target share of the combined training set,
    # counting both public vision and oversampled user vision rows).
    non_text_train = len(train_vision) + len(train_user)
    if text_ratio_target >= 0.999:
        target_text = 0
    elif 0.0 <= text_ratio_target < 1.0 and non_text_train:
        desired_train_text = non_text_train * text_ratio_target / (1.0 - text_ratio_target)
        # Account for the val_text holdout taken from all_text so train share matches.
        keep = min(1.0, max(0.05, 1.0 - float(val_text_ratio)))
        target_text = int(round(desired_train_text / keep))
    else:
        target_text = 0
    all_text = generate_text_samples(
        prompts=prompts,
        matcher=matcher,
        target_text_count=target_text,
        rng=rng,
    )
    rng.shuffle(all_text)
    if all_text:
        val_text_n = min(len(all_text), max(1, int(round(len(all_text) * val_text_ratio)))) if len(all_text) > 1 else 0
        val_text = sorted(all_text[:val_text_n], key=lambda s: s["id"])
        train_text = sorted(all_text[val_text_n:], key=lambda s: s["id"])
    else:
        val_text, train_text = [], []

    # User training samples go into train.jsonl; user val samples stay isolated
    # in val_user.jsonl (not mixed into val.jsonl / val_vision.jsonl).
    train = train_vision + train_user + train_text
    rng.shuffle(train)
    val_all = val_vision + val_text
    rng.shuffle(val_all)

    out_dir.mkdir(parents=True, exist_ok=True)
    outputs = {
        "train": (train, "train.jsonl"),
        "val_vision": (val_vision, "val_vision.jsonl"),
        "val_text": (val_text, "val_text.jsonl"),
        "val": (val_all, "val.jsonl"),
        "val_user": (val_user, "val_user.jsonl"),
    }
    for _, (rows, filename) in outputs.items():
        bd.write_jsonl(out_dir / filename, rows)

    files_meta = {
        key: {
            "path": filename,
            "count": len(rows),
            "sha256": bd.sha256_file(out_dir / filename),
            "bytes": (out_dir / filename).stat().st_size,
        }
        for key, (rows, filename) in outputs.items()
    }
    prompt_meta = {
        "system": _sha256_text(prompts["systemPrompt"]),
        "photoInstruction": _sha256_text(photo_instruction),
        "estimate": _sha256_text(prompts["estimatePrompt"]),
        "profile": _sha256_text(prompts["profilePrompt"]),
        "describe": _sha256_text(prompts["describePrompt"]),
    }
    if local_photo_prompts is not None:
        prompt_meta.update(local_photo_prompts.sha256_map())

    # Before/after hit-rate report on vision dish names.
    before_exact = sum(1 for n in raw_dish_names if n in matcher.by_name) / (len(raw_dish_names) or 1)
    after_exact = sum(1 for n in aligned_dish_names if n in matcher.by_name) / (len(aligned_dish_names) or 1)
    before_local = sum(1 for n in raw_dish_names if matcher.find_local_match(n) is not None) / (len(raw_dish_names) or 1)
    after_local = sum(1 for n in aligned_dish_names if matcher.find_local_match(n) is not None) / (len(aligned_dish_names) or 1)
    # Count of exact hits that resolve to a *brand-free* row (no forced brand binding).
    before_plain_exact = sum(
        1 for n in raw_dish_names if n in matcher.by_name and extract_brand(n) is None
    ) / (len(raw_dish_names) or 1)
    after_plain_exact = sum(
        1 for n in aligned_dish_names if n in matcher.by_name and extract_brand(n) is None
    ) / (len(aligned_dish_names) or 1)

    report = {
        "vision_labels_total": len(raw_dish_names),
        "vision_images_train": len(train_vision),
        "vision_images_val": len(val_vision),
        "vision_exact_before": round(before_exact, 4),
        "vision_exact_after": round(after_exact, 4),
        "vision_plain_exact_before": round(before_plain_exact, 4),
        "vision_plain_exact_after": round(after_plain_exact, 4),
        "vision_local_match_before": round(before_local, 4),
        "vision_local_match_after": round(after_local, 4),
        "synonym_rewrites": sum(synonym_counter.values()),
        "top_synonym_pairs": synonym_counter.most_common(40),
        "train_vision_local_match": _vision_hit_rates(
            [json.loads(s["messages"][2]["content"])["dishes"][0]["name"] for s in train_vision],
            matcher,
        ),
        "text_task_counts_train": dict(Counter(s["task"] for s in train_text)),
        "text_task_counts_val": dict(Counter(s["task"] for s in val_text)),
        "text_val_local_match": _describe_local_match_rate(val_text, matcher),
        "text_train_local_match": _describe_local_match_rate(train_text, matcher),
        "spoken_alias_pool_size": len(build_brand_spoken_candidates(matcher)),
        "prompt_sha256": prompt_meta,
        "photo_schema": photo_schema,
        "user_photos_count": len(user_photos),
        "user_train_unique_photos": user_train_unique_photos,
        "user_val_unique_photos": len(val_user),
        "user_train_samples": len(train_user),
        "user_val_samples": len(val_user),
        "user_ocr_eligible_train_photos": user_ocr_eligible_photos,
        "user_ocr_variant_samples": user_ocr_variant_samples,
        "user_oversample": user_oversample,
        "user_val_ratio": user_val_ratio,
        "user_ocr_aug_prob": user_ocr_aug_prob,
        "user_export_zips": user_zip_summaries,
    }

    manifest = {
        "dataset_version": 3 if photo_schema == "decoupled" else 2,
        "kind": "vision_text_db_aligned",
        "photo_schema": photo_schema,
        "seed": seed,
        "image_prefix": image_prefix,
        "user_photos_count": len(user_photos),
        "user_train_unique_photos": user_train_unique_photos,
        "user_train_samples": len(train_user),
        "user_val_samples": len(val_user),
        "splits": {
            "train": {
                "count": len(train),
                "vision": len(train_vision),
                "user": len(train_user),
                "text": len(train_text),
            },
            "val": {"count": len(val_all), "vision": len(val_vision), "text": len(val_text)},
            "val_user_file": {"count": len(val_user)},
            "val_vision": {"count": len(val_vision)},
            "val_text": {"count": len(val_text)},
            "val_user": {"count": len(val_user), "unique_photos": len(val_user)},
        },
        "excluded": {"flags": sorted(excl)},
        "prompt_sha256": prompt_meta,
        "files": files_meta,
        "report": report,
    }
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    (out_dir / "alignment_report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return manifest


def default_repo_root() -> Path:
    return Path(__file__).resolve().parents[2]


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    root = default_repo_root()
    wt_vision = root / ".claude" / "worktrees" / "eloquent-colden-19d5d3" / "build" / "cfn_vision_full"
    p = argparse.ArgumentParser(description="Build DB-aligned mixed vision+text dataset for food LoRA.")
    p.add_argument("--labels", type=Path, default=wt_vision / "out" / "vision_labels.auto.csv")
    p.add_argument("--images-dir", type=Path, default=wt_vision / "images")
    p.add_argument("--review-queue", type=Path, default=wt_vision / "out" / "review_queue.csv")
    p.add_argument("--ai-service", type=Path, default=root / "lib" / "core" / "services" / "ai_service.dart")
    p.add_argument("--seed-foods", type=Path, default=root / "assets" / "seed_foods.json")
    p.add_argument("--meal-combos", type=Path, default=root / "lib" / "core" / "data" / "meal_combos.dart")
    p.add_argument("--out-dir", type=Path, default=root / "build" / "food_lora_db_aligned")
    p.add_argument("--image-prefix", default="/content/vision_images")
    p.add_argument("--text-ratio-target", type=float, default=0.4)
    p.add_argument("--val-vision-ratio", type=float, default=0.08)
    p.add_argument("--val-text-ratio", type=float, default=0.1)
    p.add_argument("--seed", type=int, default=3407)
    p.add_argument("--exclude-flags", default=",".join(DEFAULT_EXCLUDE_FLAGS))
    p.add_argument(
        "--photo-schema",
        choices=list(PHOTO_SCHEMAS),
        default="decoupled",
        help="decoupled (default, route-1 localPhotoSystem + no nutrition) or legacy",
    )
    p.add_argument(
        "--user-export-zip",
        type=Path,
        action="append",
        default=[],
        dest="user_export_zip",
        help="App TrainingExportService ZIP path (repeatable)",
    )
    p.add_argument("--user-oversample", type=int, default=8)
    p.add_argument("--user-val-ratio", type=float, default=0.15)
    p.add_argument("--user-ocr-aug-prob", type=float, default=0.5)
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    manifest = build_db_aligned_dataset(
        labels_path=args.labels,
        images_dir=args.images_dir,
        review_queue_path=args.review_queue,
        ai_service_path=args.ai_service,
        seed_path=args.seed_foods,
        meal_combos_path=args.meal_combos,
        out_dir=args.out_dir,
        image_prefix=args.image_prefix,
        text_ratio_target=args.text_ratio_target,
        val_vision_ratio=args.val_vision_ratio,
        val_text_ratio=args.val_text_ratio,
        seed=args.seed,
        exclude_flags=tuple(f for f in args.exclude_flags.split(",") if f),
        photo_schema=args.photo_schema,
        user_export_zips=list(args.user_export_zip) if args.user_export_zip else None,
        user_oversample=args.user_oversample,
        user_val_ratio=args.user_val_ratio,
        user_ocr_aug_prob=args.user_ocr_aug_prob,
    )
    print(json.dumps(manifest["splits"], ensure_ascii=False))
    print(json.dumps(manifest["report"], ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
