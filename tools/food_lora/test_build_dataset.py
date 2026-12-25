#!/usr/bin/env python3
"""Tests for build_dataset.py (run: python -m unittest discover -s tools/food_lora)."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
SEED_FOODS = REPO_ROOT / "assets" / "seed_foods.json"
AI_SERVICE = REPO_ROOT / "lib" / "core" / "services" / "ai_service.dart"


class PromptTests(unittest.TestCase):
    def test_prompts_extracted_from_ai_service(self) -> None:
        prompts = bd.load_prompts(AI_SERVICE)
        self.assertEqual(set(prompts), set(bd.REQUIRED_PROMPTS))
        for key, value in prompts.items():
            self.assertIn("只输出一个 JSON 对象", value, key)
            self.assertNotIn("'''", value)

    def test_missing_prompt_fails_loudly(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "ai_service.dart"
            path.write_text("static const _profilePrompt = '''x''';", encoding="utf-8")
            with self.assertRaises(bd.DatasetError):
                bd.load_prompts(path)


class NumericTests(unittest.TestCase):
    def test_number_keeps_integral_values_as_int(self) -> None:
        self.assertIsInstance(bd.number(150.0), int)
        self.assertEqual(bd.number(6.25, 2), 6.25)
        self.assertEqual(bd.number(2.25, 1), 2.2)

    def test_round_half_up(self) -> None:
        self.assertEqual(bd.round_half_up(12.5), 13)
        self.assertEqual(bd.round_half_up(12.49), 12)


class FoodFixture(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.foods, cls.skipped = bd.load_foods(SEED_FOODS)
        cls.by_name = {food.name: food for food in cls.foods}

    def test_seed_counts(self) -> None:
        raw = json.loads(SEED_FOODS.read_text(encoding="utf-8"))
        expected_skipped = {
            item["name"]
            for item in raw
            if bd._finite(item.get("calories")) <= 0
        }
        self.assertGreater(len(raw), 0)
        self.assertEqual(len(self.foods) + len(self.skipped), len(raw))
        self.assertEqual(set(self.skipped), expected_skipped)
        for name in ("无糖可乐", "盐", "苏打水（无糖）", "气泡水"):
            self.assertIn(name, self.skipped)

    def test_profile_uses_first_unit_as_serving(self) -> None:
        # 全麦面包: 50 g = 2 片, first unit is 25 g per 片.
        answer = bd.profile_answer(self.by_name["全麦面包"])
        self.assertEqual(answer["grams"], 25)
        self.assertEqual(answer["portion_label"], "1片")
        self.assertEqual(answer["units"], [{"label": "片", "grams": 25}])
        self.assertEqual(answer["units"][0]["grams"], answer["grams"])
        self.assertGreater(answer["calories"], 0)

    def test_profile_without_units_uses_portion_grams(self) -> None:
        answer = bd.profile_answer(self.by_name["小米"])
        self.assertEqual(answer["units"], [])
        self.assertEqual(answer["grams"], 100)
        self.assertEqual(answer["portion_label"], "100g")

    def test_estimate_nutrition_is_for_requested_portion(self) -> None:
        food = self.by_name["米饭"]
        answer = bd.estimate_answer(food, 300)
        self.assertEqual(answer["grams"], 300)
        self.assertEqual(answer["calories"], bd.round_half_up(food.calories * 3))
        self.assertAlmostEqual(answer["carbs_g"], food.carbs * 3, delta=0.11)

    def test_describe_item_half_portion(self) -> None:
        food = self.by_name["米饭"]
        unit = bd.Unit("碗", 150)
        item = bd.describe_item(food, 0.5, unit)
        self.assertEqual(item["grams"], 75)
        self.assertEqual(item["quantity"], 0.5)
        self.assertEqual(item["unit"], "碗")
        self.assertEqual(item["calories"], bd.round_half_up(food.calories * 0.75))

    def test_unit_for_falls_back(self) -> None:
        food = self.by_name["米饭"]
        self.assertEqual(bd.unit_for(food, "碗").grams, food.units[0].grams)
        self.assertEqual(bd.unit_for(food, "不存在"), food.first_unit)


class ValidationTests(unittest.TestCase):
    def setUp(self) -> None:
        prompts = bd.load_prompts(AI_SERVICE)
        foods, _ = bd.load_foods(SEED_FOODS)
        by_name = {food.name: food for food in foods}
        rng = bd.random.Random(7)
        self.samples = [
            bd.build_profile(by_name["米饭"], prompts),
            *bd.build_estimate(by_name["米饭"], prompts),
            bd.build_describe(by_name["米饭"], foods, prompts, rng, variant=0),
            bd.build_describe(by_name["米饭"], foods, prompts, rng, variant=1),
            *[
                bd.build_followup(by_name["米饭"], foods, by_name, prompts, rng, kind)
                for kind in bd.FOLLOWUP_KINDS
            ],
        ]

    def test_generated_samples_are_valid(self) -> None:
        for sample in self.samples:
            bd.validate_sample(sample)

    def test_rejects_zero_calories(self) -> None:
        sample = json.loads(json.dumps(self.samples[0]))
        answer = json.loads(sample["messages"][2]["content"])
        answer["calories"] = 0
        sample["messages"][2]["content"] = bd.compact_json(answer)
        with self.assertRaises(bd.DatasetError):
            bd.validate_sample(sample)

    def test_rejects_mismatched_profile_units(self) -> None:
        sample = json.loads(json.dumps(self.samples[0]))
        answer = json.loads(sample["messages"][2]["content"])
        answer["grams"] += 10
        sample["messages"][2]["content"] = bd.compact_json(answer)
        with self.assertRaises(bd.DatasetError):
            bd.validate_sample(sample)

    def test_rejects_renamed_dish_in_describe(self) -> None:
        sample = json.loads(json.dumps(self.samples[3]))
        answer = json.loads(sample["messages"][2]["content"])
        answer["items"][0]["name"] = "完全不同的菜"
        sample["messages"][2]["content"] = bd.compact_json(answer)
        with self.assertRaises(bd.DatasetError):
            bd.validate_sample(sample)

    def test_followup_kinds_cover_expected_behaviour(self) -> None:
        followups = [s for s in self.samples if s["task"] == "followup"]
        self.assertEqual(len(followups), len(bd.FOLLOWUP_KINDS))
        for sample in followups:
            answer = json.loads(sample["messages"][2]["content"])
            self.assertTrue(answer["reply"])
            self.assertIsInstance(answer["items"], list)

    def test_nofood_keeps_draft_items(self) -> None:
        sample = next(
            s
            for s in self.samples
            if s["task"] == "followup"
            and json.loads(s["messages"][2]["content"])["reply"] == bd.FOLLOWUP_NO_FOOD_REPLY
        )
        answer = json.loads(sample["messages"][2]["content"])
        draft_text = sample["messages"][1]["content"].split("\n", 1)[0].split("：", 1)[1]
        draft = json.loads(draft_text)
        self.assertEqual(
            [item["name"] for item in answer["items"]],
            [entry["name"] for entry in draft],
        )
        self.assertEqual(
            [(item["quantity"], item["unit"], item["grams"]) for item in answer["items"]],
            [(entry["quantity"], entry["unit"], entry["grams"]) for entry in draft],
        )


class EndToEndTests(unittest.TestCase):
    def _build(self, out_dir: Path) -> dict:
        return bd.build_dataset(
            seed_path=SEED_FOODS,
            ai_service_path=AI_SERVICE,
            out_dir=out_dir,
            val_ratio=0.1,
            unseen_food_ratio=0.05,
            seed=20261225,
        )

    def test_build_is_deterministic_and_leak_free(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            first = Path(tmp) / "a"
            second = Path(tmp) / "b"
            manifest = self._build(first)
            again = self._build(second)

            for name in ("train.jsonl", "val.jsonl", "val_unseen_foods.jsonl", "manifest.json"):
                self.assertEqual(
                    (first / name).read_bytes(), (second / name).read_bytes(), name
                )
            self.assertEqual(manifest, again)

            splits = manifest["splits"]
            foods, _ = bd.load_foods(SEED_FOODS)
            expected_used = len(foods) - len(manifest["unseen_foods"])
            self.assertEqual(
                splits["train"]["count"] + splits["val"]["count"],
                6 * expected_used,
            )
            self.assertEqual(splits["val_unseen_foods"]["count"], 6 * len(manifest["unseen_foods"]))
            self.assertTrue(all(task in splits["val"]["by_task"] for task in ("profile", "estimate", "describe", "followup")))

            unseen = set(manifest["unseen_foods"])
            train = [json.loads(line) for line in (first / "train.jsonl").read_text(encoding="utf-8").splitlines()]
            val = [json.loads(line) for line in (first / "val.jsonl").read_text(encoding="utf-8").splitlines()]
            unseen_rows = [
                json.loads(line)
                for line in (first / "val_unseen_foods.jsonl").read_text(encoding="utf-8").splitlines()
            ]
            self.assertFalse({row["food"] for row in train} & unseen)
            self.assertFalse({row["id"] for row in train} & {row["id"] for row in val})
            self.assertTrue({row["food"] for row in unseen_rows} <= unseen)
            self.assertEqual(len({row["id"] for row in train + val + unseen_rows}), len(train) + len(val) + len(unseen_rows))
            for row in train + val + unseen_rows:
                bd.validate_sample(row)

    def test_bad_ratio_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(bd.DatasetError):
                bd.build_dataset(
                    seed_path=SEED_FOODS,
                    ai_service_path=AI_SERVICE,
                    out_dir=Path(tmp),
                    val_ratio=1.5,
                    unseen_food_ratio=0.05,
                    seed=1,
                )


if __name__ == "__main__":
    unittest.main()
