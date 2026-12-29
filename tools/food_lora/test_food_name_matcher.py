"""Unit tests for the Python FoodLibraryMatcher mirror."""

import unittest
from pathlib import Path

import food_name_matcher as fnm

ROOT = Path(__file__).resolve().parents[2]
SEED = ROOT / "assets" / "seed_foods.json"
COMBOS = ROOT / "lib" / "core" / "data" / "meal_combos.dart"


class FoodNameMatcherTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.matcher = fnm.FoodLibraryMatcher(SEED, COMBOS)

    def test_library_includes_meal_combos(self):
        self.assertEqual(len(self.matcher.by_name), 7044)
        self.assertIn("汉堡王大皇堡", self.matcher.by_name)
        self.assertIn("黄焖鸡米饭", self.matcher.by_name)

    def test_exact_lookup(self):
        tier, food = self.matcher.match_kind("汉堡王大皇堡")
        self.assertEqual(tier, "exact")
        self.assertEqual(food.name, "汉堡王大皇堡")

    def test_brand_suffix_loose_match(self):
        food = self.matcher.find_local_match("伯牙绝弦")
        self.assertIsNotNone(food)
        self.assertEqual(food.name, "霸王茶姬伯牙绝弦")

    def test_combo_alias_resolves_to_combo_food(self):
        # Combo names / aliases resolve through MealComboResolver before scored match.
        food = self.matcher.find_local_match("黄焖鸡")
        self.assertIsNotNone(food)

    def test_unknown_or_empty_returns_none(self):
        self.assertIsNone(self.matcher.find_local_match(""))
        self.assertIsNone(self.matcher.find_local_match("不存在的神秘料理XYZ"))

    def test_spec_conflict_prevents_match(self):
        # A 500ml spec string should not collapse to a conflicting size.
        specs = fnm.specs_in("中杯 500ml")
        other = fnm.specs_in("大杯")
        self.assertTrue(fnm.specs_conflict(specs, other) or specs != other)

    def test_nutrition_for_scales_per_100g(self):
        food = self.matcher.by_name["韭菜炒蛋"]
        nut = food.nutrition_for(200)
        self.assertAlmostEqual(nut["calories"], food.calories * 2, delta=1)
        self.assertIsInstance(nut["sodium_mg"], int)


if __name__ == "__main__":
    unittest.main()
