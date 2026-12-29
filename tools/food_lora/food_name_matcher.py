#!/usr/bin/env python3
"""Pure-Python mirror of QingKa's local food-library name matching.

Ports the exact lookup chain used by the app so dataset builders can measure
and enforce local-library hit rates without Flutter or SQLite:

1. ``findFoodByName`` (trimmed exact name)
2. ``MealComboResolver.resolve`` (``MealComboLibrary.byName`` -> seeded food row)
3. ``FoodNameMatcher.matchLibrary`` (exact -> loose brand suffix -> scored pool)

Sources and regexes mirror ``lib/core/services/food_name_matcher.dart``,
``lib/core/data/meal_combos.dart``, ``lib/core/db/app_database.dart`` and
``lib/core/services/meal_combo_service.dart``. Standard library only.
"""

from __future__ import annotations

import json
import math
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

BUNDLED_SOURCES = ("curated", "cnf", "chain", "estimate")

BRAND_ALIASES: dict[str, list[str]] = {
    "汉堡王": ["汉堡王", "burgerking", "burger king"],
    "麦当劳": ["麦当劳", "mcdonalds", "mcdonald's", "mcdonald", "金拱门"],
    "肯德基": ["肯德基", "kfc"],
    "星巴克": ["星巴克", "starbucks"],
    "瑞幸": ["瑞幸", "luckin"],
    "喜茶": ["喜茶", "heytea"],
    "奈雪": ["奈雪", "奈雪的茶"],
    "霸王茶姬": ["霸王茶姬", "chagee"],
    "蜜雪冰城": ["蜜雪冰城", "mixue"],
    "必胜客": ["必胜客", "pizzahut"],
    "达美乐": ["达美乐", "dominos", "domino's"],
    "萨莉亚": ["萨莉亚", "saizeriya"],
    "德克士": ["德克士", "dicos"],
    "华莱士": ["华莱士", "wallace"],
    "塔斯汀": ["塔斯汀", "tastien"],
    "赛百味": ["赛百味", "subway"],
    "海底捞": ["海底捞", "haidilao"],
    "呷哺呷哺": ["呷哺呷哺", "呷哺"],
    "杨国福": ["杨国福"],
    "张亮": ["张亮"],
    "吉野家": ["吉野家", "yoshinoya"],
    "食其家": ["食其家", "sukiya"],
    "和府捞面": ["和府捞面"],
    "味千拉面": ["味千拉面", "味千"],
    "永和大王": ["永和大王"],
    "山姆": ["山姆", "sam's"],
    "盒马": ["盒马"],
    "开市客": ["开市客", "costco"],
    "库迪": ["库迪", "cotti"],
    "茶百道": ["茶百道"],
    "书亦烧仙草": ["书亦烧仙草", "书亦"],
    "古茗": ["古茗"],
    "沪上阿姨": ["沪上阿姨"],
    "正新鸡排": ["正新鸡排"],
    "好利来": ["好利来"],
    "鲜芋仙": ["鲜芋仙"],
    "尊宝比萨": ["尊宝比萨"],
    "棒约翰": ["棒约翰", "papajohns"],
    "奥乐齐": ["奥乐齐", "aldi"],
    "dq": ["dq"],
    "tims": ["tims", "tims咖啡"],
    "coco": ["coco", "都可"],
    "一点点": ["一点点"],
}

NOISE_WORDS = ("口味", "风味", "味道", "同款", "经典款", "招牌款", "新品")

MODIFIER_SYNONYM_GROUPS: tuple[tuple[str, ...], ...] = (
    ("天椒", "辣味", "香辣", "麻辣", "特辣", "微辣", "火辣", "辣味堡", "辣"),
    ("芝士", "干酪", "起司"),
    ("烟熏", "烟熏味"),
    ("培根",),
    ("番茄", "西红柿"),
    ("欧姆蛋",),
)

GENERIC_WORDS = (
    "中国汉堡", "汉堡包", "汉堡", "米饭", "盖饭", "炒饭", "套餐", "拌饭",
    "面条", "汤面", "拌面", "拉面", "米线", "粥", "饮品", "饮料", "奶茶",
    "咖啡", "小吃", "零食", "甜品", "蛋糕", "面包", "鸡肉", "牛肉", "猪肉",
    "蔬菜", "沙拉", "餐", "份", "汤",
)

COMPOUND_SPEC_TOKENS = (
    "超大杯", "大杯", "中杯", "小杯", "超大", "特大", "双层", "三层",
    "四层", "单层", "迷你", "大份", "中份", "小份",
)

_SIZE_GROUP = ("超大", "特大", "大", "中", "小", "迷你")
_CUP_GROUP = ("超大杯", "大杯", "中杯", "小杯")
_LAYER_GROUP = ("单层", "双层", "三层", "四层")
_PORTION_GROUP = ("大份", "中份", "小份")

_NORMALIZE_RE = re.compile(r"[\s·•,，.。()（）/\\-]")
_BRACKET_RE = re.compile(r"[（(]([^）)]*)[）)]")
_DIGITS_RE = re.compile(r"\d+(?:\.\d+)?(?:ml|l|g|kg|寸|块|只|个)?")
_WHITESPACE_RE = re.compile(r"\s+")


def normalize(value: str) -> str:
    """`MealComboLibrary.normalize` (lowercase, strip spaces/punctuation)."""
    return _NORMALIZE_RE.sub("", (value or "").strip().lower())


def _compact(value: str) -> str:
    return normalize(value)


def _build_brand_lookup() -> tuple[dict[str, str], list[str]]:
    lookup: dict[str, str] = {}
    for brand, aliases in BRAND_ALIASES.items():
        for alias in aliases:
            lookup[_compact(alias)] = brand
    sorted_keys = sorted(lookup.keys(), key=len, reverse=True)
    return lookup, sorted_keys


_BRAND_LOOKUP, _BRAND_ALIASES_SORTED = _build_brand_lookup()
_NOISE_COMPACT = tuple(_compact(w) for w in NOISE_WORDS)
_MODIFIER_GROUPS_COMPACT = tuple(
    tuple(_compact(w) for w in group) for group in MODIFIER_SYNONYM_GROUPS
)
_GENERIC_SORTED = sorted((_compact(w) for w in GENERIC_WORDS), key=len, reverse=True)


def split_brackets(raw: str) -> tuple[str, list[str]]:
    brackets: list[str] = []
    pieces: list[str] = []
    last = 0
    for match in _BRACKET_RE.finditer(raw):
        pieces.append(raw[last : match.start()])
        inside = raw[match.start() + 1 : match.end() - 1].strip()
        if inside:
            brackets.append(inside)
        last = match.end()
    pieces.append(raw[last:])
    return "".join(pieces), brackets


def extract_brand(text: str) -> str | None:
    compact = _compact(text)
    for alias in _BRAND_ALIASES_SORTED:
        if alias and alias in compact:
            return _BRAND_LOOKUP[alias]
    return None


def strip_brand(text: str) -> str:
    out = _compact(text)
    for alias in _BRAND_ALIASES_SORTED:
        if alias and out.startswith(alias):
            return out[len(alias) :]
    return out


def modifiers_in(text: str) -> set[str]:
    compact = _compact(text)
    result: set[str] = set()
    for i, group in enumerate(_MODIFIER_GROUPS_COMPACT):
        if any(word in compact for word in group):
            result.add(f"m{i}")
    return result


def specs_in(text: str) -> set[str]:
    compact = _compact(text)
    found = {token for token in COMPOUND_SPEC_TOKENS if token in compact}
    has_cup = any(s.endswith("杯") for s in found)
    if not has_cup and "超大" not in found and "特大" not in found:
        for token in ("大", "中", "小"):
            if token in compact:
                found.add(token)
    return found


def _has_any(values: set[str], tokens: Iterable[str]) -> bool:
    return any(t in values for t in tokens)


def _bare_size_of_cup(s: set[str]) -> str | None:
    if "超大杯" in s:
        return "超大"
    if "大杯" in s:
        return "大"
    if "中杯" in s:
        return "中"
    if "小杯" in s:
        return "小"
    return None


def _bare_size_of_cup_list(s: set[str]) -> list[str]:
    bare = _bare_size_of_cup(s)
    if bare is None:
        return []
    return ["超大", "特大"] if bare == "超大" else [bare]


def specs_conflict(a: set[str], b: set[str]) -> bool:
    def disjoint(group: tuple[str, ...]) -> bool:
        return (
            _has_any(a, group)
            and _has_any(b, group)
            and len(a.intersection(b)) == 0
        )

    if disjoint(_SIZE_GROUP) or disjoint(_CUP_GROUP):
        return True
    if _has_any(a, _CUP_GROUP) and _has_any(b, _SIZE_GROUP):
        a_bare = _bare_size_of_cup(a)
        if a_bare is not None and _has_any(b, [a_bare]):
            return False
        if not _has_any(b, _bare_size_of_cup_list(a)):
            return True
    if _has_any(b, _CUP_GROUP) and _has_any(a, _SIZE_GROUP):
        if not _has_any(a, _bare_size_of_cup_list(b)):
            return True
    if disjoint(_LAYER_GROUP) or disjoint(_PORTION_GROUP):
        return True
    return False


def clean_comparison_text(text: str) -> str:
    compact = _compact(text)
    compact = _DIGITS_RE.sub("", compact)
    for noise in _NOISE_COMPACT:
        compact = compact.replace(noise, "")
    return compact


def strip_generic(value: str) -> str:
    out = value
    changed = True
    while changed and out:
        changed = False
        for word in _GENERIC_SORTED:
            if not word:
                continue
            if out.startswith(word) and len(out) > len(word):
                out = out[len(word) :]
                changed = True
                break
            if out.endswith(word) and len(out) > len(word):
                out = out[: -len(word)]
                changed = True
                break
    return out


def identity_text(sub: str) -> str:
    identity = strip_generic(_compact(sub))
    for group in _MODIFIER_GROUPS_COMPACT:
        for word in group:
            if word:
                identity = identity.replace(word, "")
    for token in COMPOUND_SPEC_TOKENS:
        identity = identity.replace(token, "")
    return identity


def shared_distinctive_core(a: str, b: str) -> str | None:
    if not a or not b:
        return None
    best = 0
    best_end_a = 0
    prev = [0] * (len(b) + 1)
    dp = [0] * (len(b) + 1)
    for i in range(1, len(a) + 1):
        ai = a[i - 1]
        for j in range(1, len(b) + 1):
            if ai == b[j - 1]:
                dp[j] = prev[j - 1] + 1
                if dp[j] > best:
                    best = dp[j]
                    best_end_a = i
            else:
                dp[j] = 0
        prev, dp = dp, [0] * (len(b) + 1)
    if best < 2:
        return None
    sub = a[best_end_a - best : best_end_a]
    return sub if len(identity_text(sub)) >= 3 else None


def bigrams(value: str) -> list[str]:
    if len(value) < 2:
        return [value] if value else []
    return [value[i : i + 2] for i in range(len(value) - 1)]


def dice_similarity(a: str, b: str) -> float:
    if not a or not b:
        return 0.0
    if a == b:
        return 1.0
    grams_a = bigrams(a)
    pool = list(bigrams(b))
    overlap = 0
    for gram in grams_a:
        if gram in pool:
            overlap += 1
            pool.remove(gram)
    return 2.0 * overlap / (len(grams_a) + len(bigrams(b)))


def all_modifiers(raw: str) -> set[str]:
    base, brackets = split_brackets(raw)
    result = modifiers_in(base)
    for b in brackets:
        result |= modifiers_in(b)
    return result


def all_specs(raw: str) -> set[str]:
    base, brackets = split_brackets(raw)
    result = specs_in(base)
    for b in brackets:
        result |= specs_in(b)
    return result


@dataclass(frozen=True)
class LibraryFood:
    name: str
    category: str
    calories: float  # per 100g
    protein: float
    fat: float
    carbs: float
    sodium: float
    portion_grams: float
    portion_label: str
    units: tuple[dict[str, Any], ...] = field(default_factory=tuple)
    source: str = "curated"
    is_custom: bool = False

    @property
    def is_bundled(self) -> bool:
        return (not self.is_custom) and self.source in BUNDLED_SOURCES

    def nutrition_for(self, grams: float) -> dict[str, int | float]:
        factor = grams / 100.0
        return {
            "calories": max(1, int(math.floor(self.calories * factor + 0.5))),
            "protein_g": _num_or_int(self.protein * factor, 1),
            "fat_g": _num_or_int(self.fat * factor, 1),
            "carbs_g": _num_or_int(self.carbs * factor, 1),
            "sodium_mg": max(0, int(math.floor(self.sodium * factor + 0.5))),
        }


def _num_or_int(value: float, digits: int = 1) -> int | float:
    rounded = round(float(value), digits)
    if abs(rounded - round(rounded)) < 1e-9:
        return int(round(rounded))
    return rounded


@dataclass(frozen=True)
class ComboEntry:
    name: str
    aliases: tuple[str, ...]
    mains: tuple[str, ...]
    keywords: tuple[str, ...]

    @property
    def exact_terms(self) -> tuple[str, ...]:
        return tuple(normalize(t) for t in (self.name, *self.aliases))


def load_combo_entries(path: Path | None) -> list[ComboEntry]:
    """Parse ``meal_combos.dart`` MealCombo literal headers (stdlib regex)."""
    if path is None or not path.is_file():
        return []
    source = path.read_text(encoding="utf-8")
    entries: list[ComboEntry] = []
    for block in re.finditer(
        r"MealCombo\(\s*name:\s*'(?P<name>[^']+)'(?P<tail>.*?)(?=\n  \),\n|\Z)",
        source,
        re.DOTALL,
    ):
        name = block.group("name")
        tail = block.group("tail")

        def _str_list(field_name: str) -> tuple[str, ...]:
            m = re.search(rf"{field_name}:\s*\[(.*?)\]", tail, re.DOTALL)
            if not m:
                return ()
            return tuple(re.findall(r"'([^']+)'", m.group(1)))

        entries.append(
            ComboEntry(
                name=name,
                aliases=_str_list("aliases"),
                mains=_str_list("mains"),
                keywords=_str_list("keywords"),
            )
        )
    return entries


class FoodLibraryMatcher:
    """In-memory library matching `AppDatabase.seedIfNeeded()` + lookup rules."""

    def __init__(
        self,
        seed_foods_path: Path,
        meal_combos_path: Path | None = None,
    ) -> None:
        raw = json.loads(seed_foods_path.read_text(encoding="utf-8"))
        self.foods: list[LibraryFood] = []
        self.by_name: dict[str, LibraryFood] = {}
        for item in raw:
            food = LibraryFood(
                name=str(item["name"]).strip(),
                category=str(item.get("category") or "菜品"),
                calories=float(item.get("calories") or 0),
                protein=float(item.get("protein") or 0),
                fat=float(item.get("fat") or 0),
                carbs=float(item.get("carbs") or 0),
                sodium=float(item.get("sodium") or 0),
                portion_grams=float(item.get("portionGrams") or 100),
                portion_label=str(item.get("portionLabel") or ""),
                units=tuple(item.get("units") or ()),
                source=str(item.get("source") or "curated"),
            )
            self.foods.append(food)
            self.by_name.setdefault(food.name, food)
        # `seedIfNeeded` inserts mealCombos with source='estimate' and
        # default units [{'label':'份','grams':portionGrams}] unless the name
        # already exists in seed_foods.json.
        self.combos = load_combo_entries(meal_combos_path)
        for block in re.finditer(
            r"MealCombo\(\s*name:\s*'([^']+)'(.*?)(?=\n  \),\n|\Z)",
            meal_combos_path.read_text(encoding="utf-8")
            if meal_combos_path and meal_combos_path.is_file()
            else "",
            re.DOTALL,
        ):
            name = block.group(1)
            if name in self.by_name:
                continue
            tail = block.group(2)
            nums = {
                k: float(re.search(rf"{k}:\s*([\d.]+)", tail).group(1))
                for k in ("portionGrams", "calories", "proteinG", "fatG", "carbsG", "sodiumMg")
                if re.search(rf"{k}:\s*([\d.]+)", tail)
            }
            pg = nums.get("portionGrams", 100.0)
            factor = 100.0 / pg if pg else 1.0
            combo_food = LibraryFood(
                name=name,
                category="套餐",
                calories=nums.get("calories", 0.0) * factor,
                protein=nums.get("proteinG", 0.0) * factor,
                fat=nums.get("fatG", 0.0) * factor,
                carbs=nums.get("carbsG", 0.0) * factor,
                sodium=nums.get("sodiumMg", 0.0) * factor,
                portion_grams=pg,
                portion_label=f"{int(pg + 0.5)}g",
                units=({"label": "份", "grams": pg},),
                source="estimate",
            )
            self.foods.append(combo_food)
            self.by_name[name] = combo_food

        self.bundled: list[LibraryFood] = [f for f in self.foods if f.is_bundled]
        # Precompute per-combo normalized terms for MealComboLibrary.byName.
        self._combo_exact_terms: list[tuple[ComboEntry, list[str]]] = [
            (c, list(c.exact_terms)) for c in self.combos
        ]

    # -- AppDatabase primitives -------------------------------------------

    def find_food_by_name(self, name: str) -> LibraryFood | None:
        return self.by_name.get((name or "").strip())

    def find_food_by_name_loose(self, name: str) -> LibraryFood | None:
        exact = self.find_food_by_name(name)
        if exact is not None:
            return exact
        raw_query = _WHITESPACE_RE.sub("", (name or "").strip())
        if len(raw_query) < 2:
            return None
        query = raw_query.lower()
        best_plain: LibraryFood | None = None
        best_sized: LibraryFood | None = None

        def preferred(candidate: LibraryFood, current: LibraryFood) -> bool:
            if len(candidate.name) != len(current.name):
                return len(candidate.name) < len(current.name)
            return candidate.name < current.name

        # SQL `LIKE '%rawQuery%'` is case-insensitive for ASCII in SQLite.
        needle = raw_query.lower()
        for food in self.foods:
            if not food.is_bundled or needle not in food.name.lower():
                continue
            full_name = food.name
            if full_name.lower() == query:
                return food
            paren = full_name.find("（")
            base = full_name[:paren] if paren >= 0 else full_name
            if len(base) <= len(query) or not base.lower().endswith(query):
                continue
            if paren < 0:
                if best_plain is None or preferred(food, best_plain):
                    best_plain = food
            elif best_sized is None or preferred(food, best_sized):
                best_sized = food
        return best_plain or best_sized

    # -- MealComboLibrary -------------------------------------------------

    def combo_exact(self, query: str) -> ComboEntry | None:
        q = normalize(query)
        if not q:
            return None
        for entry, exact_terms in self._combo_exact_terms:
            if q in exact_terms:
                return entry
        return None

    def combo_by_name(self, query: str) -> ComboEntry | None:
        q = normalize(query)
        if not q:
            return None
        direct = self.combo_exact(q)
        if direct is not None:
            return direct
        if len(q) < 3:
            return None
        for entry, exact_terms in self._combo_exact_terms:
            for value in exact_terms:
                if q in value or value in q:
                    return entry
        return None

    def resolve_combo(self, query: str) -> LibraryFood | None:
        combo = self.combo_by_name(query)
        if combo is None:
            return None
        return self.find_food_by_name(combo.name)

    # -- FoodNameMatcher --------------------------------------------------

    def score_candidate(
        self,
        query: str,
        candidate: LibraryFood,
        brand_hint: str | None = None,
    ) -> float | None:
        if not candidate.is_bundled:
            return None
        split_q_base, split_q_brackets = split_brackets(query)
        split_c_base, split_c_brackets = split_brackets(candidate.name)

        hint_brand = extract_brand(brand_hint) if brand_hint else None
        query_brand = extract_brand(query) or hint_brand
        cand_brand = extract_brand(split_c_base)
        if query_brand and cand_brand and query_brand != cand_brand:
            return None

        q_specs = all_specs(query)
        c_specs = all_specs(candidate.name)
        if specs_conflict(q_specs, c_specs):
            return None

        q_mods = all_modifiers(query)
        c_mods = all_modifiers(candidate.name)

        q_clean = clean_comparison_text(strip_brand(split_q_base))
        c_clean = clean_comparison_text(strip_brand(split_c_base))
        c_bracket_text = "".join(split_c_brackets)

        exact_core = q_clean == c_clean or q_clean == clean_comparison_text(
            c_clean + c_bracket_text if c_bracket_text else c_clean
        )
        shorter_len = min(len(q_clean), len(c_clean))
        longer_len = max(len(q_clean), len(c_clean))
        contains_core = (
            shorter_len >= 3
            and shorter_len * 2 >= longer_len
            and (q_clean in c_clean or c_clean in q_clean)
            and len(identity_text(q_clean if q_clean in c_clean else c_clean)) >= 3
        )
        shared_core = shared_distinctive_core(q_clean, c_clean)

        if not (exact_core or contains_core or shared_core is not None):
            return None

        score = 0.0
        if exact_core:
            score += 100.0
        elif contains_core:
            shorter = q_clean if len(q_clean) <= len(c_clean) else c_clean
            longer = q_clean if len(q_clean) >= len(c_clean) else c_clean
            if not shorter:
                return None
            score += 70.0 + 16.0 * (len(shorter) / len(longer))
        else:
            ratio = dice_similarity(q_clean, c_clean)
            if ratio < 0.5:
                return None
            score += 38.0 + 30.0 * ratio

        shared_mods = len(q_mods & c_mods)
        extra_cand_mods = len(c_mods - q_mods)
        missing_query_mods = len(q_mods - c_mods)
        score += shared_mods * 28
        score -= extra_cand_mods * 4
        score -= missing_query_mods * 18
        if q_mods and not c_mods:
            score -= 16

        if query_brand and cand_brand and query_brand == cand_brand:
            score += 22
        elif cand_brand and not query_brand:
            score += 2

        cand_has_brackets = bool(split_c_brackets)
        q_has_brackets = bool(split_q_brackets)
        if not cand_has_brackets:
            if not q_mods:
                score += 12
        elif not q_has_brackets and not q_mods:
            score -= 4

        extra_chars = len(c_clean) - len(q_clean)
        if extra_chars > 0:
            score -= extra_chars * 2.5
        return score

    def _candidate_pool(self, query: str, limit: int = 600) -> list[LibraryFood]:
        normalized = _compact(strip_brand(query))
        tokens: list[str] = []
        seen: set[str] = set()
        # Dart builds a Set<String> in insertion order: len 4 down to 2.
        for length in (4, 3, 2):
            for i in range(len(normalized) - length + 1):
                token = normalized[i : i + length]
                if strip_generic(token) or length >= 3:
                    if token not in seen:
                        seen.add(token)
                        tokens.append(token)
        if not tokens:
            tokens.append(normalized)
        valid = [t.strip() for t in tokens if len(t.strip()) >= 2][:120]
        if not valid:
            return []
        out: list[LibraryFood] = []
        for food in self.bundled:
            if any(t in food.name for t in valid):
                out.append(food)
                if len(out) >= limit:
                    break
        return out

    def match_library(
        self, query: str, brand_hint: str | None = None
    ) -> LibraryFood | None:
        trimmed = (query or "").strip()
        if len(trimmed) < 2:
            return None
        exact = self.find_food_by_name(trimmed)
        if exact is not None:
            return exact

        loose = self.find_food_by_name_loose(trimmed)
        if loose is not None:
            hint_brand = extract_brand(brand_hint) if brand_hint else None
            query_brand = extract_brand(trimmed) or hint_brand
            loose_brand = extract_brand(loose.name)
            if (
                query_brand is None
                or loose_brand is None
                or loose_brand == query_brand
            ):
                return loose

        scored: list[tuple[LibraryFood, float]] = []
        for candidate in self._candidate_pool(trimmed):
            s = self.score_candidate(trimmed, candidate, brand_hint=brand_hint)
            if s is not None:
                scored.append((candidate, s))
        if not scored:
            return None
        scored.sort(key=lambda item: (-item[1], len(item[0].name)))
        best_score = scored[0][1]
        if best_score < 72:
            return None
        top = [f for f, s in scored if s >= best_score - 0.01]
        if len(top) == 1:
            return top[0]
        top_first = top[0]
        all_same = all(
            all_modifiers(f.name) == all_modifiers(top_first.name)
            and all_specs(f.name) == all_specs(top_first.name)
            for f in top
        )
        return top[0] if all_same else None

    def find_local_match(
        self, name: str, brand_hint: str | None = None
    ) -> LibraryFood | None:
        """`FoodLibraryService.findLocalMatch` used by photo & describe."""
        query = (name or "").strip()
        if not query:
            return None
        exact = self.find_food_by_name(query)
        if exact is not None:
            return exact
        combo_food = self.resolve_combo(query)
        if combo_food is not None:
            return combo_food
        return self.match_library(query, brand_hint=brand_hint)

    def match_kind(self, query: str, brand_hint: str | None = None) -> tuple[str, LibraryFood | None]:
        """Return `(tier, food)` where tier is exact/combo/loose/matcher/none."""
        q = (query or "").strip()
        if self.find_food_by_name(q):
            return "exact", self.find_food_by_name(q)
        if self.resolve_combo(q):
            return "combo", self.resolve_combo(q)
        m = self.match_library(q, brand_hint=brand_hint)
        if m is not None:
            loose = self.find_food_by_name_loose(q)
            if loose is not None and loose.name == m.name:
                return "loose", m
            return "matcher", m
        return "none", None


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[2]
    matcher = FoodLibraryMatcher(
        root / "assets" / "seed_foods.json",
        root / "lib" / "core" / "data" / "meal_combos.dart",
    )
    import sys

    for arg in sys.argv[1:]:
        tier, hit = matcher.match_kind(arg)
        print(f"{arg} -> [{tier}] {hit.name if hit else None}")
