"""Unit tests for build_db_aligned_dataset.py."""

import csv
import json
import tempfile
import unittest
from pathlib import Path

import build_dataset as bd
import build_db_aligned_dataset as bdba
import build_vision_dataset as bvd
from food_name_matcher import FoodLibraryMatcher, extract_brand

ROOT = Path(__file__).resolve().parents[2]
AI_SERVICE = ROOT / "lib" / "core" / "services" / "ai_service.dart"


class BuildDbAlignedDatasetTest(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_db_aligned_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)
        self.labels = self.tmp / "labels.csv"
        self.images = self.tmp / "images"
        self.images.mkdir(parents=True)
        self.review = self.tmp / "review.csv"
        self.seed = self.tmp / "seed_foods.json"
        self.combos = self.tmp / "meal_combos.dart"

        seed_rows = [
            {
                "name": "韭菜炒蛋",
                "category": "菜品",
                "calories": 130,
                "protein": 8,
                "fat": 8,
                "carbs": 3,
                "sodium": 300,
                "portion_grams": 180,
                "portion_label": "1份",
                "units": [{"label": "份", "grams": 180}],
            },
            {
                "name": "木耳",
                "category": "蔬菜",
                "calories": 265,
                "protein": 1.5,
                "fat": 0.2,
                "carbs": 6,
                "sodium": 40,
                "portion_grams": 100,
                "portion_label": "100克",
                "units": [{"label": "份", "grams": 100}],
            },
            {
                "name": "汉堡王大皇堡",
                "category": "主食",
                "calories": 260,
                "protein": 12,
                "fat": 14,
                "carbs": 22,
                "sodium": 450,
                "portion_grams": 270,
                "portion_label": "1个",
                "units": [{"label": "个", "grams": 270}],
            },
            {
                "name": "霸王茶姬伯牙绝弦",
                "category": "饮品",
                "calories": 35,
                "protein": 0.8,
                "fat": 0.5,
                "carbs": 5,
                "sodium": 10,
                "portion_grams": 500,
                "portion_label": "1杯",
                "units": [{"label": "杯", "grams": 500}],
            },
        ]
        self.seed.write_text(json.dumps(seed_rows, ensure_ascii=False), encoding="utf-8")
        self.combos.write_text("const List<MealCombo> kMealCombos = [];\n", encoding="utf-8")

        fieldnames = list(bvd.REQUIRED_COLUMNS) + ["grams_min", "grams_max", "calories_min", "calories_max", "assumptions", "image_quality"]
        rows = []
        for idx, dish_name in enumerate(["韭菜炒鸡蛋", "凉拌木耳", "韭菜炒鸡蛋", "未知野菜"]):
            rel = f"{idx:03d}/img_{idx}.jpg"
            p = self.images / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(b"fake-jpg")
            rows.append(
                {
                    "image": rel,
                    "dish_name": dish_name,
                    "category": "菜品",
                    "grams": 200,
                    "calories": 300,
                    "protein_g": 10,
                    "fat_g": 20,
                    "carbs_g": 5,
                    "sodium_mg": 500,
                    "grams_min": 150,
                    "grams_max": 260,
                    "calories_min": 240,
                    "calories_max": 360,
                    "assumptions": "按家常估算|按盘子大小估算",
                    "image_quality": "good",
                }
            )
        # One non-food image that must be excluded via review flags.
        bad = self.images / "999" / "bad.jpg"
        bad.parent.mkdir(parents=True, exist_ok=True)
        bad.write_bytes(b"bad")
        rows.append({**rows[0], "image": "999/bad.jpg", "dish_name": "盘子"})

        with self.labels.open("w", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(rows)
        with self.review.open("w", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=["image", "flags"])
            writer.writeheader()
            writer.writerow({"image": "999/bad.jpg", "flags": "non_food"})

        self.out = self.tmp / "out"

    def test_build_produces_aligned_mixed_dataset(self):
        manifest = bdba.build_db_aligned_dataset(
            labels_path=self.labels,
            images_dir=self.images,
            review_queue_path=self.review,
            ai_service_path=AI_SERVICE,
            seed_path=self.seed,
            meal_combos_path=self.combos,
            out_dir=self.out,
            image_prefix="/content/vision_images",
            val_vision_ratio=0.25,
            val_text_ratio=0.2,
            text_ratio_target=0.4,
            seed=1,
            check_images=True,
        )
        for name in ("train.jsonl", "val.jsonl", "val_vision.jsonl", "val_text.jsonl", "manifest.json", "alignment_report.json"):
            self.assertTrue((self.out / name).is_file(), name)

        prompts = bd.load_prompts(AI_SERVICE)
        photo_instruction = bd.load_photo_instruction(AI_SERVICE)
        matcher = FoodLibraryMatcher(self.seed, self.combos)

        train_vis = [json.loads(l) for l in (self.out / "train.jsonl").read_text(encoding="utf-8").splitlines() if l.strip()]
        val_vis = [json.loads(l) for l in (self.out / "val_vision.jsonl").read_text(encoding="utf-8").splitlines() if l.strip()]
        val_text = [json.loads(l) for l in (self.out / "val_text.jsonl").read_text(encoding="utf-8").splitlines() if l.strip()]
        all_vis = train_vis + val_vis

        # Vision samples: prompt aligned, image prefix set, canonical names + nutrition.
        vis_samples = [s for s in all_vis if s["task"] == "vision"]
        self.assertEqual(len(vis_samples), 4)  # non_food image excluded
        for s in vis_samples:
            self.assertEqual(s["messages"][0]["content"], prompts["systemPrompt"])
            self.assertEqual(s["messages"][1]["content"][0]["text"], photo_instruction)
            img_path = s["messages"][1]["content"][1]["image"]
            self.assertTrue(img_path.startswith("/content/vision_images/"), img_path)
            for d in json.loads(s["messages"][2]["content"])["dishes"]:
                self.assertNotEqual(d["name"], "盘子")
                if d["name"] in matcher.by_name:
                    tier, matched = matcher.match_kind(d["name"])
                    self.assertEqual(tier, "exact")
                    self.assertEqual(matched.name, d["name"])
            for raw in json.loads(s["messages"][2]["content"])["dishes"]:
                self.assertIn("assumptions", raw)
                for a in raw["assumptions"]:
                    self.assertNotIn("对齐食物库", a)

        # Text samples: describe items keep spoken wording in the user message
        # and resolve via find_local_match to a library row.
        text_samples = [s for s in train_vis if s["task"] != "vision"] + val_text
        self.assertTrue(any(s["task"] == "describe" for s in train_vis + text_samples))
        for s in val_text:
            user = s["messages"][1]["content"]
            answer = json.loads(s["messages"][2]["content"])
            for it in answer.get("items", []):
                self.assertIn(it["name"], user)
                self.assertIsNotNone(matcher.find_local_match(it["name"]))
            self.assertEqual(s["messages"][0]["content"], prompts["describePrompt"])

        # Report fields exist.
        report = manifest["report"]
        self.assertGreater(report["vision_exact_after"], report["vision_exact_before"])

    def test_synonym_never_maps_to_brand_row(self):
        # Enforce invariant statically for every VISION_SYNONYMS target.
        matcher = FoodLibraryMatcher(ROOT / "assets" / "seed_foods.json", ROOT / "lib" / "core" / "data" / "meal_combos.dart")
        for src, dst in bdba.VISION_SYNONYMS.items():
            self.assertIn(dst, matcher.by_name, f"{src}->{dst} missing in library")
            if extract_brand(src) is None:
                self.assertIsNone(extract_brand(dst), f"{src}->{dst} introduces a brand")


if __name__ == "__main__":
    unittest.main()
