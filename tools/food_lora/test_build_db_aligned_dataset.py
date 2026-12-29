"""Unit tests for build_db_aligned_dataset.py."""

import csv
import hashlib
import json
import tempfile
import unittest
import zipfile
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



class LocalPhotoPromptDriftTests(unittest.TestCase):
    def test_local_photo_prompts_zero_drift_against_dart_source(self):
        dart = (ROOT / "lib" / "core" / "services" / "ai_prompts.dart").read_text(encoding="utf-8")
        lpp = bd.load_local_photo_prompts(AI_SERVICE)
        self.assertIn("不要输出营养热量数字", lpp.system)
        self.assertIn('"alternatives"', lpp.system)
        self.assertIn("绝对不要输出 calories", lpp.system)
        expected_sys = "\n".join([
            "你是食物识别助手，只输出一个 JSON 对象，不要 markdown，不要思考过程，不要输出营养热量数字。",
            "任务：认出图片里的食物或包装商品，给出最可能的菜名、备选菜名、家用单位和份量克重。",
            "输出格式：",
            '{"dishes":[{"name":"汉堡王大皇堡（天椒）","alternatives":["汉堡王大皇堡","汉堡王小皇堡"],"unit":"个","quantity":1,"grams":290,"confidence":0.85,"bbox":[0.1,0.15,0.5,0.6]}],"note":"可选说明"}',
            "要求：",
            "- name 用中文，优先给具体品牌/口味全称；若包装纸、餐盒或外包装印有品牌与品名，按「品牌+品名+口味」写（如「汉堡王大皇堡（天椒）」），不要拼成冗长重复名称。",
            "- alternatives 给最多 2 个相近备选菜名（用于本地食物库兜底匹配），没有把握的差异不要瞎编，可为空数组。",
            "- unit 用常见餐具/家用单位（碗、个、份、盘、杯、块、片、克 等），quantity 为对应的份数（如 1、0.5、2），grams 为这一份可食部分的估算克重（1–3000，按常识估算，不要一律 100g）。",
            "- confidence 在 0–1 之间；bbox 是该食物在图中的归一化区域 [x, y, 宽, 高]（0–1），不确定可省略。",
            '- 如果图片不是食物，返回 {"dishes":[],"note":"未识别到食物"}。',
            "- 绝对不要输出 calories、protein_g、fat_g、carbs_g、sodium_mg 字段，不要输出任何 JSON 以外的文字。",
        ])
        self.assertEqual(lpp.system, expected_sys)
        self.assertEqual(
            lpp.sha256_map()["localPhotoSystem"],
            hashlib.sha256(expected_sys.encode("utf-8")).hexdigest(),
        )
        self.assertIn(lpp.system, dart)
        base_expected = "请分析这张食物照片，认出最可能的食物或品牌商品名、最多 2 个备选名、家用单位与份量克重（不要算热量营养）。优先按整餐识别；盖饭、便当合并成一条。"
        self.assertEqual(lpp.base, base_expected)
        self.assertEqual(lpp.instruction(None), base_expected)
        self.assertEqual(lpp.instruction(""), base_expected)
        self.assertEqual(lpp.instruction("   "), base_expected)
        with_ocr = lpp.instruction("  WHOPPER 大皇堡 BURGER KING  ")
        self.assertEqual(
            with_ocr,
            base_expected + "\n画面/包装上识别到的文字：「WHOPPER 大皇堡 BURGER KING」，请优先结合这些文字确认品牌、商品名和口味（如包装印字比外观更可信）。",
        )
        hashes = lpp.sha256_map()
        self.assertEqual(hashes["localPhotoInstruction"], hashlib.sha256(base_expected.encode("utf-8")).hexdigest())
        self.assertEqual(len(hashes["localPhotoInstructionWithOcrTemplate"]), 64)

    def test_missing_local_prompt_fails_loudly(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "ai_service.dart"
            p.write_text("static const photoInstruction = 'x';", encoding="utf-8")
            with self.assertRaises(bd.DatasetError):
                bd.load_local_photo_prompts(p)


class DecoupledAndUserZipTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_decoupled_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)
        self.seed = self.tmp / "seed.json"
        self.combos = self.tmp / "combos.dart"
        seed_rows = [
            {"name": "汉堡王大皇堡（天椒）", "category": "主食", "calories": 260, "protein": 14, "fat": 15, "carbs": 20, "sodium": 400, "portionGrams": 270, "portionLabel": "1个", "units": [{"label": "个", "grams": 270}]},
            {"name": "汉堡王大皇堡", "category": "主食", "calories": 250, "protein": 14, "fat": 14, "carbs": 21, "sodium": 420, "portionGrams": 280, "portionLabel": "1个", "units": [{"label": "个", "grams": 280}]},
            {"name": "汉堡王小皇堡", "category": "主食", "calories": 220, "protein": 12, "fat": 12, "carbs": 24, "sodium": 380, "portionGrams": 200, "portionLabel": "1个", "units": [{"label": "个", "grams": 200}]},
            {"name": "肯德基香辣鸡腿堡", "category": "主食", "calories": 250, "protein": 13, "fat": 14, "carbs": 22, "sodium": 450, "portionGrams": 200, "portionLabel": "1个", "units": [{"label": "个", "grams": 200}]},
            {"name": "韭菜炒蛋", "category": "菜品", "calories": 130, "protein": 8, "fat": 8, "carbs": 3, "sodium": 300, "portionGrams": 180, "portionLabel": "1份", "units": [{"label": "份", "grams": 180}]},
            {"name": "西红柿炒鸡蛋", "category": "菜品", "calories": 120, "protein": 7, "fat": 7, "carbs": 4, "sodium": 280, "portionGrams": 180, "portionLabel": "1份", "units": [{"label": "份", "grams": 180}]},
            {"name": "米饭", "category": "主食", "calories": 116, "protein": 2.6, "fat": 0.3, "carbs": 25.9, "sodium": 4, "portionGrams": 150, "portionLabel": "1碗", "units": [{"label": "碗", "grams": 150}]},
        ]
        self.seed.write_text(json.dumps(seed_rows, ensure_ascii=False), encoding="utf-8")
        self.combos.write_text("const List<MealCombo> kMealCombos = [];\n", encoding="utf-8")

        self.labels = self.tmp / "labels.csv"
        self.images = self.tmp / "images"
        self.images.mkdir()
        fieldnames = list(bvd.REQUIRED_COLUMNS)
        rows = []
        for i, name in enumerate(["韭菜炒鸡蛋", "韭菜炒蛋", "韭菜炒鸡蛋", "韭菜炒鸡蛋"]):
            rel = f"img_{i}.jpg"
            (self.images / rel).write_bytes(f"fake-{i}".encode())
            rows.append({
                "image": rel, "dish_name": name, "category": "菜品", "grams": 200,
                "calories": 300, "protein_g": 10, "fat_g": 10, "carbs_g": 5, "sodium_mg": 300,
            })
        with self.labels.open("w", encoding="utf-8", newline="") as f:
            w = csv.DictWriter(f, fieldnames=fieldnames)
            w.writeheader()
            w.writerows(rows)

        self.zip_path = self.tmp / "qingka-training-export-20261229_120000.zip"
        manifest = {"app": "qingka", "format_version": 1, "record_count": 20, "photo_count": 20}
        records = []
        with zipfile.ZipFile(self.zip_path, "w") as zf:
            zf.writestr("manifest.json", json.dumps(manifest))
            for i in range(20):
                rel = f"photos/photo_{i:04d}_abc{i:04d}.jpg"
                zf.writestr(rel, f"real-user-photo-bytes-{i}".encode())
                if i % 4 == 0:
                    items = [
                        {"name": "汉堡王大皇堡（天椒）", "food_id": None, "grams": 290, "unit": "个", "unit_amount": 1, "unit_grams": 290, "calories": 750},
                        {"name": "米饭", "food_id": 1, "grams": 150, "unit": "碗", "unit_amount": 1, "unit_grams": 150},
                    ]
                elif i % 4 == 1:
                    items = [{"name": f"外婆家秘制红烧肉炖土豆胡萝卜盖浇饭{i}", "food_id": None, "grams": 350 + i, "unit": "份", "unit_amount": 1, "unit_grams": 350 + i}]
                elif i % 4 == 2:
                    items = [{"name": f"家常小炒{i}", "food_id": 99, "grams": 180, "unit": "克", "unit_amount": 180, "unit_grams": 1}]
                else:
                    items = [{"name": "霸王茶姬伯牙绝弦大杯鲜奶茶", "food_id": None, "grams": 500, "unit": "杯", "unit_amount": 1.5, "unit_grams": 350}]
                records.append({"photo": rel, "meal_type": "lunch", "date": "2026-12-29T12:00:00", "items": items})
            zf.writestr("records.jsonl", "\n".join(json.dumps(r, ensure_ascii=False) for r in records) + "\n")

    def test_decoupled_schema_for_public_and_user_with_val_isolation(self):
        out = self.tmp / "out_decoupled"
        manifest = bdba.build_db_aligned_dataset(
            labels_path=self.labels,
            images_dir=self.images,
            review_queue_path=None,
            ai_service_path=AI_SERVICE,
            seed_path=self.seed,
            meal_combos_path=self.combos,
            out_dir=out,
            image_prefix="/content/vision_images",
            val_vision_ratio=0.25,
            text_ratio_target=0.0,
            seed=7,
            photo_schema="decoupled",
            user_export_zips=[self.zip_path],
            user_oversample=4,
            user_val_ratio=0.2,
            user_ocr_aug_prob=0.7,
        )
        lpp = bd.load_local_photo_prompts(AI_SERVICE)
        train = [json.loads(l) for l in (out / "train.jsonl").read_text(encoding="utf-8").splitlines()]
        val_user = [json.loads(l) for l in (out / "val_user.jsonl").read_text(encoding="utf-8").splitlines()]
        val_all = [json.loads(l) for l in (out / "val.jsonl").read_text(encoding="utf-8").splitlines()]
        val_vis = [json.loads(l) for l in (out / "val_vision.jsonl").read_text(encoding="utf-8").splitlines()]

        self.assertEqual(manifest["photo_schema"], "decoupled")
        self.assertEqual(manifest["user_photos_count"], 20)
        self.assertEqual(manifest["user_val_samples"], 4)
        self.assertEqual(manifest["files"]["val_user"]["path"], "val_user.jsonl")
        report = json.loads((out / "alignment_report.json").read_text(encoding="utf-8"))
        self.assertEqual(report["user_val_samples"], 4)
        self.assertEqual(report["photo_schema"], "decoupled")
        self.assertGreater(report["user_ocr_variant_samples"], 0)

        for s in val_user:
            bdba.validate_decoupled_sample(s)
            self.assertEqual(s["messages"][0]["content"], lpp.system)
            self.assertEqual(s["messages"][1]["content"][0]["text"], lpp.instruction(None))

        user_train = [s for s in train if str(s["id"]).startswith("user:")]
        self.assertGreaterEqual(len(user_train), 16 * 5)
        ocr_train = [s for s in user_train if "画面/包装上识别到的文字：" in s["messages"][1]["content"][0]["text"]]
        plain_train = [s for s in user_train if s["messages"][1]["content"][0]["text"] == lpp.instruction(None)]
        self.assertTrue(ocr_train, "expected OCR augmented copies")
        self.assertTrue(plain_train, "expected plain non-OCR copies preserved")
        for s in user_train:
            bdba.validate_decoupled_sample(s)
            for d in json.loads(s["messages"][2]["content"])["dishes"]:
                for k in ("calories", "protein_g", "fat_g", "carbs_g", "sodium_mg"):
                    self.assertNotIn(k, d)
                for alt in d["alternatives"]:
                    self.assertNotEqual(alt, d["name"])

        val_imgs = {s["messages"][1]["content"][1]["image"] for s in val_user}
        train_imgs = {s["messages"][1]["content"][1]["image"] for s in train}
        self.assertFalse(val_imgs & train_imgs)
        self.assertFalse(val_imgs & {s["messages"][1]["content"][1]["image"] for s in val_all if isinstance(s["messages"][1]["content"], list)})
        self.assertFalse(val_imgs & {s["messages"][1]["content"][1]["image"] for s in val_vis})

        self.assertTrue(any(d["unit"] == "克" and abs(d["quantity"] - d["grams"]) < 0.01 for s in user_train for d in json.loads(s["messages"][2]["content"])["dishes"]))
        self.assertTrue(any(d["unit"] == "杯" and d["quantity"] == 1.5 for s in user_train for d in json.loads(s["messages"][2]["content"])["dishes"]))

        pub_vis = [s for s in train + val_vis if not str(s["id"]).startswith("user:") and s["task"] == "vision"]
        self.assertTrue(pub_vis)
        for s in pub_vis:
            bdba.validate_decoupled_sample(s)
            self.assertEqual(s["messages"][0]["content"], lpp.system)
            self.assertEqual(s["messages"][1]["content"][0]["text"], lpp.instruction(None))

        extracted = list((out / "user_photos").glob("*.jpg"))
        self.assertEqual(len(extracted), 20)

    def test_user_only_decoupled_build_without_labels_file(self):
        out = self.tmp / "out_user_only"
        manifest = bdba.build_db_aligned_dataset(
            labels_path=self.tmp / "nonexistent.csv",
            images_dir=self.images,
            review_queue_path=None,
            ai_service_path=AI_SERVICE,
            seed_path=self.seed,
            meal_combos_path=self.combos,
            out_dir=out,
            image_prefix="/content/vision_images",
            seed=11,
            photo_schema="decoupled",
            user_export_zips=[self.zip_path],
            user_oversample=3,
            user_val_ratio=0.15,
        )
        self.assertEqual(manifest["user_photos_count"], 20)
        self.assertEqual(manifest["user_val_samples"], 3)
        self.assertEqual(manifest["splits"]["train"]["vision"], 0)
        self.assertGreater(manifest["user_train_samples"], 0)

    def test_zip_slip_rejected(self):
        from food_name_matcher import FoodLibraryMatcher
        evil_zip = self.tmp / "evil.zip"
        with zipfile.ZipFile(evil_zip, "w") as zf:
            zf.writestr("../outside.jpg", b"evil")
            zf.writestr("records.jsonl", json.dumps({"photo": "../outside.jpg", "items": [{"name": "米饭", "grams": 100}]}) + "\n")
        with self.assertRaises(Exception):
            bdba.load_user_export_records(
                user_export_zips=[evil_zip],
                images_out_dir=self.tmp / "evil_out",
                image_prefix="/content/vision_images",
                matcher=FoodLibraryMatcher(self.seed, self.combos),
            )
        self.assertFalse((self.tmp / "outside.jpg").exists())

    def test_alternatives_stay_related_and_no_brand_pollution(self):
        from food_name_matcher import FoodLibraryMatcher
        matcher = FoodLibraryMatcher(self.seed, self.combos)
        alts = bdba.related_library_alternatives("汉堡王大皇堡（天椒）", matcher, limit=2)
        self.assertTrue(alts)
        self.assertTrue(any("皇堡" in a for a in alts))
        self.assertNotIn("汉堡王大皇堡（天椒）", alts)
        plain_alts = bdba.related_library_alternatives("韭菜炒蛋", matcher, limit=2)
        self.assertFalse(any("汉堡" in a or "肯德基" in a for a in plain_alts))

    def test_alternatives_never_inherit_brand_from_loose_local_match(self):
        from food_name_matcher import FoodLibraryMatcher
        seed_path = self.tmp / "seed_brands.json"
        rows = [
            {"name": "海底捞玉米段", "category": "蔬菜", "calories": 100, "protein": 3, "fat": 1, "carbs": 20, "sodium": 50, "portionGrams": 80, "portionLabel": "1份", "units": [{"label": "份", "grams": 80}], "source": "chain"},
            {"name": "海底捞土豆粉", "category": "主食", "calories": 110, "protein": 2, "fat": 1, "carbs": 24, "sodium": 100, "portionGrams": 150, "portionLabel": "1份", "units": [{"label": "份", "grams": 150}], "source": "chain"},
            {"name": "海底捞手工面", "category": "主食", "calories": 120, "protein": 4, "fat": 1, "carbs": 25, "sodium": 90, "portionGrams": 150, "portionLabel": "1份", "units": [{"label": "份", "grams": 150}], "source": "chain"},
            {"name": "玉米（煮）", "category": "蔬菜", "calories": 105, "protein": 3, "fat": 1, "carbs": 22, "sodium": 5, "portionGrams": 150, "portionLabel": "1根", "units": [{"label": "根", "grams": 150}], "source": "curated"},
        ]
        seed_path.write_text(json.dumps(rows, ensure_ascii=False), encoding="utf-8")
        m = FoodLibraryMatcher(seed_path, self.combos)
        # Loose match binds 水煮玉米段 -> 海底捞玉米段, but gold brand-free dish must not emit 海底捞* alts.
        alts = bdba.related_library_alternatives("水煮玉米段", m, limit=2)
        self.assertFalse(any("海底捞" in a for a in alts), alts)

    def test_needs_ocr_clue_only_for_packaging_or_brand_not_long_plain_dishes(self):
        self.assertFalse(bdba.needs_ocr_clue("番茄炒蛋配青椒炒肉盖饭便当"))
        self.assertFalse(bdba.needs_ocr_clue("卤鸡腿花生包菜盖饭"))
        self.assertTrue(bdba.needs_ocr_clue("肯德基黄金鸡块"))
        self.assertTrue(bdba.needs_ocr_clue("汉堡王酷黑巧心派"))
        self.assertTrue(bdba.needs_ocr_clue("三品王酸菜牛肉粉"))
        self.assertTrue(bdba.needs_ocr_clue("袋装每日坚果包装"))

    def test_text_ratio_target_includes_oversampled_user_rows(self):
        out = self.tmp / "out_ratio"
        manifest = bdba.build_db_aligned_dataset(
            labels_path=self.tmp / "nonexistent.csv",
            images_dir=self.images,
            review_queue_path=None,
            ai_service_path=AI_SERVICE,
            seed_path=self.seed,
            meal_combos_path=self.combos,
            out_dir=out,
            image_prefix="/content/vision_images",
            seed=5,
            photo_schema="decoupled",
            user_export_zips=[self.zip_path],
            user_oversample=10,
            user_val_ratio=0.2,
            user_ocr_aug_prob=0.0,
            text_ratio_target=0.35,
        )
        n_user = manifest["user_train_samples"]
        n_text = manifest["splits"]["train"]["text"]
        self.assertGreater(n_user, 0)
        self.assertAlmostEqual(n_text / (n_text + n_user), 0.35, delta=0.02)


if __name__ == "__main__":
    unittest.main()
