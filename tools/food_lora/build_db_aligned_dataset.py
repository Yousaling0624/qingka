#!/usr/bin/env python3
"""Build a database-aligned vision + text LoRA dataset for QingKa.

The phone loads an external language-only GGUF LoRA on the quantized 2B base,
so one adapter must serve both photo recognition and free-text meal logging:
* system/user prompts come verbatim from ``ai_prompts.dart`` (``system`` +
  ``photoInstruction`` for vision, ``describe`` / ``profile`` / ``estimate`` for text);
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
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402
import build_vision_dataset as bvd  # noqa: E402
from food_name_matcher import FoodLibraryMatcher, LibraryFood, extract_brand  # noqa: E402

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

BRACKET_RE = __import__("re").compile(r"[（(][^）)]*[）)]")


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


def build_db_aligned_dataset(
    *,
    labels_path: Path,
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
) -> dict[str, Any]:
    prompts = bd.load_prompts(ai_service_path)
    photo_instruction = bd.load_photo_instruction(ai_service_path)
    matcher = FoodLibraryMatcher(seed_path, meal_combos_path)

    review_flags = (
        bvd.load_review_flags(review_queue_path)
        if review_queue_path is not None and review_queue_path.is_file()
        else {}
    )
    excl = {f.strip() for f in exclude_flags if f and f.strip()}

    groups: dict[str, list[dict[str, str]]] = {}
    with labels_path.open("r", encoding="utf-8-sig", newline="") as handle:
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
    rng.shuffle(vision_samples)
    val_vis_n = max(1, int(round(len(vision_samples) * val_vision_ratio)))
    val_vision = sorted(vision_samples[:val_vis_n], key=lambda s: s["id"])
    train_vision = sorted(vision_samples[val_vis_n:], key=lambda s: s["id"])

    # Text samples (~text_ratio_target share of the combined training set).
    target_text = int(round(len(train_vision) * text_ratio_target / (1.0 - text_ratio_target)))
    all_text = generate_text_samples(
        prompts=prompts,
        matcher=matcher,
        target_text_count=target_text,
        rng=rng,
    )
    rng.shuffle(all_text)
    val_text_n = max(1, int(round(len(all_text) * val_text_ratio)))
    val_text = sorted(all_text[:val_text_n], key=lambda s: s["id"])
    train_text = sorted(all_text[val_text_n:], key=lambda s: s["id"])

    train = train_vision + train_text
    rng.shuffle(train)
    val_all = val_vision + val_text
    rng.shuffle(val_all)

    out_dir.mkdir(parents=True, exist_ok=True)
    outputs = {
        "train": (train, "train.jsonl"),
        "val_vision": (val_vision, "val_vision.jsonl"),
        "val_text": (val_text, "val_text.jsonl"),
        "val": (val_all, "val.jsonl"),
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
    }

    manifest = {
        "dataset_version": 2,
        "kind": "vision_text_db_aligned",
        "seed": seed,
        "image_prefix": image_prefix,
        "splits": {
            "train": {
                "count": len(train),
                "vision": len(train_vision),
                "text": len(train_text),
            },
            "val": {"count": len(val_all), "vision": len(val_vision), "text": len(val_text)},
            "val_vision": {"count": len(val_vision)},
            "val_text": {"count": len(val_text)},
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
    )
    print(json.dumps(manifest["splits"], ensure_ascii=False))
    print(json.dumps(manifest["report"], ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
