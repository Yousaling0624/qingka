"""Offline unit tests for HF checkpoint sync/resume and the Colab training driver."""

from __future__ import annotations

import base64
import contextlib
import hashlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import urllib.error
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

import colab_train_driver as drv
import train_remote_vision as trv

FAKE_TOKEN = "hf_test_secret_token_1234567890abcdefghij"  # fake token for leak checks


class FakeHfApi:
    def __init__(self, private=False, files=None, sizes=None):
        self.private = private
        self.files = list(files or [])
        self.sizes = dict(sizes or {})
        self.create_calls = []
        self.update_settings_calls = []
        self.upload_folder_calls = []
        self.upload_file_calls = []
        self.delete_files_calls = []

    def create_repo(self, repo_id, repo_type="model", private=None, exist_ok=False, token=None):
        self.create_calls.append(
            {"repo_id": repo_id, "private": private, "exist_ok": exist_ok, "token": token}
        )
        self.private = bool(private)
        return SimpleNamespace()

    def update_repo_settings(self, repo_id, repo_type="model", private=None, token=None, **kw):
        self.update_settings_calls.append(
            {"repo_id": repo_id, "private": private, "token": token}
        )
        if private is not None:
            self.private = private

    def repo_info(self, repo_id, repo_type="model", token=None):
        return SimpleNamespace(id=repo_id, private=self.private)

    def list_repo_files(self, repo_id, repo_type="model", token=None):
        return list(self.files)

    def get_paths_info(self, repo_id, paths, repo_type="model", token=None, **kw):
        out = []
        for p in paths:
            if p in self.files:
                out.append(SimpleNamespace(path=p, size=self.sizes.get(p)))
        return out

    def upload_folder(self, folder_path, path_in_repo=None, **kwargs):
        self.upload_folder_calls.append({"folder_path": folder_path, "path_in_repo": path_in_repo, **kwargs})
        base = Path(folder_path)
        prefix = path_in_repo or ""
        for p in base.rglob("*"):
            if p.is_file():
                rel = f"{prefix}/{p.relative_to(base).as_posix()}" if prefix else p.relative_to(base).as_posix()
                if rel not in self.files:
                    self.files.append(rel)

    def upload_file(self, **kwargs):
        self.upload_file_calls.append(kwargs)
        path_in_repo = kwargs["path_in_repo"]
        if path_in_repo not in self.files:
            self.files.append(path_in_repo)
        src = kwargs["path_or_fileobj"]
        if isinstance(src, (str, Path)) and Path(src).is_file():
            self.sizes[path_in_repo] = Path(src).stat().st_size

    def delete_files(self, repo_id, delete_patterns, token=None, **kwargs):
        self.delete_files_calls.append(delete_patterns)
        keep = [f for f in self.files if not any(
            __import__("fnmatch").fnmatch(f, pat) for pat in delete_patterns
        )]
        self.files = keep


class TrainerCallbackContractTests(unittest.TestCase):
    def test_checkpoint_callback_has_full_trainer_callback_lifecycle(self):
        cb = trv.HFCheckpointCallback(repo_id="ns/public-repo", token=FAKE_TOKEN, api=FakeHfApi())
        for event in trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS:
            self.assertTrue(callable(getattr(cb, event, None)), f"missing {event}")
        # Trainer.__init__ invokes on_init_end immediately; must not raise AttributeError.
        with contextlib.redirect_stdout(io.StringIO()):
            cb.on_init_end(SimpleNamespace(), SimpleNamespace(global_step=0), None)
        self.assertIn("on_init_end", trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS)
        self.assertIn("on_train_begin", trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS)
        self.assertIn("on_step_end", trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS)
        self.assertIn("on_save", trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS)
        self.assertIn("on_log", trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS)

    def test_bind_trainer_callbacks_makes_real_subclass_and_preserves_on_save(self):
        class FakeTrainerCallback:
            pass

        for event in trv.TRAINER_CALLBACK_LIFECYCLE_EVENTS:
            setattr(FakeTrainerCallback, event, lambda self, *a, **k: None)

        orig = trv.HFCheckpointCallback
        self.addCleanup(setattr, trv, "HFCheckpointCallback", orig)
        bound = trv.bind_trainer_callbacks(FakeTrainerCallback)
        self.assertTrue(issubclass(bound, FakeTrainerCallback))
        self.assertTrue(issubclass(trv.HFCheckpointCallback, FakeTrainerCallback))
        cb = bound(repo_id="ns/public-repo", token=FAKE_TOKEN, api=FakeHfApi())
        self.assertIsInstance(cb, FakeTrainerCallback)
        result = cb.on_init_end(SimpleNamespace(), SimpleNamespace(global_step=0), None)
        self.assertIsNone(result)
        # Existing HF checkpoint behaviour still works on the rebound class.
        with tempfile.TemporaryDirectory() as tmp:
            ckpt = Path(tmp) / "checkpoint-50"
            ckpt.mkdir()
            (ckpt / "adapter_model.safetensors").write_bytes(b"w")
            api = FakeHfApi()
            cb = bound(repo_id="ns/public-repo", token=FAKE_TOKEN, api=api)
            with contextlib.redirect_stdout(io.StringIO()):
                cb.on_save(
                    SimpleNamespace(output_dir=tmp),
                    SimpleNamespace(global_step=50),
                    None,
                    checkpoint=str(ckpt),
                )
            self.assertEqual(len(api.upload_folder_calls), 1)
            self.assertEqual(api.upload_folder_calls[0]["path_in_repo"], "checkpoint-50")

    def test_main_imports_unsloth_before_transformers_and_binds_callbacks(self):
        src = Path(trv.__file__).read_text(encoding="utf-8")
        main_idx = src.index("def main():")
        top = src[:main_idx]
        self.assertNotIn("\nfrom transformers", top)
        self.assertNotIn("\nimport transformers", top)
        main_src = src[main_idx:]
        self.assertLess(main_src.index("import unsloth"), main_src.index("load_trainer_callback_base()"))
        self.assertLess(main_src.index("import unsloth"), main_src.index("from trl import"))
        self.assertIn("bind_trainer_callbacks(TrainerCallback)", main_src)
        self.assertIn("class ProgressCallback(TrainerCallback)", src)


class TorchDynamoBatchGuardTests(unittest.TestCase):
    def test_sft_config_drops_odd_tail_batch(self):
        src = Path(trv.__file__).read_text(encoding="utf-8")
        sft = src[src.index("args=SFTConfig(") : src.index("callbacks=(")]
        self.assertIn("dataloader_drop_last=True", sft)

    def test_dynamo_reset_runs_before_inference_generate(self):
        src = Path(trv.__file__).read_text(encoding="utf-8")
        eval_idx = src.index("FastVisionModel.for_inference(model)")
        self.assertLess(src.index("reset_torch_dynamo()"), eval_idx)
        self.assertIn("torch._dynamo.reset()", src)

    def test_reset_torch_dynamo_is_safe_when_torch_missing_or_raising(self):
        fake_ok = SimpleNamespace(_dynamo=SimpleNamespace(reset=lambda: None))
        with mock.patch.object(trv, "torch", fake_ok, create=True):
            self.assertTrue(trv.reset_torch_dynamo())

        def boom():
            raise RuntimeError("dynamo broken")

        fake_bad = SimpleNamespace(_dynamo=SimpleNamespace(reset=boom))
        with mock.patch.object(trv, "torch", fake_bad, create=True):
            self.assertFalse(trv.reset_torch_dynamo())
        with mock.patch.object(trv, "torch", None, create=True):
            self.assertFalse(trv.reset_torch_dynamo())


class TrainRemoteVisionHFTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_trv_hf_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)

    def test_default_repo_is_public_and_save_steps_default_50(self):
        self.assertFalse(trv.HF_CKPT_REPO.startswith("private:"))
        self.assertTrue(trv.HF_CKPT_REPO)
        src = Path(trv.__file__).read_text(encoding="utf-8")
        self.assertIn('"QK_SAVE_STEPS", "50"', src)
        self.assertNotIn(FAKE_TOKEN, src)

    def test_ensure_public_repo_creates_private_false_and_flips_existing_private(self):
        api = FakeHfApi(private=True)
        with mock.patch.object(trv, "hf_token", return_value=FAKE_TOKEN):
            trv.ensure_public_ckpt_repo(api, "ns/public-repo")
        self.assertEqual(api.create_calls[0]["private"], False)
        self.assertTrue(api.update_settings_calls)
        self.assertTrue(all(c["private"] is False for c in api.update_settings_calls))
        self.assertFalse(api.private)
        self.assertIn(FAKE_TOKEN, [c.get("token") for c in api.create_calls])

    def test_hf_checkpoint_callback_uploads_and_prunes(self):
        ckpt = self.tmp / "checkpoint-50"
        ckpt.mkdir()
        (ckpt / "adapter_model.safetensors").write_bytes(b"weights")
        api = FakeHfApi(files=["checkpoint-20/a", "checkpoint-40/b"])
        cb = trv.HFCheckpointCallback(repo_id="ns/public-repo", token=FAKE_TOKEN, api=api)
        buf = io.StringIO()
        state = SimpleNamespace(global_step=50)
        args = SimpleNamespace(output_dir=str(self.tmp))
        with contextlib.redirect_stdout(buf):
            cb.on_save(args, state, None, checkpoint=str(ckpt))
        out = buf.getvalue()
        self.assertIn("HF_CKPT_SYNCED step=50", out)
        self.assertNotIn(FAKE_TOKEN, out)
        self.assertEqual(len(api.upload_folder_calls), 1)
        self.assertEqual(api.upload_folder_calls[0]["path_in_repo"], "checkpoint-50")
        self.assertEqual(api.upload_folder_calls[0]["repo_id"], "ns/public-repo")
        self.assertEqual(len(api.delete_files_calls), 1)
        self.assertEqual(api.delete_files_calls[0], ["checkpoint-20/*"])

    def test_hf_checkpoint_callback_upload_failure_does_not_raise_and_redacts_token(self):
        ckpt = self.tmp / "checkpoint-50"
        ckpt.mkdir()

        class FailingApi(FakeHfApi):
            def upload_folder(self, **kwargs):
                raise RuntimeError(f"network failed with Authorization: Bearer {FAKE_TOKEN}")

        api = FailingApi()
        cb = trv.HFCheckpointCallback(repo_id="ns/public-repo", token=FAKE_TOKEN, api=api)
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            cb.on_save(
                SimpleNamespace(output_dir=str(self.tmp)),
                SimpleNamespace(global_step=50),
                None,
                checkpoint=str(ckpt),
            )
        out = buf.getvalue()
        self.assertIn("WARNING HF_CKPT_UPLOAD_FAILED", out)
        self.assertNotIn(FAKE_TOKEN, out)
        self.assertIn("REDACTED", out)

    def test_download_hf_checkpoint_from_remote_step_dir(self):
        api = FakeHfApi(files=["checkpoint-50/a", "checkpoint-100/b", "final/artifacts.zip"])

        def fake_snapshot(repo_id, repo_type, allow_patterns, local_dir, token):
            pattern = allow_patterns[0]
            step = int(pattern.split("/")[0].split("-")[1])
            dest = Path(local_dir) / f"checkpoint-{step}"
            dest.mkdir(parents=True, exist_ok=True)
            (dest / "trainer_state.json").write_text(json.dumps({"global_step": step}))
            (dest / "adapter_model.safetensors").write_bytes(b"w")
            return local_dir

        ckpt_dir = self.tmp / "ckpts"
        got = trv.download_hf_checkpoint(
            "ns/public-repo", ckpt_dir, token=FAKE_TOKEN, api=api, snapshot_fn=fake_snapshot
        )
        self.assertIsNotNone(got)
        self.assertTrue(got.endswith("checkpoint-100"))
        self.assertTrue((Path(got) / "trainer_state.json").is_file())
        self.assertEqual(trv.find_latest_local_checkpoint(ckpt_dir), Path(got))

    def test_download_hf_checkpoint_handles_empty_or_404_repo(self):
        api = FakeHfApi(files=[])
        self.assertIsNone(
            trv.download_hf_checkpoint("ns/public-repo", self.tmp / "c1", api=api, token="")
        )

        class NotFoundApi(FakeHfApi):
            def list_repo_files(self, **kwargs):
                raise RuntimeError("404 Repository Not Found")

        self.assertIsNone(
            trv.download_hf_checkpoint("ns/missing", self.tmp / "c2", api=NotFoundApi(), token="")
        )

    def test_upload_final_artifacts_uploads_to_final_folder(self):
        adapter = self.tmp / "lora_adapter"
        adapter.mkdir()
        (adapter / "adapter_model.safetensors").write_bytes(b"safe")
        (adapter / "adapter_config.json").write_text("{}")
        (self.tmp / "artifacts.zip").write_bytes(b"zip")
        (self.tmp / "run_status.json").write_text("{}")
        api = FakeHfApi()
        ok = trv.upload_final_artifacts(self.tmp, repo_id="ns/public-repo", token=FAKE_TOKEN, api=api)
        self.assertTrue(ok)
        self.assertEqual(api.upload_folder_calls[0]["path_in_repo"], "final/lora_adapter")
        paths = {c["path_in_repo"] for c in api.upload_file_calls}
        self.assertIn("final/artifacts.zip", paths)
        self.assertTrue(all(c["private"] is False for c in api.create_calls))


class FakeRunner:
    """Simulates `git`, `colab` and `sleep` commands for driver tests."""

    def __init__(self):
        self.calls = []
        self.exec_outputs = []  # queue of stdout strings or callables(code) -> str|CompletedProcess
        self.new_fails_times = 0
        self.download_fail = False

    def __call__(self, cmd, **kwargs):
        self.calls.append({"cmd": list(cmd), "input": kwargs.get("input"), "env": kwargs.get("env")})
        if cmd[0] == "git":
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")
        if cmd[0] == "colab":
            sub = cmd[1] if len(cmd) > 1 else ""
            if sub == "sessions":
                return subprocess.CompletedProcess(cmd, 0, stdout="[qingka-db-lora] ep | Hardware: T4\n", stderr="")
            if sub == "new":
                if self.new_fails_times > 0:
                    self.new_fails_times -= 1
                    return subprocess.CompletedProcess(cmd, 1, stdout="", stderr="503 busy")
                return subprocess.CompletedProcess(cmd, 0, stdout="READY", stderr="")
            if sub == "exec":
                code = kwargs.get("input") or ""
                val = self.exec_outputs.pop(0) if self.exec_outputs else "PS_ALIVE 1\nGPU_MEM 10/15"
                if callable(val):
                    val = val(code)
                if isinstance(val, subprocess.CompletedProcess):
                    return val
                return subprocess.CompletedProcess(cmd, 0, stdout=str(val), stderr="")
            if sub == "upload":
                return subprocess.CompletedProcess(cmd, 0, stdout="ok", stderr="")
            if sub == "download":
                local = Path(cmd[-1])
                if self.download_fail:
                    return subprocess.CompletedProcess(cmd, 1, stdout="", stderr="download failed")
                local.parent.mkdir(parents=True, exist_ok=True)
                if str(cmd[-2]).endswith(".zip"):
                    import zipfile

                    with zipfile.ZipFile(local, "w") as zf:
                        zf.writestr("run_status.json", json.dumps({"steps": 100, "train_loss": 0.4}))
                else:
                    local.write_bytes(b"downloaded")
                return subprocess.CompletedProcess(cmd, 0, stdout="ok", stderr="")
        return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")


class ColabDriverTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_driver_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)
        (self.tmp / "data").mkdir()
        self.runner = FakeRunner()
        self.hf_api = FakeHfApi()
        self.downloads = []

    def make_driver(self, **overrides):
        cfg = drv.DriverConfig(
            session_name="test-session",
            hf_ckpt_repo="ns/public-repo",
            hf_token=FAKE_TOKEN,
            data_dir=self.tmp / "data",
            images_zip=self.tmp / "images.zip",
            log_path=self.tmp / "logs" / "driver.log",
            colab_bin="colab",
            heartbeat_interval=0.0,
            max_reconnects=overrides.pop("max_reconnects", 2),
        )
        deps = drv.DriverDeps(
            runner=self.runner,
            sleep=lambda s: None,
            hf_api_factory=lambda token: self.hf_api,
            uploader_factory=lambda s, log: SimpleNamespace(upload_file=lambda l, r: None),
        )
        return drv.ColabDriver(cfg, deps)

    def test_ensure_public_hf_uses_private_false(self):
        self.hf_api.private = True
        d = self.make_driver()
        d.ensure_public_hf()
        self.assertEqual(self.hf_api.create_calls[0]["private"], False)
        self.assertFalse(self.hf_api.private)

    def test_token_never_leaks_to_logs_argv_or_exceptions(self):
        d = self.make_driver()
        d._log_file = io.StringIO()

        def token_script(code):
            # Token is encoded in stdin code (chunked base64), never as raw token string.
            self.assertNotIn(FAKE_TOKEN, code)
            return "TOKEN_FILE_WRITTEN True"

        self.runner.exec_outputs.append(token_script)
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            d.write_remote_token_file()
        log_content = d._log_file.getvalue()
        self.assertNotIn(FAKE_TOKEN, buf.getvalue())
        self.assertNotIn(FAKE_TOKEN, log_content)
        for call in self.runner.calls:
            for arg in call["cmd"]:
                self.assertNotIn(FAKE_TOKEN, str(arg))

    def test_find_colab_cli_and_token_loading(self):
        fake_local = self.tmp / ".local" / "bin" / "colab.exe"
        fake_local.parent.mkdir(parents=True)
        fake_local.write_text("exe")
        with mock.patch.dict(os.environ, {"QK_COLAB_BIN": ""}, clear=False):
            with mock.patch("shutil.which", return_value=None), mock.patch("pathlib.Path.home", return_value=self.tmp):
                got = drv.find_colab_cli()
                self.assertIn("colab.exe", got)
        tfile = self.tmp / "hf_token"
        tfile.write_text("  secret-from-file  \n")
        self.assertEqual(drv.read_hf_token(env={}, token_file=tfile), "secret-from-file")
        self.assertEqual(drv.read_hf_token(env={"HF_TOKEN": " env-tok "}, token_file=tfile), "env-tok")

    def test_part_upload_plan_skips_already_uploaded_parts(self):
        plan = drv.part_upload_plan(
            {"part_0000.bin": 100, "part_0001.bin": 50},
            3,
            [100, 100, 40],
        )
        self.assertEqual(plan, [1, 2])  # part 0 size matched, part 1 size mismatched, part 2 missing

    def test_parse_status_output_and_heartbeat_summary(self):
        sample = (
            "[QK] step=120/672 loss=0.5321 epoch=0.4 lr=1.8e-4\n"
            "[QK] HF_CKPT_SYNCED step=100 repo=ns/public-repo\n"
            "PS_ALIVE 1\n"
            "GPU_MEM 11000 MiB, 15360 MiB\n"
        )
        info = drv.parse_status_output(sample)
        self.assertEqual(info["step"], 120)
        self.assertEqual(info["total_steps"], 672)
        self.assertAlmostEqual(info["loss"], 0.5321)
        self.assertTrue(info["process_alive"])
        self.assertFalse(info.get("done", False))

        info_done = drv.parse_status_output("[QK] ALL_DONE total_min=90\nPS_ALIVE 0\n")
        self.assertTrue(info_done["done"])
        self.assertFalse(info_done["process_alive"])

    def test_heartbeat_flushes_line_to_stdout_and_log_file(self):
        d = self.make_driver()
        d.cfg.log_path.parent.mkdir(parents=True, exist_ok=True)
        d._log_file = d.cfg.log_path.open("a", encoding="utf-8")
        self.addCleanup(d.close)
        self.runner.exec_outputs.append(
            "[QK] step=51/672 loss=0.77\nPS_ALIVE 1\nGPU_MEM 9000 MiB, 15360 MiB\n"
        )
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            hb = d.check_heartbeat()
            d.log("[heartbeat] " + hb["summary"])
        out = buf.getvalue()
        self.assertIn("step=51/672", out)
        self.assertIn("loss=0.77", out)
        self.assertIn("9000 MiB", out)
        logged = d.cfg.log_path.read_text(encoding="utf-8")
        self.assertIn("step=51/672", logged)

    def test_download_final_uses_colab_when_available(self):
        d = self.make_driver()
        out = d.download_final()
        self.assertTrue((out / "artifacts.zip").is_file())
        self.assertTrue((out / "lora_adapter" / "adapter_model.safetensors").is_file())
        self.assertTrue((out / "lora_adapter" / "adapter_config.json").is_file())

    def test_download_final_falls_back_to_hf_when_colab_download_fails(self):
        self.runner.download_fail = True

        # Stub huggingface_hub.hf_hub_download via sys.modules
        def fake_hf_download(repo_id, repo_type, filename, token):
            self.downloads.append((repo_id, filename, token))
            p = self.tmp / ("hf_" + filename.replace("/", "_"))
            if filename.endswith(".zip"):
                import zipfile

                with zipfile.ZipFile(p, "w") as zf:
                    zf.writestr("run_status.json", json.dumps({"steps": 672, "train_loss": 0.5}))
            elif filename.endswith(".json"):
                p.write_text("{}", encoding="utf-8")
            else:
                p.write_bytes(b"hf weights")
            return str(p)

        fake_module = SimpleNamespace(hf_hub_download=fake_hf_download)
        d = self.make_driver()
        buf = io.StringIO()
        with mock.patch.dict("sys.modules", {"huggingface_hub": fake_module}):
            with contextlib.redirect_stdout(buf):
                out = d.download_final()
        self.assertEqual(len(self.downloads), 3)
        self.assertTrue(all(x[0] == "ns/public-repo" for x in self.downloads))
        self.assertTrue(all(x[2] == FAKE_TOKEN for x in self.downloads))
        self.assertTrue((out / "lora_adapter" / "adapter_model.safetensors").is_file())
        self.assertIn("HF fallback", buf.getvalue())

    def test_disconnect_reconnects_and_resumes_until_all_done(self):
        d = self.make_driver(max_reconnects=3)
        (self.tmp / "data" / "train.jsonl").write_text('{"id":1}\n', encoding="utf-8")
        state = {"launches": 0, "session_lost_once": False, "beats": 0}

        orig_exec = d._exec_code

        def fake_exec(code, timeout=None, check=True):
            if "expected = json.loads" in code:
                return "DATA_PRESENT"
            if "IMAGES_COUNT" in code:
                return "IMAGES_COUNT 2079\nIMAGES_OK"
            if "NEED_INSTALL" in code:
                return "ENV_OK"
            if "DIRS_OK" in code:
                return "DIRS_OK"
            if "base64.b64decode" in code:
                return "TOKEN_FILE_WRITTEN True"
            if "LAUNCHED pid=" in code:
                state["launches"] += 1
                return "LAUNCHED pid=1234"
            if "LORA_OK" in code:
                return "LORA_OK"
            if "nvidia-smi" in code:  # heartbeat
                state["beats"] += 1
                if state["beats"] == 1:
                    raise drv.SessionLostError("HTTP 404 Session appears to be lost (404/401). Cleaning up.")
                return "[QK] step=55/672 loss=0.6\nPS_ALIVE 1\nGPU_MEM 10/15\n[QK] ALL_DONE total_min=80"
            return orig_exec(code, timeout=timeout, check=check)

        d._exec_code = fake_exec

        def dl(r, l):
            l.parent.mkdir(parents=True, exist_ok=True)
            if str(r).endswith(".zip"):
                import zipfile

                with zipfile.ZipFile(l, "w") as zf:
                    zf.writestr("run_status.json", json.dumps({"steps": 672}))
            else:
                l.write_bytes(b"ok")
            return True

        d._download_remote = dl

        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            rc = d.run()
        out = buf.getvalue()
        self.assertEqual(rc, 0)
        self.assertEqual(state["launches"], 2, "should relaunch once after session loss")
        self.assertIn("rebuilding session and resuming from HF checkpoint", out)
        self.assertNotIn(FAKE_TOKEN, out)

    def test_launch_training_uses_non_4bit_base_and_resume_env(self):
        d = self.make_driver()
        captured = {}

        def fake_exec(code, timeout=None, check=True):
            captured["code"] = code
            return "LAUNCHED pid=99"

        d._exec_code = fake_exec
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            d.launch_training()
        code = captured["code"]
        self.assertIn('"QK_LOAD_IN_4BIT": "0"', code)
        self.assertIn('"QK_RESUME": "1"', code)
        self.assertIn('"QK_SAVE_STEPS": "50"', code)
        self.assertIn('"QK_EPOCHS": "2"', code)
        self.assertIn(drv.BASE_MODEL_ID, code)
        self.assertIn("--language-only-lora", code)
        self.assertIn(self.hf_token_placeholder(), code)
        self.assertNotIn(FAKE_TOKEN, buf.getvalue())

    def hf_token_placeholder(self):
        return "ns/public-repo"

    def test_max_reconnects_exhausted_returns_nonzero(self):
        d = self.make_driver(max_reconnects=2)
        calls = {"n": 0}

        def always_lost(force_new=False):
            calls["n"] += 1
            raise drv.SessionLostError("404 session lost")

        d.ensure_session = always_lost
        with contextlib.redirect_stdout(io.StringIO()):
            rc = d.run()
        self.assertEqual(rc, 2)
        self.assertEqual(calls["n"], 3)  # initial attempt + 2 reconnects


class UploadResilienceTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_upload_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)
        (self.tmp / "data").mkdir()

    def make_driver(self):
        cfg = drv.DriverConfig(
            session_name="test-session",
            hf_ckpt_repo="ns/public-repo",
            data_dir=self.tmp / "data",
            images_zip=self.tmp / "images.zip",
            log_path=self.tmp / "driver.log",
        )
        sleeps = []
        deps = drv.DriverDeps(sleep=lambda s: sleeps.append(s))
        d = drv.ColabDriver(cfg, deps)
        return d, sleeps

    def test_upload_small_retries_timeout_errors_then_succeeds(self):
        f = self.tmp / "tiny.json"
        f.write_bytes(b'{"a": 1}')
        d, _ = self.make_driver()
        outputs = [
            subprocess.CompletedProcess([], 1, stdout="", stderr="Connection aborted. TimeoutError('The write operation timed out')"),
            subprocess.TimeoutExpired(cmd=["colab"], timeout=300),
            subprocess.CompletedProcess([], 0, stdout="ok", stderr=""),
        ]
        def run_colab(*a, **kw):
            val = outputs.pop(0)
            if isinstance(val, Exception):
                raise val
            return val

        d._run_colab = run_colab
        d._upload_small(f, "/content/tiny.json")
        self.assertEqual(outputs, [])

    def test_upload_small_non_retryable_error_fails_without_retry(self):
        f = self.tmp / "tiny.json"
        f.write_bytes(b'{"a": 1}')
        d, _ = self.make_driver()
        calls = []

        def fail_runner(*a, **kw):
            calls.append(1)
            return subprocess.CompletedProcess([], 1, stdout="", stderr="401 unauthorized")

        d._run_colab = fail_runner
        with self.assertRaises(drv.SessionLostError):
            d._upload_small(f, "/content/tiny.json")
        self.assertEqual(len(calls), 1)

    def test_upload_small_over_2mb_uses_chunked_and_assembles(self):
        f = self.tmp / "big.bin"
        payload = b"x" * (2 * 1024 * 1024 + 123)
        f.write_bytes(payload)
        d, _ = self.make_driver()
        uploaded = []

        class FakeUploader:
            def upload_file(self, local, remote):
                uploaded.append((Path(local).name, remote))

        assembled = {}

        def fake_exec(code, timeout=None, check=True):
            assembled["code"] = code
            # Execute remote assembly snippet locally to verify merge logic.
            tmp_parts = self.tmp / "parts"
            tmp_parts.mkdir(exist_ok=True)
            part_files = []
            for i in range(0, len(payload), drv.PART_SIZE_BYTES):
                p = tmp_parts / f"part_{i}.bin"
                p.write_bytes(payload[i : i + drv.PART_SIZE_BYTES])
                part_files.append(str(p))
            meta = tmp_parts / "meta.json"
            meta.write_text(json.dumps({
                "target": str(tmp_parts / "merged.bin"),
                "size": len(payload),
                "sha256": hashlib.sha256(payload).hexdigest(),
                "parts": part_files,
            }))
            code_local = (
                code.replace(remote_meta_path(), repr(str(meta)))
                .replace(repr("/content/big.bin"), repr(str(tmp_parts / "merged.bin")))
            )
            with contextlib.redirect_stdout(io.StringIO()):
                exec(compile(code_local, "<assemble>", "exec"), {})
            return "ASSEMBLED_OK 2097271"

        d._get_uploader = lambda: FakeUploader()
        d._exec_code = fake_exec
        # Keep small threshold routing testable
        d._upload_small(f, "/content/big.bin")
        self.assertEqual(uploaded, [("big.bin", "/content/big.bin")])
        self.assertIn('expected_sha', assembled["code"])

    def test_ensure_data_packs_only_allowlisted_json_gzip_and_extracts_with_tar_xzf(self):
        import tarfile

        data_dir = self.tmp / "data"
        for name in drv.DATA_FILES:
            (data_dir / name).write_text('{"k": 1}\n', encoding="utf-8")
        (data_dir / "driver.log").write_text("log", encoding="utf-8")
        (data_dir / "extra.tmp.json").write_text("{}", encoding="utf-8")
        (data_dir / "_scratch").mkdir()
        (data_dir / "_scratch" / "big.json").write_text("{}", encoding="utf-8")

        d, _ = self.make_driver()
        uploaded_paths = []
        exec_codes = []

        def fake_exec(code, timeout=None, check=True):
            exec_codes.append(code)
            if "DATA_PRESENT" in code or "expected = json.loads" in code:
                return "DATA_MISSING"
            if "IMAGES_COUNT" in code:
                return "IMAGES_COUNT 3000\nIMAGES_OK"
            return "DATA_EXTRACTED"

        d._exec_code = fake_exec

        def fake_upload(local, remote):
            # Copy archive before ensure_data deletes it in finally.
            saved = self.tmp / "captured.tar.gz"
            saved.write_bytes(Path(local).read_bytes())
            uploaded_paths.append((saved, remote))

        d._upload_small = fake_upload
        d.ensure_data()
        self.assertEqual(uploaded_paths[0][1], "/content/db_lora_data.tar.gz")
        with tarfile.open(uploaded_paths[0][0], mode="r:gz") as tf:
            self.assertEqual(sorted(tf.getnames()), sorted(drv.DATA_FILES))
        self.assertTrue(any("tar" in c and "-xzf" in c for c in exec_codes))

    def test_part_uploader_retries_put_on_timeout(self):
        import sys

        put_calls = []

        class FakeResp:
            status = 201

            def __init__(self, body=b"{}"):
                self._body = body

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self):
                return self._body

        def fake_urlopen(req, timeout=None):
            if req.get_method() == "GET":
                return FakeResp(b'{"type": "directory", "content": []}')
            put_calls.append((req.get_method(), req.full_url, timeout))
            if len(put_calls) < 4:
                raise TimeoutError("The write operation timed out")
            return FakeResp()

        pu = drv.PartUploader(SimpleNamespace(url="https://example", token="tok"), sleep=lambda s: None)
        with mock.patch.object(drv.urllib.request, "urlopen", side_effect=fake_urlopen):
            pu.put_bytes("/content/a.bin", b"hello")
        self.assertEqual(len(put_calls), 4)
        self.assertEqual(drv.PART_SIZE_BYTES, 2 * 1024 * 1024)
        self.assertFalse(drv.is_retryable_upload_error("HTTP 401 unauthorized"))
        self.assertTrue(drv.is_retryable_upload_error("Connection aborted, ConnectionResetError"))

    def test_part_uploader_creates_parent_dirs_so_subdir_put_succeeds(self):
        """Regression: PUT into missing `<file>.parts/` used to return HTTP 500 [Errno 2]."""
        dirs = {"/content"}
        files = {}
        directory_puts = []

        def fake_urlopen(req, timeout=None):
            from urllib.parse import urlparse

            method = req.get_method()
            path = "/" + urlparse(req.full_url).path.split("/api/contents/", 1)[1]
            if method == "GET":
                if path in files:
                    body = json.dumps({"type": "file", "name": path.rsplit("/", 1)[-1], "size": len(files[path])}).encode()
                    return _HttpResponse(200, body)
                if path in dirs:
                    body = json.dumps({"type": "directory", "content": []}).encode()
                    return _HttpResponse(200, body)
                raise urllib.error.HTTPError(req.full_url, 404, "Not Found", {}, io.BytesIO(b"{}"))
            if method == "PUT":
                payload = json.loads(req.data.decode("utf-8"))
                parent = path.rsplit("/", 1)[0] or "/"
                if parent not in dirs:
                    # Exact failure observed on Colab before the fix:
                    raise urllib.error.HTTPError(
                        req.full_url,
                        500,
                        "Internal Server Error",
                        {},
                        io.BytesIO(
                            json.dumps(
                                {"message": f"Unexpected error while saving file: {path.strip('/')} [Errno 2] No such file or directory"}
                            ).encode()
                        ),
                    )
                if payload.get("type") == "directory":
                    directory_puts.append(path)
                    dirs.add(path)
                    return _HttpResponse(201, b"{}")
                files[path] = base64.b64decode(payload["content"])
                return _HttpResponse(201, b"{}")

            raise AssertionError(f"unexpected method {method}")

        pu = drv.PartUploader(
            SimpleNamespace(url="https://fake-colab", token="tok"),
            sleep=lambda s: None,
        )
        with mock.patch.object(drv.urllib.request, "urlopen", side_effect=fake_urlopen):
            pu.put_bytes("/content/vision_images.zip.parts/part_0000.bin", b"abc")
            # Cached dir is not re-PUT on subsequent parts.
            pu.put_bytes("/content/vision_images.zip.parts/part_0001.bin", b"defg")

        self.assertEqual(files["/content/vision_images.zip.parts/part_0000.bin"], b"abc")
        self.assertEqual(files["/content/vision_images.zip.parts/part_0001.bin"], b"defg")
        self.assertEqual(
            directory_puts, ["/content/vision_images.zip.parts"]
        )

    def test_upload_chunked_creates_parts_dir_and_assembles(self):
        payload = b"y" * (drv.PART_SIZE_BYTES + 321)
        local = self.tmp / "mid.bin"
        local.write_bytes(payload)
        d, _ = self.make_driver()
        uploaded = []

        class FakeUploader:
            def upload_file(self, l, remote):
                uploaded.append((Path(l).name, remote, local.read_bytes()))

        def fake_exec(code, timeout=None, check=True):
            parts_root = self.tmp / "vm"
            parts_root.mkdir(exist_ok=True)
            part_files = []
            for i, off in enumerate(range(0, len(payload), drv.PART_SIZE_BYTES)):
                pf = parts_root / f"part_{i:04d}.bin"
                pf.write_bytes(payload[off : off + drv.PART_SIZE_BYTES])
                part_files.append(str(pf))
            meta = self.tmp / "meta.json"
            meta.write_text(
                json.dumps(
                    {
                        "target": str(parts_root / "target.bin"),
                        "size": len(payload),
                        "sha256": hashlib.sha256(payload).hexdigest(),
                        "parts": part_files,
                    }
                )
            )
            code_local = (
                code.replace(repr("/content/mid.bin.parts.json"), repr(str(meta)))
                .replace(repr("/content/mid.bin"), repr(str(parts_root / "target.bin")))
            )
            with contextlib.redirect_stdout(io.StringIO()):
                exec(compile(code_local, "<assemble>", "exec"), {})
            return "ASSEMBLED_OK"

        d._get_uploader = lambda: FakeUploader()
        d._exec_code = fake_exec
        d._upload_small(local, "/content/mid.bin")
        self.assertEqual(uploaded, [("mid.bin", "/content/mid.bin", payload)])


class _HttpResponse:
    def __init__(self, status, body):
        self.status = status
        self._body = body

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def read(self):
        return self._body


class EnsureImagesViaHfTests(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory(prefix="qk_hf_images_test_")
        self.addCleanup(self._td.cleanup)
        self.tmp = Path(self._td.name)
        (self.tmp / "data").mkdir()
        self.data_dir = self.tmp / "data"
        (self.data_dir / "train.jsonl").write_text('{"id":1}\n', encoding="utf-8")

        import zipfile

        self.zip_path = self.tmp / "vision_images.zip"
        with zipfile.ZipFile(self.zip_path, "w") as zf:
            for i in range(3):
                zf.writestr(f"imgs/img_{i}.jpg", b"\xff\xd8fake")
        self.zip_size = self.zip_path.stat().st_size

        self.hf_api = FakeHfApi(private=False, files=[], sizes={})
        self.uploads_via_parts = []

        def fake_uploader_factory(s, log):
            def upload_file(l, r):
                self.uploads_via_parts.append((str(l), r))

            return SimpleNamespace(upload_file=upload_file)

        self.deps = drv.DriverDeps(
            sleep=lambda s: None,
            hf_api_factory=lambda token: self.hf_api,
            uploader_factory=fake_uploader_factory,
        )
        self.cfg = drv.DriverConfig(
            session_name="test-session",
            hf_ckpt_repo="ns/public-repo",
            hf_token=FAKE_TOKEN,
            data_dir=self.data_dir,
            images_zip=self.zip_path,
            log_path=self.tmp / "driver.log",
        )

    def _make_driver_with_hf_download(self):
        """Driver whose VM `hf_hub_download` writes into a simulated VM disk."""
        vm_root = self.tmp / "vm_disk"
        self.current_vm_root = vm_root
        d = drv.ColabDriver(self.cfg, self.deps)
        real_zip = self.zip_path.read_bytes()

        def fake_exec(code, timeout=None, check=True):
            if "DATA_PRESENT" in code or "expected = json.loads" in code:
                return "DATA_PRESENT"
            if "IMAGES_COUNT" in code:
                return "IMAGES_COUNT 10\nIMAGES_MISSING"
            if "hf_hub_download" in code and "IMAGES_HF_OK" in code:
                vm_root = self.current_vm_root
                code_local = (
                    code.replace("/content/vision_images", str(vm_root / "vision_images").replace("\\", "\\\\"))
                    .replace("/content/.hf_images_cache", str(vm_root / "hf_cache").replace("\\", "\\\\"))
                    .replace("/content/vision_images.zip", str(vm_root / "vision_images.zip").replace("\\", "\\\\"))
                )
                # Wrap fake download to write actual zip bytes into local_dir.
                def dl(**kw):
                    self.assertEqual(kw["repo_id"], "ns/public-repo")
                    self.assertEqual(kw["filename"], "dataset/vision_images.zip")
                    self.assertEqual(kw["repo_type"], "model")
                    self.assertEqual(kw["token"], FAKE_TOKEN)
                    cache_dir = Path(kw["local_dir"])
                    cache_dir.mkdir(parents=True, exist_ok=True)
                    dest = cache_dir / "dataset_vision_images.zip"
                    dest.write_bytes(real_zip)
                    self.hf_download_calls.append((kw["repo_id"], kw["filename"]))
                    return str(dest)

                mod = SimpleNamespace(hf_hub_download=dl)
                buf = io.StringIO()
                with mock.patch.dict("sys.modules", {"huggingface_hub": mod}):
                    with contextlib.redirect_stdout(buf):
                        exec(compile(code_local, "<hf_pull>", "exec"), {})
                out = buf.getvalue()
                self.hf_exec_logs.append(out.strip())
                return out
            raise AssertionError(f"unexpected exec code: {code[:120]}")

        self.hf_download_calls = []
        self.hf_exec_logs = []
        d._exec_code = fake_exec
        d.ensure_public_hf()
        return d, vm_root

    def test_ensure_data_idempotent_hf_upload_and_remote_hf_hub_download(self):
        d, vm_root = self._make_driver_with_hf_download()
        with contextlib.redirect_stdout(io.StringIO()):
            d.ensure_data()
            # Second run simulates a fresh Colab VM (fresh disk) reusing HF file.
            self.current_vm_root = self.tmp / "vm_disk2"
            vm_root2 = self.current_vm_root
            d.ensure_data()

        # Only uploaded ONCE to HF despite two VMs pulling it.
        self.assertEqual(len(self.hf_api.upload_file_calls), 1)
        up = self.hf_api.upload_file_calls[0]
        self.assertEqual(up["path_in_repo"], "dataset/vision_images.zip")
        self.assertEqual(up["repo_id"], "ns/public-repo")
        self.assertTrue(all(c["private"] is False for c in self.hf_api.create_calls))
        self.assertFalse(self.hf_api.private)
        self.assertEqual(self.hf_api.sizes["dataset/vision_images.zip"], self.zip_size)

        # Zero bytes sent via Colab Parts uploader for the zip.
        self.assertEqual(self.uploads_via_parts, [])
        self.assertEqual(len(self.hf_download_calls), 2)
        self.assertTrue((vm_root / "vision_images" / "imgs" / "img_0.jpg").is_file())
        self.assertTrue((vm_root2 / "vision_images" / "imgs" / "img_0.jpg").is_file())
        self.assertTrue(self.hf_exec_logs[0].startswith("IMAGES_HF_OK"))
        self.assertIn(str(self.zip_size), self.hf_exec_logs[0])

    def test_ensure_images_zip_on_hf_reuploads_when_remote_size_differs(self):
        self.hf_api.files.append(drv.HF_IMAGES_ZIP_PATH)
        self.hf_api.sizes[drv.HF_IMAGES_ZIP_PATH] = 123
        d = drv.ColabDriver(self.cfg, self.deps)
        size, uploaded_now = d.ensure_images_zip_on_hf()
        self.assertEqual(size, self.zip_size)
        self.assertTrue(uploaded_now)
        self.assertEqual(len(self.hf_api.upload_file_calls), 1)
        self.assertEqual(self.hf_api.sizes[drv.HF_IMAGES_ZIP_PATH], self.zip_size)

    def test_ensure_images_via_hf_code_never_leaks_token_on_failure(self):
        cfg = drv.DriverConfig(
            session_name="test-session",
            hf_ckpt_repo="ns/public-repo",
            hf_token=FAKE_TOKEN,
            data_dir=self.data_dir,
            images_zip=self.zip_path,
            log_path=self.tmp / "driver.log",
        )
        d = drv.ColabDriver(cfg, drv.DriverDeps(sleep=lambda s: None))
        d._exec_code = lambda code, timeout=None, check=True: f"Error: 401 invalid token {FAKE_TOKEN}"
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            with self.assertRaises(drv.ColabError) as ctx:
                d.ensure_images_via_hf(self.zip_size)
        self.assertNotIn(FAKE_TOKEN, str(ctx.exception))
        self.assertNotIn(FAKE_TOKEN, buf.getvalue())


def remote_meta_path():
    return "'/content/big.bin.parts.json'"


class RepoPathConstantsTests(unittest.TestCase):
    def test_repo_root_and_tools_dir_point_into_repository(self):
        repo_root = Path(drv.__file__).resolve().parents[2]
        self.assertEqual(drv.REPO_ROOT, repo_root)
        self.assertEqual(drv.ROOT, repo_root)
        self.assertEqual(drv.TOOLS_DIR, repo_root / "tools" / "food_lora")
        self.assertTrue((drv.TOOLS_DIR / "train_remote_vision.py").is_file())
        self.assertTrue((drv.REPO_ROOT / "assets" / "seed_foods.json").is_file())
        self.assertTrue(drv.DATA_DIR_LOCAL.is_dir())
        self.assertTrue(drv.IMAGES_ZIP_LOCAL.is_file())
        for rel_local, _ in drv.REPO_ASSETS:
            self.assertTrue((drv.REPO_ROOT / rel_local).is_file(), rel_local)




class FullModalityTrainAndDriverTests(unittest.TestCase):
    def test_train_remote_vision_flags(self):
        env_backup = {k: os.environ.get(k) for k in ("QK_FINETUNE_VISION", "QK_LANGUAGE_ONLY_LORA")}
        try:
            os.environ.pop("QK_FINETUNE_VISION", None)
            os.environ.pop("QK_LANGUAGE_ONLY_LORA", None)
            args = trv.parse_args(["--finetune-vision-layers"])
            self.assertTrue(args.finetune_vision_layers)
            self.assertFalse(trv.resolve_language_only(args))

            args_def = trv.parse_args([])
            self.assertFalse(args_def.finetune_vision_layers)
            self.assertFalse(trv.resolve_language_only(args_def))  # legacy default keeps vision layers on

            os.environ["QK_FINETUNE_VISION"] = "1"
            args_env = trv.parse_args([])
            self.assertTrue(args_env.finetune_vision_layers)
            self.assertFalse(trv.resolve_language_only(args_env))
        finally:
            for k, v in env_backup.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v

    def test_driver_finetune_vision_cli_defaults_and_launch(self):
        args = drv.parse_args(["--finetune-vision", "--data-dir", "/tmp/d", "--images-zip", "/tmp/i.zip"])
        self.assertTrue(args.finetune_vision)
        self.assertIsNone(args.hf_ckpt_repo)

        with mock.patch.object(sys, "argv", ["prog", "--finetune-vision", "--check-hf-only"]), \
             mock.patch.object(drv, "read_hf_token", return_value="fake-tok"), \
             mock.patch.object(drv, "find_colab_cli", return_value="colab"), \
             mock.patch.object(drv.ColabDriver, "ensure_public_hf", return_value=None), \
             mock.patch("builtins.print"):
            # Capture cfg by intercepting ColabDriver constructor.
            captured = {}
            orig_init = drv.ColabDriver.__init__

            def cap_init(self, cfg, deps=None):
                captured["cfg"] = cfg
                orig_init(self, cfg, deps)

            with mock.patch.object(drv.ColabDriver, "__init__", cap_init):
                drv.main(["--finetune-vision", "--check-hf-only"])
        cfg = captured["cfg"]
        self.assertTrue(cfg.finetune_vision)
        self.assertEqual(cfg.hf_ckpt_repo, drv.FULL_VISION_HF_CKPT_REPO)
        self.assertTrue(cfg.hf_ckpt_repo.endswith("qingka-food-vision-2b-lora-full"))

        # Launch passes QK_FINETUNE_VISION=1 and --finetune-vision-layers (not --language-only-lora).
        _td = tempfile.TemporaryDirectory(prefix="qk_full_launch_")
        self.addCleanup(_td.cleanup)
        tmp = Path(_td.name)
        runner = FakeRunner()
        deps = drv.DriverDeps(runner=runner, sleep=lambda s: None, hf_api_factory=lambda t: FakeHfApi())
        cfg2 = drv.DriverConfig(
            session_name="s", hf_ckpt_repo=drv.FULL_VISION_HF_CKPT_REPO, hf_token="",
            data_dir=tmp, images_zip=tmp / "i.zip", log_path=tmp / "d.log",
            finetune_vision=True,
        )
        d = drv.ColabDriver(cfg2, deps)
        captured_code = {}

        def fake_exec(code, timeout=None, check=True):
            captured_code["code"] = code
            return "LAUNCHED pid=1"

        d._exec_code = fake_exec
        with contextlib.redirect_stdout(io.StringIO()):
            d.launch_training()
        code = captured_code["code"]
        self.assertIn('"QK_FINETUNE_VISION": "1"', code)
        self.assertIn('"QK_LANGUAGE_ONLY_LORA": "0"', code)
        self.assertIn("--finetune-vision-layers", code)
        self.assertNotIn("language-only-lora", code)
        self.assertIn(drv.REMOTE_RUN_DIR_FULL_VISION, cfg2.remote_run_dir)
        self.assertIn(drv.REMOTE_RUN_DIR_FULL_VISION, code)
        self.assertIn("expandable_segments:True", code)

    def test_full_vision_session_isolated_from_db_lora_session(self):
        captured = []

        def fake_run(self):
            captured.append(self.cfg)
            return 0

        with mock.patch("builtins.print"), \
             mock.patch.object(drv, "read_hf_token", return_value="fake-tok"), \
             mock.patch.object(drv, "find_colab_cli", return_value="colab"), \
             mock.patch.object(drv.ColabDriver, "run", fake_run):
            drv.main(["--finetune-vision"])
            drv.main([])
        self.assertEqual(captured[0].session_name, drv.FULL_VISION_SESSION)
        self.assertEqual(captured[0].hf_ckpt_repo, drv.FULL_VISION_HF_CKPT_REPO)
        self.assertEqual(captured[1].session_name, drv.DEFAULT_SESSION)
        self.assertEqual(captured[1].hf_ckpt_repo, drv.DEFAULT_HF_CKPT_REPO)


class CrossRepoVisionImagesReuseTests(unittest.TestCase):
    class _CommitCopyApi(FakeHfApi):
        def __init__(self, target_files=None, target_sizes=None, donor_size=None, fail_copy=False):
            super().__init__(private=False, files=target_files, sizes=target_sizes)
            self.donor_size = donor_size
            self.fail_copy = fail_copy
            self.create_commit_calls = []

        def get_paths_info(self, repo_id, paths, repo_type="model", token=None, **kw):
            out = []
            for p in paths:
                if repo_id != drv.VISION_IMAGES_DONOR_REPO and p in self.files:
                    out.append(SimpleNamespace(path=p, size=self.sizes.get(p)))
                elif repo_id == drv.VISION_IMAGES_DONOR_REPO and p == drv.HF_IMAGES_ZIP_PATH and self.donor_size is not None:
                    out.append(SimpleNamespace(path=p, size=self.donor_size))
            return out

        def create_commit(self, repo_id, operations, commit_message, **kw):
            self.create_commit_calls.append((repo_id, operations, commit_message))
            if self.fail_copy:
                raise RuntimeError("Copy not supported")
            for op in operations:
                self.files.append(op.path_in_repo)
                self.sizes[op.path_in_repo] = self.donor_size

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="qk_cross_repo_"))
        self.data_dir = self.tmp / "data"
        self.data_dir.mkdir()
        self.zip_path = self.tmp / "vision_images.zip"
        self.zip_path.write_bytes(b"fake-zip-bytes-for-lfs-copy")
        self.size = self.zip_path.stat().st_size

    def _driver(self, api):
        cfg = drv.DriverConfig(
            session_name="s", hf_ckpt_repo=drv.FULL_VISION_HF_CKPT_REPO, hf_token="tok",
            data_dir=self.data_dir, images_zip=self.zip_path, log_path=self.tmp / "d.log",
            finetune_vision=True,
        )
        d = drv.ColabDriver(cfg, drv.DriverDeps(sleep=lambda s: None, hf_api_factory=lambda t: api))
        return d

    def test_cross_repo_lfs_copy_skips_local_upload(self):
        api = self._CommitCopyApi(target_files=[], target_sizes={}, donor_size=self.size)
        d = self._driver(api)
        with contextlib.redirect_stdout(io.StringIO()):
            size, uploaded = d.ensure_images_zip_on_hf()
        self.assertEqual(size, self.size)
        self.assertFalse(uploaded)
        self.assertEqual(api.upload_file_calls, [])
        self.assertEqual(len(api.create_commit_calls), 1)
        self.assertEqual(api.sizes[drv.HF_IMAGES_ZIP_PATH], self.size)

    def test_cross_repo_copy_failure_falls_back_to_upload_file(self):
        api = self._CommitCopyApi(target_files=[], target_sizes={}, donor_size=self.size, fail_copy=True)
        d = self._driver(api)
        with contextlib.redirect_stdout(io.StringIO()):
            size, uploaded = d.ensure_images_zip_on_hf()
        self.assertTrue(uploaded)
        self.assertEqual(len(api.upload_file_calls), 1)


if __name__ == "__main__":
    unittest.main()
