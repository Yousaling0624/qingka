#!/usr/bin/env python3
"""Tests for auto_label.py (run: python -m unittest discover -s tools/food_lora)."""

from __future__ import annotations

import base64
import csv
import io
import json
import sys
import tempfile
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import auto_label as al  # noqa: E402
import build_dataset as bd  # noqa: E402
import build_vision_dataset as bvd  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
AI_SERVICE = REPO_ROOT / "lib" / "core" / "services" / "ai_service.dart"
SEED_FOODS = REPO_ROOT / "assets" / "seed_foods.json"


def dish(
    name: str = "宫保鸡丁",
    *,
    grams=250,
    calories=500,
    protein=37.5,
    fat=30.0,
    carbs=20.0,
    sodium=1750,
    category: str = "菜品",
    confidence: float = 0.8,
    assumptions=None,
    **extra,
) -> dict:
    payload = {
        "name": name,
        "category": category,
        "grams": grams,
        "calories": calories,
        "protein_g": protein,
        "fat_g": fat,
        "carbs_g": carbs,
        "sodium_mg": sodium,
        "confidence": confidence,
        "assumptions": list(assumptions) if assumptions is not None else ["按餐馆做法估算"],
    }
    payload.update(extra)
    return payload


def gongbao(grams, calories, *, name: str = "宫保鸡丁", **extra) -> dict:
    """A 宫保鸡丁 dish whose seed-backed nutrition matches 500 kcal at 250 g."""

    return dish(
        name,
        grams=grams,
        calories=calories,
        grams_range=[200, 280],
        calories_range=[400, 540],
        units=[{"label": "份", "grams": 250}],
        portion_label="1份",
        **extra,
    )


def tom_yum(grams, calories, protein, fat, carbs, sodium, **extra) -> dict:
    return dish(
        "泰式冬阴功",
        grams=grams,
        calories=calories,
        protein=protein,
        fat=fat,
        carbs=carbs,
        sodium=sodium,
        assumptions=["按餐馆做法估算"],
        **extra,
    )


class FakeResponse:
    def __init__(self, payload: dict):
        self._body = json.dumps(payload, ensure_ascii=False).encode("utf-8")

    def read(self) -> bytes:
        return self._body

    def __enter__(self) -> "FakeResponse":
        return self

    def __exit__(self, *args) -> bool:
        return False


class AutoLabelUnitTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.prompts = bd.load_prompts(AI_SERVICE)
        cls.foods, _skipped = bd.load_foods(SEED_FOODS)
        cls.seed_by_name = {food.name: food for food in cls.foods}
        cls.alias_map, cls.alias_hints = al.build_alias_map(cls.foods)

    def _agg(self, runs, *, total_runs: int | None = None, **options) -> dict:
        options_obj = al.LabelOptions(**options) if options else al.LabelOptions()
        return al.aggregate_image(
            image="a.jpg",
            runs=runs,
            total_runs=len(runs) if total_runs is None else total_runs,
            alias_map=self.alias_map,
            seed_by_name=self.seed_by_name,
            options=options_obj,
        )

    # -- pure helpers -----------------------------------------------------

    def test_normalize_base_url(self) -> None:
        self.assertEqual(
            al.normalize_base_url("https://api.deepseek.com"),
            "https://api.deepseek.com/v1",
        )
        self.assertEqual(
            al.normalize_base_url(" https://api.deepseek.com/v1/ "),
            "https://api.deepseek.com/v1",
        )
        self.assertEqual(
            al.normalize_base_url("https://api.deepseek.com/v1/v1"),
            "https://api.deepseek.com/v1",
        )
        self.assertEqual(
            al.normalize_base_url("http://127.0.0.1:8000"),
            "http://127.0.0.1:8000/v1",
        )
        self.assertEqual(al.normalize_base_url("api.deepseek.com"), "api.deepseek.com")
        self.assertEqual(al.normalize_base_url(""), "")

    def test_percentile(self) -> None:
        self.assertEqual(al.percentile([10], 0.5), 10)
        self.assertAlmostEqual(al.percentile([1, 2, 3, 4], 0.25), 1.75)
        self.assertAlmostEqual(al.percentile([1, 2, 3, 4], 0.75), 3.25)
        self.assertAlmostEqual(al.percentile([240, 250, 260], 0.5), 250)

    def test_normalize_bbox(self) -> None:
        self.assertEqual(al.normalize_bbox([0.1, 0.2, 0.5, 0.5]), [0.1, 0.2, 0.5, 0.5])
        # 0-1000 xyxy (Qwen convention) is auto-detected.
        self.assertEqual(al.normalize_bbox([100, 200, 600, 700]), [0.1, 0.2, 0.5, 0.5])
        self.assertEqual(
            al.normalize_bbox([100, 200, 600, 700], "xywh"), [0.1, 0.2, 0.6, 0.7]
        )
        self.assertEqual(
            al.normalize_bbox([0.1, 0.2, 0.5, 0.5], "xyxy"), [0.1, 0.2, 0.4, 0.3]
        )
        self.assertEqual(al.normalize_bbox([0.9, 0.9, 0.5, 0.5]), [0.9, 0.9, 0.1, 0.1])
        self.assertIsNone(al.normalize_bbox([2.0, 0.2, 0.5, 0.5]))
        self.assertIsNone(al.normalize_bbox([0.1, 0.2, 0.5]))
        self.assertIsNone(al.normalize_bbox("bad"))
        self.assertIsNone(al.normalize_bbox([0.1, 0.2, 1.5, 0.5]))
        with self.assertRaises(ValueError):
            al.normalize_bbox([0.1, 0.2, 0.5, 0.5], "nope")

    def test_alias_map_and_aliases_file(self) -> None:
        alias_map, hints = al.build_alias_map(
            self.foods, {"土豆丝": "清炒时蔬", "未知菜": "不存在的规范名"}
        )
        self.assertEqual(alias_map["西红柿炒蛋"], "番茄炒蛋")
        self.assertEqual(alias_map["土豆丝"], "清炒时蔬")
        self.assertEqual(alias_map["未知菜"], "不存在的规范名")
        self.assertEqual(hints["土豆丝"], "清炒时蔬")
        self.assertNotIn("未知菜", hints)
        # Canonical names always map to themselves.
        self.assertEqual(alias_map[al._norm_name("宫保鸡丁")], "宫保鸡丁")

        with tempfile.TemporaryDirectory() as tmp:
            good = Path(tmp) / "aliases.json"
            good.write_text('{"番茄炒鸡蛋": "番茄炒蛋"}', encoding="utf-8")
            self.assertEqual(al.read_aliases(good), {"番茄炒鸡蛋": "番茄炒蛋"})
            bad = Path(tmp) / "bad.json"
            bad.write_text('["x"]', encoding="utf-8")
            with self.assertRaises(ValueError):
                al.read_aliases(bad)
            with self.assertRaises(ValueError):
                al.read_aliases(Path(tmp) / "missing.json")

    def test_label_user_text_and_messages(self) -> None:
        with_names = al.build_label_user_text(self.foods, self.alias_hints)
        self.assertTrue(with_names.startswith(al.PHOTO_USER_TEXT))
        self.assertIn("宫保鸡丁", with_names)
        self.assertIn("西红柿炒蛋→番茄炒蛋", with_names)
        without_names = al.build_label_user_text(
            self.foods, self.alias_hints, include_names=False
        )
        self.assertNotIn("如果菜名与以下规范名同义", without_names)
        self.assertNotIn("全麦面包", without_names)
        messages = al.build_messages(
            "data:image/jpeg;base64,AAAA", "标注文本", self.prompts["systemPrompt"]
        )
        self.assertEqual(messages[0], {"role": "system", "content": self.prompts["systemPrompt"]})
        content = messages[1]["content"]
        self.assertEqual([part["type"] for part in content], ["text", "image_url"])
        self.assertEqual(content[1]["image_url"]["url"], "data:image/jpeg;base64,AAAA")

    # -- aggregation ------------------------------------------------------

    def test_aggregate_seed_backfill_and_builder_roundtrip(self) -> None:
        runs = [
            {
                "dishes": [
                    gongbao(
                        240,
                        470,
                        bbox=[0.1, 0.2, 0.6, 0.55],
                        name="宫爆鸡丁",
                    )
                ]
            },
            {"dishes": [gongbao(250, 500, bbox=[0.12, 0.21, 0.58, 0.53])]},
            {"dishes": [gongbao(260, 520, bbox=[0.11, 0.22, 0.59, 0.54])]},
        ]
        agg = self._agg(runs)
        self.assertEqual(agg["flags"], [])
        self.assertEqual(len(agg["rows"]), 1)
        row = agg["rows"][0]
        self.assertEqual(row["image"], "a.jpg")
        self.assertEqual(row["dish_name"], "宫保鸡丁")
        self.assertEqual(row["category"], "菜品")
        self.assertEqual(row["grams"], "250")
        self.assertEqual(row["calories"], "500")
        self.assertEqual(row["protein_g"], "37.5")
        self.assertEqual(row["fat_g"], "30")
        self.assertEqual(row["carbs_g"], "20")
        self.assertEqual(row["sodium_mg"], "1750")
        self.assertEqual(row["grams_min"], "200")
        self.assertEqual(row["grams_max"], "280")
        self.assertEqual(row["calories_min"], "400")
        self.assertEqual(row["calories_max"], "540")
        self.assertEqual(row["units"], "份=250")
        self.assertEqual(row["portion_label"], "1份")
        self.assertEqual(row["bbox"], "0.11,0.21,0.59,0.54")
        self.assertEqual(row["confidence"], "0.98")
        self.assertEqual(
            row["assumptions"], "按餐馆做法估算|按本地食物库每100g数据换算"
        )

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            images_dir = root / "images"
            images_dir.mkdir()
            (images_dir / "a.jpg").write_bytes(b"fake-jpeg")
            labels = root / "vision_labels.auto.csv"
            al.write_csv(labels, al.CSV_COLUMNS, agg["rows"])
            manifest = bvd.build_vision_dataset(
                labels_path=labels,
                images_dir=images_dir,
                ai_service_path=AI_SERVICE,
                out_dir=root / "out",
                val_ratio=0.1,
                seed=1,
            )
            self.assertEqual(manifest["images"], 1)
            self.assertEqual(manifest["dishes"], 1)
            samples = [
                json.loads(line)
                for line in (root / "out" / "train.jsonl").read_text(encoding="utf-8").splitlines()
            ]
            answer = json.loads(samples[0]["messages"][2]["content"])
            result = answer["dishes"][0]
            self.assertEqual(result["name"], "宫保鸡丁")
            self.assertEqual(result["grams"], 250)
            self.assertEqual(result["calories"], 500)
            self.assertEqual(result["protein_g"], 37.5)
            self.assertEqual(result["grams_range"], [200, 280])
            self.assertEqual(result["calories_range"], [400, 540])
            self.assertEqual(result["bbox"], [0.11, 0.21, 0.59, 0.54])
            self.assertEqual(result["units"], [{"label": "份", "grams": 250}])
            self.assertEqual(result["confidence"], 0.98)

    def test_aggregate_multi_dish_sorted_and_flags(self) -> None:
        runs = []
        for index, (grams, kcal, protein, fat, carbs, sodium) in enumerate(
            (
                (320, 410, 20, 18, 30, 900),
                (330, 430, 21, 19, 31, 950),
                (340, 450, 22, 20, 32, 1000),
            )
        ):
            runs.append(
                {
                    "dishes": [
                        gongbao(
                            (240, 250, 260)[index],
                            (470, 500, 520)[index],
                            bbox=[0.2, 0.55, 0.5, 0.4],
                        ),
                        tom_yum(
                            grams,
                            kcal,
                            protein,
                            fat,
                            carbs,
                            sodium,
                            bbox=[0.2, 0.1, 0.5, 0.45],
                        ),
                    ]
                }
            )
        agg = self._agg(runs)
        self.assertEqual(agg["flags"], ["nutrition_from_teacher"])
        self.assertEqual([row["dish_name"] for row in agg["rows"]], ["泰式冬阴功", "宫保鸡丁"])
        soup = agg["rows"][0]
        self.assertEqual(soup["grams"], "330")
        self.assertEqual(soup["calories"], "430")
        self.assertEqual(soup["protein_g"], "21")
        self.assertEqual(soup["fat_g"], "19")
        self.assertEqual(soup["carbs_g"], "31")
        self.assertEqual(soup["sodium_mg"], "950")
        self.assertEqual(soup["grams_min"], "325")
        self.assertEqual(soup["grams_max"], "335")
        self.assertEqual(soup["calories_min"], "420")
        self.assertEqual(soup["calories_max"], "440")
        self.assertEqual(soup["assumptions"], "按餐馆做法估算")
        self.assertEqual(soup["units"], "")
        self.assertEqual(soup["bbox"], "0.2,0.1,0.5,0.45")
        gb = agg["rows"][1]
        self.assertIn("按本地食物库每100g数据换算", gb["assumptions"])
        self.assertEqual(gb["calories"], "500")

    def test_aggregate_name_no_majority(self) -> None:
        runs = [
            {"dishes": [dish("甲菜", grams=100, calories=170, protein=10, fat=10, carbs=10, sodium=500)]},
            {"dishes": [dish("乙菜", grams=120, calories=170, protein=10, fat=10, carbs=10, sodium=500)]},
            {"dishes": [dish("丙菜", grams=140, calories=170, protein=10, fat=10, carbs=10, sodium=500)]},
        ]
        agg = self._agg(runs)
        self.assertIn("name_no_majority", agg["flags"])
        self.assertIn("nutrition_from_teacher", agg["flags"])
        self.assertEqual(len(agg["rows"]), 1)
        self.assertEqual(agg["rows"][0]["dish_name"], "甲菜")
        self.assertEqual(agg["rows"][0]["grams"], "100")

    def test_aggregate_low_vote_and_dish_count(self) -> None:
        rice = dish(
            "米饭",
            grams=150,
            calories=174,
            protein=3.9,
            fat=0.4,
            carbs=38.8,
            sodium=3,
            category="主食",
            bbox=[0.1, 0.6, 0.3, 0.3],
        )
        runs = [
            {"dishes": [gongbao(240, 470), rice]},
            {"dishes": [gongbao(250, 500)]},
            {"dishes": [gongbao(260, 520)]},
        ]
        agg = self._agg(runs)
        self.assertIn("low_vote_dishes", agg["flags"])
        self.assertIn("dish_count_varies", agg["flags"])
        self.assertEqual([row["dish_name"] for row in agg["rows"]], ["宫保鸡丁"])

    def test_aggregate_non_food(self) -> None:
        runs = [{"dishes": [], "note": "未识别到食物"}] * 3
        agg = self._agg(runs)
        self.assertEqual(agg["flags"], ["non_food"])
        self.assertEqual(agg["rows"], [])
        self.assertEqual(agg["note"], "未识别到食物")

    def test_aggregate_food_detection_disagrees(self) -> None:
        runs = [
            {"dishes": [gongbao(240, 470)]},
            {"dishes": [gongbao(260, 520)]},
            {"dishes": [], "note": "未识别到食物"},
        ]
        agg = self._agg(runs)
        self.assertEqual(agg["flags"], ["food_detection_disagrees"])
        self.assertEqual(len(agg["rows"]), 1)
        self.assertEqual(agg["rows"][0]["dish_name"], "宫保鸡丁")

    def test_aggregate_invalid_dish_dropped(self) -> None:
        runs = [{"dishes": [gongbao(0, 500)]}] * 3
        agg = self._agg(runs)
        self.assertIn("dish_dropped", agg["flags"])
        self.assertIn("all_dishes_dropped", agg["flags"])
        self.assertEqual(agg["rows"], [])

    def test_aggregate_bbox_unreliable_single_box(self) -> None:
        runs = [
            {"dishes": [gongbao(240, 470, bbox=[0.1, 0.2, 0.5, 0.5])]},
            {"dishes": [gongbao(250, 500, bbox=[2.0, 0.2, 0.5, 0.5])]},
            {"dishes": [gongbao(260, 520)]},
        ]
        agg = self._agg(runs)
        self.assertEqual(agg["flags"], ["bbox_unreliable"])
        self.assertEqual(agg["rows"][0]["bbox"], "")
        self.assertTrue(any("无法解析" in detail for detail in agg["details"]))

    def test_aggregate_bbox_majority_cluster(self) -> None:
        runs = [
            {"dishes": [gongbao(240, 470, bbox=[0.1, 0.1, 0.2, 0.2])]},
            {"dishes": [gongbao(250, 500, bbox=[0.11, 0.1, 0.2, 0.2])]},
            {"dishes": [gongbao(260, 520, bbox=[0.7, 0.7, 0.2, 0.2])]},
        ]
        agg = self._agg(runs)
        self.assertEqual(agg["flags"], [])
        self.assertEqual(agg["rows"][0]["bbox"], "0.105,0.1,0.2,0.2")

    # -- HTTP -------------------------------------------------------------

    def test_chat_completion_request_and_error(self) -> None:
        cfg = al.TeacherConfig(
            base_url="https://api.example.com/v1",
            model="teacher-x",
            api_key="secret",
            max_tokens=900,
            extra_body={"enable_thinking": False},
        )
        payload = {"choices": [{"message": {"content": '{"dishes":[]}'}}]}
        with mock.patch(
            "auto_label.urllib.request.urlopen", return_value=FakeResponse(payload)
        ) as fake_urlopen:
            content = al._chat_completion(
                cfg, [{"role": "user", "content": "hi"}], 0.3
            )
        self.assertEqual(content, '{"dishes":[]}')
        request = fake_urlopen.call_args[0][0]
        self.assertEqual(request.full_url, "https://api.example.com/v1/chat/completions")
        self.assertEqual(request.get_header("Authorization"), "Bearer secret")
        self.assertEqual(fake_urlopen.call_args.kwargs.get("timeout"), cfg.timeout)
        body = json.loads(request.data.decode("utf-8"))
        self.assertEqual(body["model"], "teacher-x")
        self.assertEqual(body["temperature"], 0.3)
        self.assertEqual(body["max_tokens"], 900)
        self.assertEqual(body["response_format"], {"type": "json_object"})
        self.assertIs(body["enable_thinking"], False)
        self.assertEqual(
            request.get_header("User-agent"), al.DEFAULT_USER_AGENT
        )
        self.assertIsNone(request.get_header("X-opencode-session"))

        custom_cfg = al.TeacherConfig(
            base_url="https://opencode.ai/inference/go/openai/v1",
            model="deepseek-v4.1-flash",
            api_key="secret",
            user_agent="custom-agent/2.0",
            extra_headers={"x-opencode-session": "sess-123"},
        )
        with mock.patch(
            "auto_label.urllib.request.urlopen", return_value=FakeResponse(payload)
        ) as fake_urlopen:
            al._chat_completion(custom_cfg, [{"role": "user", "content": "hi"}], 0.3)
        custom_request = fake_urlopen.call_args[0][0]
        self.assertEqual(custom_request.get_header("User-agent"), "custom-agent/2.0")
        self.assertEqual(custom_request.get_header("X-opencode-session"), "sess-123")

        list_payload = {
            "choices": [
                {"message": {"content": [{"type": "text", "text": '{"dishes":[]}'}]}}
            ]
        }
        with mock.patch(
            "auto_label.urllib.request.urlopen", return_value=FakeResponse(list_payload)
        ):
            self.assertEqual(
                al._chat_completion(cfg, [{"role": "user", "content": "hi"}], 0.0),
                '{"dishes":[]}',
            )

        error = urllib.error.HTTPError(
            "https://api.example.com/v1/chat/completions",
            401,
            "Unauthorized",
            {},
            io.BytesIO(b"bad key"),
        )
        with mock.patch("auto_label.urllib.request.urlopen", side_effect=error):
            with self.assertRaises(al.LabelApiError) as caught:
                al._chat_completion(cfg, [{"role": "user", "content": "hi"}], 0.0)
        self.assertIn("HTTP 401", str(caught.exception))

    # -- end to end -------------------------------------------------------

    def test_auto_label_end_to_end_and_resume(self) -> None:
        images = {
            "a.jpg": b"img-a",
            "b.jpg": b"img-b",
            "c.jpg": b"img-c",
            "d.jpg": b"img-d",
            "e.jpg": b"img-e",
        }
        responses: dict[str, object] = {
            "img-a": [
                json.dumps(
                    {
                        "dishes": [
                            gongbao(240, 470, bbox=[0.1, 0.2, 0.6, 0.55], name="宫爆鸡丁")
                        ],
                        "image_quality": "good",
                    },
                    ensure_ascii=False,
                ),
                json.dumps(
                    {
                        "dishes": [gongbao(250, 500, bbox=[0.12, 0.21, 0.58, 0.53])],
                        "image_quality": "good",
                    },
                    ensure_ascii=False,
                ),
                json.dumps(
                    {
                        "dishes": [gongbao(260, 520, bbox=[0.11, 0.22, 0.59, 0.54])],
                        "image_quality": "good",
                    },
                    ensure_ascii=False,
                ),
            ],
            "img-b": [
                json.dumps({"dishes": [], "note": "未识别到食物"}, ensure_ascii=False)
            ] * 3,
            "img-c": [
                json.dumps(
                    {
                        "dishes": [
                            tom_yum(
                                grams,
                                kcal,
                                protein,
                                fat,
                                carbs,
                                sodium,
                                bbox=[0.2, 0.1, 0.5, 0.45],
                            )
                        ]
                    },
                    ensure_ascii=False,
                )
                for grams, kcal, protein, fat, carbs, sodium in (
                    (320, 410, 20, 18, 30, 900),
                    (330, 430, 21, 19, 31, 950),
                    (340, 450, 22, 20, 32, 1000),
                )
            ],
            "img-d": [
                json.dumps(
                    {
                        "dishes": [
                            dish(
                                "米饭",
                                grams=150,
                                calories=174,
                                protein=3.9,
                                fat=0.4,
                                carbs=38.8,
                                sodium=3,
                                category="主食",
                                units=[{"label": "碗", "grams": 150}],
                                portion_label="1碗",
                                bbox=[0.1, 0.5, 0.4, 0.4],
                            ),
                            dish(
                                "番茄炒蛋",
                                grams=200,
                                calories=240,
                                protein=14,
                                fat=16,
                                carbs=10,
                                sodium=1000,
                                units=[{"label": "份", "grams": 200}],
                                portion_label="1份",
                                bbox=[0.5, 0.1, 0.45, 0.45],
                            ),
                        ],
                        "image_quality": "good",
                    },
                    ensure_ascii=False,
                )
            ] * 3,
            "img-e": al.LabelApiError("boom"),
        }
        calls: dict[str, int] = {key: 0 for key in responses}

        def fake_completion(cfg, messages, temperature):
            url = messages[1]["content"][1]["image_url"]["url"]
            key = base64.b64decode(url.split(",", 1)[1]).decode("utf-8")
            value = responses[key]
            index = calls[key]
            calls[key] += 1
            if isinstance(value, Exception):
                raise value
            outputs = value
            return outputs[min(index, len(outputs) - 1)]

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            images_dir = root / "images"
            images_dir.mkdir()
            for name, data in images.items():
                (images_dir / name).write_bytes(data)
            self.assertEqual(al.discover_images(images_dir), sorted(images))
            self.assertEqual(al.discover_images(images_dir, 2), ["a.jpg", "b.jpg"])
            out_dir = root / "out"
            common = dict(
                images_dir=images_dir,
                out_dir=out_dir,
                base_url="http://127.0.0.1:8000/v1",
                model="fake-teacher",
                samples=3,
                temperature=0.7,
                concurrency=1,
                retries=0,
                retry_delay=0.0,
                seed_foods_path=SEED_FOODS,
                ai_service_path=AI_SERVICE,
                quiet=True,
            )
            with mock.patch.object(al, "_chat_completion", side_effect=fake_completion):
                report = al.auto_label(**common)

            labels_path = out_dir / "vision_labels.auto.csv"
            review_path = out_dir / "review_queue.csv"
            report_path = out_dir / "auto_label_report.json"
            self.assertTrue(labels_path.is_file())
            self.assertTrue(review_path.is_file())
            self.assertTrue(report_path.is_file())
            self.assertEqual(len(list((out_dir / "raw").glob("*.json"))), 15)
            self.assertEqual(json.loads(report_path.read_text(encoding="utf-8")), report)
            self.assertEqual(sum(calls.values()), 15)

            self.assertEqual(report["images_total"], 5)
            self.assertEqual(report["images_with_labels"], 3)
            self.assertEqual(report["images_in_review_queue"], 3)
            self.assertEqual(report["non_food_images"], 1)
            self.assertEqual(report["dishes"], 4)
            self.assertEqual(report["seed_backfilled_dishes"], 3)
            self.assertEqual(
                report["flags"],
                {"all_runs_failed": 1, "non_food": 1, "nutrition_from_teacher": 1},
            )
            self.assertEqual(report["runs"], {"total": 15, "ok": 12, "failed": 3})

            with labels_path.open("r", encoding="utf-8-sig", newline="") as handle:
                rows = list(csv.DictReader(handle))
            self.assertEqual(len(rows), 4)
            self.assertEqual(
                [row["image"] for row in rows],
                ["a.jpg", "c.jpg", "d.jpg", "d.jpg"],
            )
            self.assertEqual(
                [row["dish_name"] for row in rows],
                ["宫保鸡丁", "泰式冬阴功", "番茄炒蛋", "米饭"],
            )
            self.assertEqual(rows[0]["image_quality"], "good")
            self.assertEqual(rows[0]["calories"], "500")
            self.assertEqual(rows[0]["grams_min"], "200")
            self.assertEqual(rows[1]["calories"], "430")
            self.assertEqual(rows[1]["assumptions"], "按餐馆做法估算")
            self.assertEqual(rows[2]["calories"], "240")
            self.assertEqual(rows[3]["calories"], "174")
            self.assertEqual(rows[3]["bbox"], "0.1,0.5,0.4,0.4")

            with review_path.open("r", encoding="utf-8-sig", newline="") as handle:
                review_rows = list(csv.DictReader(handle))
            self.assertEqual(
                [row["image"] for row in review_rows], ["b.jpg", "c.jpg", "e.jpg"]
            )
            self.assertEqual(review_rows[0]["flags"], "non_food")
            self.assertEqual(review_rows[1]["flags"], "nutrition_from_teacher")
            self.assertEqual(review_rows[2]["flags"], "all_runs_failed")
            self.assertEqual(review_rows[2]["successful_runs"], "0")
            self.assertEqual(review_rows[2]["total_runs"], "3")
            self.assertIn("boom", review_rows[2]["details"])

            manifest = bvd.build_vision_dataset(
                labels_path=labels_path,
                images_dir=images_dir,
                ai_service_path=AI_SERVICE,
                out_dir=out_dir / "dataset",
                val_ratio=0.34,
                seed=1,
            )
            self.assertEqual(manifest["images"], 3)
            self.assertEqual(manifest["dishes"], 4)

            # Resume: only the failed image (e.jpg) is retried; everything else
            # comes from raw/ without calling the teacher again.
            resume_calls: dict[str, int] = {}

            def resume_completion(cfg, messages, temperature):
                url = messages[1]["content"][1]["image_url"]["url"]
                key = base64.b64decode(url.split(",", 1)[1]).decode("utf-8")
                if key != "img-e":
                    raise AssertionError(f"不应重复调用: {key}")
                resume_calls[key] = resume_calls.get(key, 0) + 1
                return json.dumps(
                    {"dishes": [], "note": "未识别到食物"}, ensure_ascii=False
                )

            labels_before = labels_path.read_bytes()
            with mock.patch.object(
                al, "_chat_completion", side_effect=resume_completion
            ):
                report2 = al.auto_label(**common, resume=True)
            self.assertEqual(resume_calls, {"img-e": 3})
            self.assertEqual(labels_path.read_bytes(), labels_before)
            self.assertEqual(report2["runs"], {"total": 15, "ok": 15, "failed": 0})
            self.assertEqual(
                report2["flags"], {"non_food": 2, "nutrition_from_teacher": 1}
            )
            self.assertEqual(report2["non_food_images"], 2)
            self.assertEqual(report2["images_in_review_queue"], 3)

            # CLI parsing and header wiring via main()
            cli_out = root / "out_cli"
            seen_headers: dict[str, str] = {}
            seen_extra_body: list[dict] = []

            def cli_completion(cfg, messages, temperature):
                seen_headers.update(cfg.extra_headers or {})
                seen_extra_body.append(dict(cfg.extra_body or {}))
                return json.dumps(
                    {"dishes": [gongbao(250, 500)]}, ensure_ascii=False
                )

            args_env_key = "FOOD_LABEL_API_KEY_TEST"
            argv = [
                "--api-key-env",
                args_env_key,
                "--images-dir",
                str(images_dir),
                "--out-dir",
                str(cli_out),
                "--base-url",
                "https://opencode.ai/inference/go/openai/v1",
                "--model",
                "deepseek-v4.1-flash",
                "--limit",
                "1",
                "--samples",
                "1",
                "--session-id",
                "cli-session-1",
                "--extra-body",
                '{"thinking": {"type": "disabled"}}',
                "--reasoning-effort",
                "none",
                "--extra-headers",
                '{"X-Custom": "yes"}',
                "--quiet",
            ]
            with (
                mock.patch.object(
                    al, "_chat_completion", side_effect=cli_completion
                ),
                mock.patch.dict(
                    "os.environ", {args_env_key: "secret-key"}, clear=False
                ),
            ):
                self.assertEqual(al.main(argv), 0)
            self.assertEqual(seen_headers["x-opencode-session"], "cli-session-1")
            self.assertEqual(seen_headers["X-Custom"], "yes")
            self.assertEqual(
                seen_extra_body[-1],
                {"thinking": {"type": "disabled"}, "reasoning_effort": "none"},
            )
            report_cli = json.loads(
                (cli_out / "auto_label_report.json").read_text(encoding="utf-8")
            )
            self.assertEqual(report_cli["images_total"], 1)
            self.assertTrue(report_cli["options"]["has_session_header"])
            self.assertEqual(
                report_cli["options"]["extra_body"]["reasoning_effort"], "none"
            )

            # image_hints: passed into user text and isolated from old prompt cache
            hints_out = root / "out_hints"
            seen_texts: list[str] = []

            def hint_completion(cfg, messages, temperature):
                seen_texts.append(messages[1]["content"][0]["text"])
                return json.dumps(
                    {"dishes": [gongbao(250, 500)]}, ensure_ascii=False
                )

            hint_common = dict(
                images_dir=images_dir,
                out_dir=hints_out,
                base_url="http://127.0.0.1:8000/v1",
                model="fake-teacher",
                samples=1,
                retries=0,
                seed_foods_path=SEED_FOODS,
                ai_service_path=AI_SERVICE,
                image_hints={"a.jpg": "宫保鸡丁"},
                quiet=True,
            )
            with mock.patch.object(
                al, "_chat_completion", side_effect=hint_completion
            ):
                al.auto_label(**hint_common)
                hinted = [t for t in seen_texts if "原始分类标签为" in t]
                self.assertEqual(len(hinted), 1)
                self.assertIn("原始分类标签为「宫保鸡丁」", hinted[0])
                n_after_first = len(seen_texts)

                # Resume with the same prompt reuses cache; change hints -> re-calls
                al.auto_label(**{**hint_common, "resume": True})
                self.assertEqual(len(seen_texts), n_after_first)
                al.auto_label(
                    **{**hint_common, "resume": True, "image_hints": {"a.jpg": "红烧肉"}},
                )
                self.assertEqual(len(seen_texts), n_after_first + 1)
                self.assertIn("原始分类标签为「红烧肉」", seen_texts[-1])


if __name__ == "__main__":
    unittest.main()
