#!/usr/bin/env python3
"""Unit tests for kaggle_train_driver.py and kaggle_kernel_template.py (stdlib only)."""

from __future__ import annotations

import json
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

import kaggle_kernel_template as kt
import kaggle_train_driver as drv


class RewriteImagePathTest(unittest.TestCase):
    def test_msys_polluted_path(self):
        got = kt.rewrite_image_path("C:/Program Files/Git/content/vision_images/000/000246.jpg", "/kaggle/working/vision_images")
        self.assertEqual(got, "/kaggle/working/vision_images/000/000246.jpg")

    def test_colab_and_user_paths_and_backslashes(self):
        self.assertEqual(
            kt.rewrite_image_path("/content/vision_images/user_photos/u00_a.png", "/kaggle/working/vision_images/"),
            "/kaggle/working/vision_images/user_photos/u00_a.png",
        )
        self.assertEqual(
            kt.rewrite_image_path("C:\\foo\\vision_images\\012\\x.jpg", "/kaggle/working/vision_images"),
            "/kaggle/working/vision_images/012/x.jpg",
        )

    def test_relative_path(self):
        self.assertEqual(
            kt.rewrite_image_path("./000/000250.jpg", "/kaggle/working/vision_images"),
            "/kaggle/working/vision_images/000/000250.jpg",
        )

    def test_rewrite_jsonl_and_collect_refs(self):
        row = {
            "id": "a",
            "messages": [
                {"role": "system", "content": "提示词提到 vision_images/ 但这不是图片"},
                {
                    "role": "user",
                    "content": [
                        {"type": "image", "image": "C:/Program Files/Git/content/vision_images/001/a.jpg"},
                        {"type": "text", "text": "看图"},
                    ],
                },
            ],
        }
        txt = kt.rewrite_dataset_jsonl(json.dumps(row, ensure_ascii=False) + "\n", "/kaggle/working/vision_images")
        out = json.loads(txt.strip())
        self.assertEqual(out["messages"][1]["content"][0]["image"], "/kaggle/working/vision_images/001/a.jpg")
        # Non-image text mentioning vision_images/ is untouched.
        self.assertEqual(out["messages"][0]["content"], "提示词提到 vision_images/ 但这不是图片")
        self.assertEqual(kt.collect_image_refs(txt), ["/kaggle/working/vision_images/001/a.jpg"])


class RedactionAndStatusTest(unittest.TestCase):
    def test_redact_text(self):
        tok = "hf_TESTTOKEN123456789"
        s = f"Authorization: Bearer {tok} failed"
        red = kt.redact_text(s, [tok, ""])
        self.assertNotIn(tok, red)
        self.assertIn("***REDACTED***", red)

    def test_parse_kernel_status(self):
        self.assertEqual(kt.parse_kernel_status("yousaling0624/qingka has status 'KernelStatus.RUNNING'"), "RUNNING")
        self.assertEqual(kt.parse_kernel_status("... KernelStatus.QUEUED"), "QUEUED")
        self.assertEqual(kt.parse_kernel_status("... KernelStatus.COMPLETE"), "COMPLETE")
        self.assertEqual(kt.parse_kernel_status("... KernelStatus.ERROR"), "ERROR")
        self.assertEqual(kt.parse_kernel_status("... KernelStatus.CANCEL_REQUESTED"), "CANCELED")
        self.assertEqual(kt.parse_kernel_status("weird output"), "UNKNOWN")

    def test_safe_extract_zip_rejects_zip_slip(self):
        with tempfile.TemporaryDirectory() as tmp:
            z = Path(tmp) / "bad.zip"
            with zipfile.ZipFile(z, "w") as zf:
                zf.writestr("../evil.txt", "x")
            with self.assertRaises(RuntimeError):
                kt.safe_extract_zip(z, Path(tmp) / "out")


class MetadataAndNotebookTest(unittest.TestCase):
    def test_metadata_gpu_internet_and_private(self):
        meta = drv.build_kernel_metadata("alice", "qk-run", "alice/data-ds", "alice/secret-ds")
        self.assertTrue(meta["enable_gpu"])
        self.assertTrue(meta["enable_internet"])
        self.assertTrue(meta["is_private"])
        self.assertEqual(meta["kernel_type"], "notebook")
        self.assertEqual(meta["dataset_sources"], ["alice/data-ds", "alice/secret-ds"])
        self.assertEqual(meta["machine_shape"], "NvidiaTeslaT4")

    def test_notebook_renders_compilable_python_without_secret_values(self):
        secret = "hf_fake_unit_test_secret_123456"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = root / "data"
            (data / "user_photos").mkdir(parents=True)
            (data / "user_photos" / "u.jpg").write_bytes(b"\xff\xd8\xff\xd9")
            (data / "train.jsonl").write_text(json.dumps({"id": "x", "messages": []}) + "\n", encoding="utf-8")
            (data / "manifest.json").write_text('{"splits":{}}', encoding="utf-8")
            with mock.patch.object(drv, "read_local_hf_token", return_value=secret):
                paths = drv.prepare_local_bundle(
                    data_dir=data,
                    build_dir=root / "build",
                    username="alice",
                    kernel_slug="qk-full",
                    data_dataset_slug="qk-data",
                    secret_dataset_slug="qk-secret",
                )
            nb_path = paths["kernel_dir"] / "qingka_full_vision.ipynb"
            nb = json.loads(nb_path.read_text(encoding="utf-8"))
            code = "".join(nb["cells"][0]["source"])
            compile(code, str(nb_path), "exec")
            self.assertNotIn(secret, code)
            self.assertIn("main()", code)

            meta = json.loads((paths["kernel_dir"] / "kernel-metadata.json").read_text(encoding="utf-8"))
            self.assertEqual(meta["dataset_sources"], ["alice/qk-data", "alice/qk-secret"])

            # Training dataset zip has user photos, code and metadata, and NO hf_token.txt or secrets.
            ds_dir = paths["dataset_dir"]
            with zipfile.ZipFile(ds_dir / "user_photos.zip") as zf:
                self.assertIn("user_photos/u.jpg", zf.namelist())
            for p in ds_dir.rglob("*"):
                self.assertNotEqual(p.name, "hf_token.txt")
                self.assertNotIn(secret.encode(), p.read_bytes())

            # Separate secret dataset dir holds hf_token.txt and is NOT in dataset_sources of dataset dir.
            sec_meta = json.loads((paths["secret_dataset_dir"] / "dataset-metadata.json").read_text(encoding="utf-8"))
            self.assertEqual(sec_meta["id"], "alice/qk-secret")
            self.assertEqual((paths["secret_dataset_dir"] / "hf_token.txt").read_text(encoding="utf-8"), secret)


class KaggleMountLayoutTest(unittest.TestCase):
    def _make_dataset_tree(self, root: Path, *, nested_user_photos: bool = True, zipped: bool = False):
        root.mkdir(parents=True, exist_ok=True)
        (root / "train.jsonl").write_text(json.dumps({"id": "x", "messages": []}) + "\n", encoding="utf-8")
        (root / "manifest.json").write_text('{"splits":{}}', encoding="utf-8")
        (root / "train_remote_vision.py").write_text("# code\n", encoding="utf-8")
        (root / "merge_and_export_vision_gguf.py").write_text("# code\n", encoding="utf-8")
        if zipped:
            with zipfile.ZipFile(root / "user_photos.zip", "w") as zf:
                zf.writestr("user_photos/u00_00000.png", b"\x89PNG\r\n\x1a\n")
                zf.writestr("user_photos/u00_00001.png", b"\x89PNG\r\n\x1a\n")
        elif nested_user_photos:
            # Kaggle auto-extracts user_photos.zip (members start with user_photos/) into a dir
            # named after the zip, producing user_photos/user_photos/*.png.
            up = root / "user_photos" / "user_photos"
            up.mkdir(parents=True)
            (up / "u00_00000.png").write_bytes(b"\x89PNG\r\n\x1a\n")
            (up / "u00_00001.png").write_bytes(b"\x89PNG\r\n\x1a\n")
        else:
            up = root / "user_photos"
            up.mkdir(parents=True)
            (up / "u00_00000.png").write_bytes(b"\x89PNG\r\n\x1a\n")
            (up / "u00_00001.png").write_bytes(b"\x89PNG\r\n\x1a\n")

    def test_locate_loose_under_new_datasets_mount_and_stage_nested_user_photos(self):
        with tempfile.TemporaryDirectory() as tmp:
            kinput = Path(tmp) / "input"
            data = kinput / "datasets" / "yousaling0624" / "qingka-full-vision-data"
            secret = kinput / "datasets" / "yousaling0624" / "secret-ds"
            self._make_dataset_tree(data, nested_user_photos=True)
            secret.mkdir(parents=True)
            (secret / "hf_token.txt").write_text("hf_SECRET_SHOULD_NOT_BE_READ\n", encoding="utf-8")
            found, archive = kt.locate_training_data(kinput, data_slug="qingka-full-vision-data")
            self.assertEqual(found, data)
            self.assertIsNone(archive)

            summary = kt.summarize_input_tree(kinput)
            self.assertIn("datasets/yousaling0624/qingka-full-vision-data/train.jsonl", summary)
            self.assertNotIn("hf_SECRET_SHOULD_NOT_BE_READ", summary)

            images = Path(tmp) / "working" / "vision_images"
            stats = kt.stage_user_photos(found, images)
            self.assertEqual(stats["loose_copied"], 2)
            self.assertTrue((images / "user_photos" / "u00_00000.png").is_file())
            self.assertTrue((images / "user_photos" / "u00_00001.png").is_file())
            self.assertFalse((images / "user_photos" / "user_photos").exists())

    def test_locate_legacy_slug_mount_with_flat_user_photos(self):
        with tempfile.TemporaryDirectory() as tmp:
            kinput = Path(tmp) / "input"
            data = kinput / "qingka-full-vision-data"
            self._make_dataset_tree(data, nested_user_photos=False)
            found, archive = kt.locate_training_data(kinput, data_slug="qingka-full-vision-data")
            self.assertEqual(found, data)
            self.assertIsNone(archive)
            images = Path(tmp) / "working" / "vision_images"
            stats = kt.stage_user_photos(found, images)
            self.assertEqual(stats["loose_copied"], 2)
            self.assertTrue((images / "user_photos" / "u00_00000.png").is_file())

    def test_locate_archive_layout_tar_gz_and_zip(self):
        import tarfile

        with tempfile.TemporaryDirectory() as tmp:
            kinput = Path(tmp) / "input" / "datasets" / "owner"
            src = Path(tmp) / "src" / "pkg"
            self._make_dataset_tree(src, zipped=True)
            kinput.mkdir(parents=True)
            tar_path = kinput / "qingka-full-vision-data.tar.gz"
            with tarfile.open(tar_path, "w:gz") as tf:
                tf.add(src, arcname="qingka-full-vision-data")
            found, archive = kt.locate_training_data(
                Path(tmp) / "input", data_slug="qingka-full-vision-data", work_extract_dir=Path(tmp) / "extract"
            )
            self.assertIsNotNone(found)
            self.assertEqual(archive, tar_path)
            self.assertTrue((found / "train.jsonl").is_file())
            images = Path(tmp) / "working" / "vision_images"
            stats = kt.stage_user_photos(found, images)
            self.assertEqual(stats["zip_members"], 2)
            self.assertTrue((images / "user_photos" / "u00_00000.png").is_file())

    def test_locate_archive_layout_zip_without_outer_folder(self):
        with tempfile.TemporaryDirectory() as tmp:
            kinput = Path(tmp) / "input" / "qingka-full-vision-data"
            kinput.mkdir(parents=True)
            z = kinput / "bundle.zip"
            with zipfile.ZipFile(z, "w") as zf:
                zf.writestr("train.jsonl", "{}\n")
                zf.writestr("train_remote_vision.py", "# code\n")
                zf.writestr("user_photos.zip", b"")
            found, archive = kt.locate_training_data(
                Path(tmp) / "input", data_slug="qingka-full-vision-data", work_extract_dir=Path(tmp) / "extract"
            )
            self.assertEqual(found, Path(tmp) / "extract")
            self.assertEqual(archive, z)


class NotebookExecAndRetryTest(unittest.TestCase):
    def test_config_with_true_false_none_and_unicode_execs_cleanly(self):
        cfgs = [
            {"do_export_gguf": True, "flag": False, "none": None, "label": "中餐“测试”\\路径\n换行"},
            {"do_export_gguf": False},
        ]
        for cfg in cfgs:
            nb = json.loads(drv.render_kernel_notebook(cfg))
            self.assertEqual(nb["nbformat_minor"], 5)
            ids = [c["id"] for c in nb["cells"]]
            self.assertEqual(len(ids), len(set(ids)))
            self.assertTrue(all(isinstance(i, str) and i for i in ids))
            ns: dict = {}
            for cell in nb["cells"]:
                if cell["cell_type"] != "code":
                    continue
                src = "".join(cell["source"])
                code_obj = compile(src, "<notebook-cell>", "exec")
                # Execute only Cell 1's config prefix (template defines functions + main()).
                prefix_end = src.index("\n\n") + 2
                exec(compile(src[:prefix_end], "<notebook-cell-config>", "exec"), ns)
                self.assertEqual(ns["QK_KAGGLE_CONFIG"], cfg)
            # Full cell source compiles (checked above via compile(src)).
            self.assertIsInstance(code_obj, object)

    def test_parse_status_ignores_ssl_errors_but_keeps_kernel_enum(self):
        self.assertEqual(kt.parse_kernel_status("Traceback ... SSLError: SSL_ERROR_SYSCALL ..."), "UNKNOWN")
        self.assertEqual(kt.parse_kernel_status("yousa has status 'KernelStatus.ERROR'"), "ERROR")
        self.assertEqual(kt.parse_kernel_status("yousa has status 'KernelStatus.RUNNING'"), "RUNNING")
        self.assertEqual(kt.parse_kernel_status('yousa has status "KernelWorkerStatus.QUEUED"'), "QUEUED")

    def test_run_kaggle_cli_retries_transient_ssl(self):
        import subprocess

        fails = subprocess.CompletedProcess(args=[], returncode=1, stdout="", stderr="urllib3 SSLError: EOF occurred in violation of protocol")
        ok = subprocess.CompletedProcess(args=[], returncode=0, stdout="... KernelStatus.RUNNING\n", stderr="")
        with mock.patch.object(drv.subprocess, "run", side_effect=[fails, fails, ok]) as m, mock.patch.object(drv.time, "sleep") as s:
            out = drv.run_kaggle_cli(["kernels", "status", "a/b"], {}, check=False, retry_sleep=0.01)
            self.assertEqual(m.call_count, 3)
            self.assertTrue(s.called)
            self.assertIn("RUNNING", out)

    def test_wait_loop_treats_ssl_unknown_as_non_terminal(self):
        with (
            mock.patch.object(drv, "read_local_kaggle_env", return_value={"KAGGLE_USERNAME": "alice"}),
            mock.patch.object(drv, "print_status_once", side_effect=["UNKNOWN", "UNKNOWN", "RUNNING", "COMPLETE"]),
            mock.patch.object(drv, "download_kernel_output", return_value=None),
            mock.patch.object(drv.time, "sleep"),
        ):
            rc = drv.main(["--status", "--wait", "--poll-interval", "15"])
        self.assertEqual(rc, 0)


class KaggleScratchLayoutAndSingleGpuTest(unittest.TestCase):
    def test_heavy_paths_live_under_tmp_qk_work_not_kaggle_working(self):
        paths = kt.build_kaggle_paths({"run_dir": "/kaggle/working/qingka_full_vision_run"})
        self.assertEqual(paths["work"], Path("/kaggle/working"))
        self.assertEqual(paths["scratch"], Path("/tmp/qk_work"))
        for key in (
            "repo",
            "images_root",
            "data_dir",
            "run_dir",
            "logs",
            "hf_cache",
            "hf_assets",
            "training_pkg",
            "llama_cpp",
            "gguf_work",
        ):
            self.assertTrue(
                paths[key].as_posix().startswith("/tmp/qk_work/"),
                f"{key} must live in /tmp/qk_work, got {paths[key]}",
            )
        # Only compact logs/reports remain in /kaggle/working.
        self.assertEqual(paths["train_log"], Path("/kaggle/working/train.log"))
        self.assertEqual(paths["reports"], Path("/kaggle/working"))

    def test_driver_run_dir_and_single_gpu_cuda_visible_devices(self):
        paths = kt.build_kaggle_paths({"run_dir": "/tmp/qk_work/qingka_full_vision_run"})
        self.assertEqual(paths["run_dir"], Path("/tmp/qk_work/qingka_full_vision_run"))
        self.assertEqual(kt.TRAIN_CUDA_VISIBLE_DEVICES, "0")
        tpl_src = Path(kt.__file__).read_text(encoding="utf-8")
        self.assertIn('"CUDA_VISIBLE_DEVICES": TRAIN_CUDA_VISIBLE_DEVICES', tpl_src)
        # Training env must explicitly force GPU 0 to avoid DataParallel on T4 x2.
        train_section = tpl_src[tpl_src.index("env = os.environ.copy()") : tpl_src.index("subprocess.Popen")]
        self.assertIn('"CUDA_VISIBLE_DEVICES": TRAIN_CUDA_VISIBLE_DEVICES', train_section)
        # v6 must resume from the HF checkpoint-400 instead of restarting at step 0.
        self.assertIn('"QK_RESUME": "1"', train_section)
        # Unsloth's unsloth_compiled_cache/ must land in /tmp/qk_work, not /kaggle/working.
        popen_section = tpl_src[tpl_src.index("subprocess.Popen(") : tpl_src.index("rc = proc.wait()")]
        self.assertIn('cwd=str(paths["scratch"])', popen_section)
        drv_src = Path(drv.__file__).read_text(encoding="utf-8")
        self.assertIn('"run_dir": "/tmp/qk_work/qingka_full_vision_run"', drv_src)
        self.assertNotIn('"run_dir": "/kaggle/working/', drv_src)

    def test_copy_reports_to_output_skips_large_intermediates(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            run_dir = root / "run"
            run_dir.mkdir()
            (run_dir / "eval_report.json").write_text("{}", encoding="utf-8")
            (run_dir / "run_status.json").write_text("{}", encoding="utf-8")
            (run_dir / "artifacts.zip").write_bytes(b"x" * 1024)
            out = root / "working"
            copied = kt.copy_reports_to_output(
                [run_dir / "eval_report.json", run_dir / "run_status.json", run_dir / "missing.json"],
                out,
            )
            self.assertEqual(copied, ["eval_report.json", "run_status.json"])
            self.assertEqual(sorted(p.name for p in out.iterdir()), ["eval_report.json", "run_status.json"])


if __name__ == "__main__":
    unittest.main()
