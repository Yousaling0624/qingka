#!/usr/bin/env python3
"""Tests for build_vision_dataset.py (run: python -m unittest discover -s tools/food_lora)."""

from __future__ import annotations

import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import build_dataset as bd  # noqa: E402
import build_vision_dataset as bvd  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
AI_SERVICE = REPO_ROOT / "lib" / "core" / "services" / "ai_service.dart"
EXAMPLE_CSV = Path(__file__).resolve().parent / "vision_labels.example.csv"

CSV_HEADER = "image,dish_name,category,grams,calories,protein_g,fat_g,carbs_g,sodium_mg,units,bbox,assumptions\n"
CSV_ROW = "a.jpg,宫保鸡丁,菜品,250,500,37.5,30,20,1750,份=250,\"0.1,0.2,0.5,0.5\",按餐馆做法估算\n"


class VisionBuilderTests(unittest.TestCase):
    def _fixture(self, tmp: str, rows: str = CSV_HEADER + CSV_ROW, images=("a.jpg",)) -> tuple[Path, Path]:
        root = Path(tmp)
        images_dir = root / "images"
        images_dir.mkdir()
        for name in images:
            (images_dir / name).write_bytes(b"fake-jpeg")
        labels = root / "labels.csv"
        labels.write_text(rows, encoding="utf-8")
        return labels, images_dir

    def test_build_from_csv_groups_multi_dish_images(self) -> None:
        rows = CSV_HEADER + CSV_ROW + "a.jpg,米饭,主食,150,174,3.9,0.4,38.8,3,碗=150,,按一碗150g估算\n" + CSV_ROW.replace("a.jpg", "b.jpg").replace("宫保鸡丁", "番茄炒蛋")
        with tempfile.TemporaryDirectory() as tmp:
            labels, images_dir = self._fixture(tmp, rows=rows, images=("a.jpg", "b.jpg"))
            out = Path(tmp) / "out"
            manifest = bvd.build_vision_dataset(
                labels_path=labels,
                images_dir=images_dir,
                ai_service_path=AI_SERVICE,
                out_dir=out,
                val_ratio=0.5,
                seed=1,
            )
            self.assertEqual(manifest["images"], 2)
            self.assertEqual(manifest["dishes"], 3)
            train = [json.loads(l) for l in (out / "train.jsonl").read_text(encoding="utf-8").splitlines()]
            val = [json.loads(l) for l in (out / "val.jsonl").read_text(encoding="utf-8").splitlines()]
            self.assertEqual(len(train) + len(val), 2)
            all_samples = train + val
            multi = next(s for s in all_samples if s["id"] == "vision:a.jpg")
            answer = json.loads(multi["messages"][2]["content"])
            self.assertEqual([dish["name"] for dish in answer["dishes"]], ["宫保鸡丁", "米饭"])
            self.assertEqual(answer["dishes"][0]["units"], [{"label": "份", "grams": 250}])
            self.assertEqual(answer["dishes"][0]["bbox"], [0.1, 0.2, 0.5, 0.5])
            for sample in all_samples:
                bvd.validate_vision_sample(sample)
                image_part = sample["messages"][1]["content"][1]
                self.assertTrue(Path(image_part["image"]).is_file())

    def test_example_csv_parses(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            images_dir = root / "images"
            images_dir.mkdir()
            text = EXAMPLE_CSV.read_text(encoding="utf-8")
            names = {line.split(",")[0] for line in text.splitlines()[1:] if line.strip()}
            for name in names:
                (images_dir / name).write_bytes(b"fake-jpeg")
            manifest = bvd.build_vision_dataset(
                labels_path=EXAMPLE_CSV,
                images_dir=images_dir,
                ai_service_path=AI_SERVICE,
                out_dir=root / "out",
                val_ratio=0.2,
                seed=7,
            )
            self.assertEqual(manifest["images"], 5)
            self.assertEqual(manifest["dishes"], 6)
            self.assertIn("菜品", manifest["by_category"])

    def test_missing_image_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            labels, images_dir = self._fixture(tmp, images=())
            with self.assertRaises(bd.DatasetError):
                bvd.build_vision_dataset(
                    labels_path=labels,
                    images_dir=images_dir,
                    ai_service_path=AI_SERVICE,
                    out_dir=Path(tmp) / "out",
                    val_ratio=0.1,
                    seed=1,
                )

    def test_bad_rows_fail(self) -> None:
        bad_rows = [
            CSV_HEADER + CSV_ROW.replace("菜品", "不存在"),
            CSV_HEADER + CSV_ROW.replace(",250,", ",0,"),
            CSV_HEADER + CSV_ROW.replace("份=250", "份"),
            CSV_HEADER + CSV_ROW.replace('"0.1,0.2,0.5,0.5"', '"1.5,0.2,0.5,0.5"'),
        ]
        for rows in bad_rows:
            with tempfile.TemporaryDirectory() as tmp:
                labels, images_dir = self._fixture(tmp, rows=rows)
                with self.assertRaises(bd.DatasetError):
                    bvd.build_vision_dataset(
                        labels_path=labels,
                        images_dir=images_dir,
                        ai_service_path=AI_SERVICE,
                        out_dir=Path(tmp) / "out",
                        val_ratio=0.1,
                        seed=1,
                    )

    def test_deterministic(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            rows = CSV_HEADER + "".join(
                CSV_ROW.replace("a.jpg", f"img{i}.jpg") for i in range(6)
            )
            images = tuple(f"img{i}.jpg" for i in range(6))
            labels, images_dir = self._fixture(tmp, rows=rows, images=images)
            first = bvd.build_vision_dataset(
                labels_path=labels, images_dir=images_dir, ai_service_path=AI_SERVICE,
                out_dir=Path(tmp) / "a", val_ratio=0.2, seed=5,
            )
            second = bvd.build_vision_dataset(
                labels_path=labels, images_dir=images_dir, ai_service_path=AI_SERVICE,
                out_dir=Path(tmp) / "b", val_ratio=0.2, seed=5,
            )
            self.assertEqual(first, second)
            for name in ("train.jsonl", "val.jsonl"):
                self.assertEqual((Path(tmp) / "a" / name).read_bytes(), (Path(tmp) / "b" / name).read_bytes())


if __name__ == "__main__":
    unittest.main()
