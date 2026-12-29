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

    def _vision_sample(self) -> dict:
        dish = {
            "name": "番茄炒蛋",
            "category": "菜品",
            "grams": 200,
            "grams_range": [150, 250],
            "calories": 180,
            "calories_range": [140, 230],
            "protein_g": 10.5,
            "fat_g": 12.0,
            "carbs_g": 8.0,
            "sodium_mg": 600,
            "confidence": 0.8,
            "bbox": [0.1, 0.2, 0.5, 0.6],
            "portion_label": "1份",
            "units": [{"label": "份", "grams": 200}],
            "assumptions": ["按家常做法估算"],
        }
        answer = {"dishes": [dish], "note": "单人份", "image_quality": "good"}
        return {
            "id": "vision:test.jpg",
            "task": "vision",
            "food": "番茄炒蛋",
            "messages": [
                {"role": "system", "content": self.prompts["systemPrompt"]},
                {
                    "role": "user",
                    "content": [
                        {"type": "text", "text": "请分析这张食物照片"},
                        {"type": "image", "image": "C:/tmp/test.jpg"},
                    ],
                },
                {"role": "assistant", "content": bd.compact_json(answer)},
            ],
        }

    def _sample(self, task: str) -> dict:
        food = self.by_name["米饭"]
        if task == "profile":
            return bd.build_profile(food, self.prompts)
        if task == "estimate":
            return bd.build_estimate(food, self.prompts)[0]
        rng = bd.random.Random(11)
        if task == "describe":
            return bd.build_describe(food, self.foods, self.prompts, rng, variant=0)
        if task == "vision":
            return self._vision_sample()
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
            elif task == "vision":
                self.assertEqual(score["dish_name_match_rate"], 1.0)
                self.assertTrue(score["dish_names_ok"])
                self.assertTrue(score["dish_count_ok"])
                self.assertEqual(score["dish_category_ok"], 1.0)
                self.assertEqual(score["dish_grams_mae"], 0)
                self.assertEqual(score["dish_calories_ape"], 0)
                self.assertEqual(score["dish_calories_within_20"], 1.0)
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
        self.assertEqual(len(scores), 5)
        self.assertEqual(summary["overall"]["n"], 5)
        self.assertEqual(summary["overall"]["json_ok_rate"], 1.0)
        self.assertEqual(summary["by_task"]["profile"]["units_ok_rate"], 1.0)
        self.assertEqual(summary["by_task"]["describe"]["item_names_ok_rate"], 1.0)
        self.assertEqual(summary["by_task"]["vision"]["dish_name_match_rate"], 1.0)
        table = eu.to_markdown(summary)
        self.assertIn("| profile |", table)
        self.assertIn("| all |", table)

    def test_score_outputs_length_mismatch(self) -> None:
        with self.assertRaises(ValueError):
            eu.score_outputs([self._sample("profile")], [])

    def test_vision_wrong_calories_and_category(self) -> None:
        sample = self._vision_sample()
        answer = json.loads(sample["messages"][2]["content"])
        answer["dishes"][0]["calories"] = 270
        answer["dishes"][0]["category"] = "主食"
        score = eu.score_sample(sample, bd.compact_json(answer))
        self.assertTrue(score["schema_ok"])
        self.assertAlmostEqual(score["dish_calories_ape"], 0.5, places=2)
        self.assertEqual(score["dish_calories_within_20"], 0.0)
        self.assertEqual(score["dish_category_ok"], 0.0)
        self.assertEqual(score["dish_name_match_rate"], 1.0)

    def test_vision_renamed_and_extra_dishes(self) -> None:
        sample = self._vision_sample()
        answer = json.loads(sample["messages"][2]["content"])
        answer["dishes"][0]["name"] = "西红柿炒鸡蛋"
        score = eu.score_sample(sample, bd.compact_json(answer))
        self.assertEqual(score["dish_name_match_rate"], 0.0)
        self.assertEqual(score["dishes_missing"], 1)
        self.assertFalse(score["dish_names_ok"])
        self.assertTrue(score["dish_count_ok"])
        self.assertIsNone(score["dish_grams_mae"])

        answer = json.loads(sample["messages"][2]["content"])
        extra = dict(answer["dishes"][0], name="米饭", category="主食")
        answer["dishes"].append(extra)
        score = eu.score_sample(sample, bd.compact_json(answer))
        self.assertEqual(score["dishes_extra"], 1)
        self.assertFalse(score["dish_count_ok"])
        self.assertTrue(score["dish_names_ok"] is False)
        self.assertEqual(score["dish_name_match_rate"], 1.0)

    def test_vision_schema_optional_and_invalid_fields(self) -> None:
        sample = self._vision_sample()
        minimal = json.loads(sample["messages"][2]["content"])
        for key in ("bbox", "units", "grams_range", "calories_range", "portion_label"):
            minimal["dishes"][0].pop(key)
        self.assertTrue(eu.schema_ok(minimal, "vision"))

        bad_cases = [
            lambda a: a.__setitem__("dishes", []),
            lambda a: a["dishes"][0].__setitem__("category", "不存在的分类"),
            lambda a: a["dishes"][0].__setitem__("protein_g", -1),
            lambda a: a["dishes"][0].__setitem__("bbox", [0.1, 0.2, 0.0, 0.3]),
            lambda a: a["dishes"][0].__setitem__("bbox", [0.1, 0.2, 0.5]),
            lambda a: a["dishes"][0].__setitem__("grams_range", [300, 100]),
            lambda a: a["dishes"][0].__setitem__("confidence", 1.5),
            lambda a: a["dishes"][0].__setitem__("assumptions", "按家常做法"),
        ]
        for mutate in bad_cases:
            answer = json.loads(sample["messages"][2]["content"])
            mutate(answer)
            self.assertFalse(eu.schema_ok(answer, "vision"), answer)
        self.assertFalse(eu.schema_ok({"dishes": ["番茄炒蛋"]}, "vision"))

    def test_vision_markdown(self) -> None:
        samples = [self._vision_sample(), self._vision_sample()]
        scores, summary = eu.score_outputs(
            samples, [s["messages"][2]["content"] for s in samples]
        )
        self.assertEqual(len(scores), 2)
        table = eu.to_markdown(summary)
        self.assertIn("| vision |", table)
        self.assertIn("| all | 2 |", table)
        self.assertIn("dish name", table)
        self.assertIn("100.0%", table)
        self.assertEqual(summary["by_task"]["vision"]["dish_count_ok_rate"], 1.0)



class FakeMatcher:
    def __init__(self, names):
        self.names = set(names)

    def find_local_match(self, name):
        return object() if name in self.names else None


class DecoupledMetricsTests(unittest.TestCase):
    def _sample(self, dishes):
        return {
            "id": "v:dec",
            "task": "vision",
            "food": dishes[0]["name"] if dishes else "none",
            "messages": [
                {"role": "system", "content": "sys"},
                {"role": "user", "content": [{"type": "text", "text": "u"}, {"type": "image", "image": "x.jpg"}]},
                {"role": "assistant", "content": bd.compact_json({"dishes": dishes})},
            ],
        }

    def _dish(self, name, alts, unit, qty, grams):
        return {"name": name, "alternatives": alts, "unit": unit, "quantity": qty, "grams": grams, "confidence": 0.9}

    def test_decoupled_schema_validates_without_nutrition_and_allows_nonfood_note(self):
        gold = self._sample([self._dish("汉堡王大皇堡", ["大皇堡"], "个", 1, 280)])
        ans = {"dishes": [self._dish("汉堡王大皇堡", ["大皇堡"], "个", 1, 280)]}
        self.assertTrue(eu.schema_ok(ans, "vision"))
        self.assertTrue(eu.is_decoupled_sample(gold))

        # Non-food decoupled response allowed when note is present.
        nonfood_gold = self._sample([])
        nonfood_gold["messages"][2]["content"] = bd.compact_json({"dishes": [], "note": "未识别到食物"})
        nonfood_pred = '{"dishes":[],"note":"未识别到食物"}'
        sc = eu.score_sample(nonfood_gold, nonfood_pred)
        self.assertTrue(sc["schema_ok"])
        self.assertTrue(sc["schema_valid"])
        # Legacy empty dishes remains invalid (no regression).
        self.assertFalse(eu.schema_ok({"dishes": []}, "vision"))

        # Missing unit fails decoupled schema.
        bad = {"dishes": [dict(ans["dishes"][0], unit="")]}
        self.assertFalse(eu.schema_ok(bad, "vision"))

    def test_library_top1_top3_alternatives_unit_and_grams_mape(self):
        matcher = FakeMatcher({"汉堡王大皇堡", "大皇堡", "米饭"})
        gold = self._sample([
            self._dish("汉堡王大皇堡", ["大皇堡"], "个", 1, 200),
            self._dish("米饭", [], "碗", 1, 100),
        ])
        pred = {
            "dishes": [
                # Main name not in library, alternative "大皇堡" hits library; unit wrong; grams +10% (220 vs 200).
                self._dish("烤汉堡", ["大皇堡"], "碗", 1, 220),
                # Top1 exact hit in library; unit ok; grams -20% (80 vs 100).
                self._dish("米饭", [], "碗", 1, 80),
            ]
        }
        sc = eu.score_sample(gold, bd.compact_json(pred), matcher=matcher)
        self.assertAlmostEqual(sc["top1_library_hit"], 0.5)
        self.assertAlmostEqual(sc["top3_with_alts_hit"], 1.0)
        self.assertAlmostEqual(sc["unit_match"], 0.5)
        self.assertAlmostEqual(sc["grams_ape"], 0.15)
        # Decoupled gold must not report nutrition MAPE errors.
        self.assertIsNone(sc["dish_calories_ape"])

        _, summary = eu.score_outputs([gold], [bd.compact_json(pred)], matcher=matcher)
        vis_sum = summary["by_task"]["vision"]
        self.assertAlmostEqual(vis_sum["top1_library_match_rate"], 0.5)
        self.assertAlmostEqual(vis_sum["top3_with_alternatives_match_rate"], 1.0)
        self.assertAlmostEqual(vis_sum["unit_match_rate"], 0.5)
        self.assertAlmostEqual(vis_sum["grams_mape"], 0.15)
        self.assertAlmostEqual(vis_sum["schema_valid_rate"], 1.0)
        table = eu.to_markdown(summary)
        self.assertIn("lib top1", table)
        self.assertIn("50.0%", table)

    def test_fallback_without_matcher_uses_gold_names(self):
        gold = self._sample([self._dish("韭菜炒蛋", [], "份", 1, 200)])
        pred = {"dishes": [self._dish("韭菜炒蛋", [], "份", 1, 200)]}
        sc = eu.score_sample(gold, bd.compact_json(pred))
        self.assertEqual(sc["top1_library_hit"], 1.0)
        self.assertEqual(sc["top3_with_alts_hit"], 1.0)


if __name__ == "__main__":
    unittest.main()
