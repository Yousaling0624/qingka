#!/usr/bin/env python3
"""Tests for eval_utils.py (run: python -m unittest discover -s tools/food_lora)."""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402
import eval_utils as eu  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
SEED_FOODS = REPO_ROOT / "assets" / "seed_foods.json"
AI_SERVICE = REPO_ROOT / "lib" / "core" / "services" / "ai_service.dart"


class ParsingTests(unittest.TestCase):
    def test_decode_matches_app_behaviour(self) -> None:
        self.assertEqual(eu.decode_json_object('{"a":1}'), {"a": 1})
        # Prose around a JSON object is accepted, like AiService.decodeJsonObject.
        self.assertEqual(eu.decode_json_object('结果如下：{"a":1} 完毕'), {"a": 1})
        self.assertEqual(eu.decode_json_object('```json\n{"a":1}\n```'), {"a": 1})
        self.assertIsNone(eu.decode_json_object("没有 JSON"))
        self.assertIsNone(eu.decode_json_object("[1,2]"))
        self.assertIsNone(eu.decode_json_object("{broken"))

    def test_strict_json_rejects_fences_and_prose(self) -> None:
        self.assertTrue(eu.is_strict_json('{"a":1}'))
        self.assertFalse(eu.is_strict_json('```json\n{"a":1}\n```'))
        self.assertFalse(eu.is_strict_json('好的：{"a":1}'))


class SampleScoringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        prompts = bd.load_prompts(AI_SERVICE)
        foods, _ = bd.load_foods(SEED_FOODS)
        cls.by_name = {food.name: food for food in foods}
        cls.prompts = prompts
        cls.foods = foods

    def _sample(self, task: str) -> dict:
        food = self.by_name["米饭"]
        if task == "profile":
            return bd.build_profile(food, self.prompts)
        if task == "estimate":
            return bd.build_estimate(food, self.prompts)[0]
        rng = bd.random.Random(11)
        if task == "describe":
            return bd.build_describe(food, self.foods, self.prompts, rng, variant=0)
        return bd.build_followup(food, self.foods, self.by_name, self.prompts, rng, "change")

    def test_perfect_answer_scores_full_marks(self) -> None:
        for task in eu.TASKS:
            sample = self._sample(task)
            gold = sample["messages"][2]["content"]
            score = eu.score_sample(sample, gold)
            self.assertTrue(score["strict_json"], task)
            self.assertTrue(score["json_ok"], task)
            self.assertTrue(score["schema_ok"], task)
            self.assertEqual(score.get("grams_abs_err", 0), 0, task)
            self.assertEqual(score.get("calories_ape", 0), 0, task)
            if task in ("profile", "estimate"):
                self.assertTrue(score["name_ok"], task)
                self.assertTrue(score["category_ok"], task)
                if task == "profile":
                    self.assertTrue(score["units_ok"], task)
                    self.assertTrue(score["portion_label_ok"], task)
            else:
                self.assertTrue(score["item_names_ok"], task)
                self.assertTrue(score["item_count_ok"], task)
                self.assertTrue(score["meal_type_ok"], task)
                self.assertTrue(score["reply_ok"], task)

    def test_fenced_json_parses_but_is_not_strict(self) -> None:
        sample = self._sample("estimate")
        gold = sample["messages"][2]["content"]
        score = eu.score_sample(sample, f"```json\n{gold}\n```")
        self.assertTrue(score["json_ok"])
        self.assertFalse(score["strict_json"])
        self.assertEqual(score["calories_ape"], 0)

    def test_wrong_calories_reports_error(self) -> None:
        sample = self._sample("estimate")
        answer = json.loads(sample["messages"][2]["content"])
        answer["calories"] = round(answer["calories"] * 1.5)
        score = eu.score_sample(sample, bd.compact_json(answer))
        self.assertAlmostEqual(score["calories_ape"], 0.5, places=2)
        self.assertFalse(score["calories_within_20"])

    def test_missing_item_in_describe(self) -> None:
        sample = self._sample("describe")
        answer = json.loads(sample["messages"][2]["content"])
        answer["items"] = []
        score = eu.score_sample(sample, bd.compact_json(answer))
        self.assertFalse(score["item_names_ok"])
        self.assertFalse(score["item_count_ok"])
        self.assertEqual(score["items_missing"], 1)

    def test_garbage_output(self) -> None:
        sample = self._sample("profile")
        score = eu.score_sample(sample, "抱歉，我无法回答")
        self.assertFalse(score["json_ok"])
        self.assertFalse(score["strict_json"])
        self.assertFalse(score["schema_ok"])

    def test_schema_rejects_negative_and_out_of_range(self) -> None:
        sample = self._sample("estimate")
        answer = json.loads(sample["messages"][2]["content"])
        answer["grams"] = 0
        self.assertFalse(eu.schema_ok(answer, "estimate"))
        answer = json.loads(sample["messages"][2]["content"])
        answer["category"] = "不存在的分类"
        self.assertFalse(eu.schema_ok(answer, "estimate"))

    def test_aggregate_and_markdown(self) -> None:
        samples = [self._sample(task) for task in eu.TASKS]
        outputs = [sample["messages"][2]["content"] for sample in samples]
        scores, summary = eu.score_outputs(samples, outputs)
        self.assertEqual(len(scores), 4)
        self.assertEqual(summary["overall"]["n"], 4)
        self.assertEqual(summary["overall"]["json_ok_rate"], 1.0)
        self.assertEqual(summary["by_task"]["profile"]["units_ok_rate"], 1.0)
        self.assertEqual(summary["by_task"]["describe"]["item_names_ok_rate"], 1.0)
        table = eu.to_markdown(summary)
        self.assertIn("| profile |", table)
        self.assertIn("| all |", table)

    def test_score_outputs_length_mismatch(self) -> None:
        with self.assertRaises(ValueError):
            eu.score_outputs([self._sample("profile")], [])


if __name__ == "__main__":
    unittest.main()
