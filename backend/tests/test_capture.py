"""Offline capture regressions. No emulator, live sessions, or Git changes required."""

import http.client
import json
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import adb_manager  # noqa: E402
import baas_scanner  # noqa: E402
import image_ops  # noqa: E402
import server  # noqa: E402


class CaptureTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.xy = self.root / "src/images/JP/x_y_range/demo.py"
        self.xy.parent.mkdir(parents=True)
        self.write_module(32)
        self.ctx = server.AppContext(tmp.name, str(self.root / "sessions"))
        handler = server.make_handler(self.ctx)
        handler.log_message = lambda *_: None
        self.http = server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.addCleanup(self.http.server_close)
        self.addCleanup(self.http.shutdown)
        threading.Thread(target=self.http.serve_forever, args=(0.01,), daemon=True).start()
        self.frame = np.full((720, 1280, 3), (11, 130, 240), dtype=np.uint8)
        self.frame[::2, ::2] = (95, 2, 123)
        device = patch.object(adb_manager, "capture_lossless_bgr", return_value=self.frame)
        self.adb = device.start()
        self.addCleanup(device.stop)

    def write_module(self, width):
        coords = {str(i): (0, 0, width, 18) for i in range(64)}
        self.xy.write_text('prefix = "demo"\npath = "demo"\nx_y_range = %r\n' % coords, encoding="utf-8")

    def post(self, route="/capture", key="0", expected=200, **kwargs):
        body = dict(locale="JP", module="demo", serial="offline", key=key)
        body.update(kwargs)
        client = http.client.HTTPConnection(*self.http.server_address, timeout=5)
        try:
            client.request("POST", route, json.dumps(body))
            response = client.getresponse()
            payload = json.load(response)
            self.assertEqual(response.status, expected, payload)
            return payload
        finally:
            client.close()

    def test_large_task_list_parses_each_locale_once_per_request(self):
        with patch.object(baas_scanner, "parse_xy_range_file", wraps=baas_scanner.parse_xy_range_file) as parse:
            tasks = baas_scanner.get_module_tasks(str(self.root), "JP", "demo")["tasks"]
            self.assertEqual(len(tasks), 64)
            self.assertEqual(parse.call_count, len(set(call.args[0] for call in parse.call_args_list)))
            self.assertLessEqual(parse.call_count, 4)
        self.write_module(40)
        self.assertEqual(baas_scanner.load_module(str(self.root), "JP", "demo")["x_y_range"]["0"][2], 40)

    def test_shutter_skips_audit_saves_exact_pixels_and_checks_only_the_target(self):
        with patch.object(baas_scanner, "get_module_tasks", side_effect=AssertionError("full scan")), \
                patch.object(baas_scanner, "_audit_item", side_effect=AssertionError("audit")):
            self.post(key="unknown", expected=404)
            self.adb.assert_not_called()
            record = self.post()["capture"]
            self.assertTrue(np.array_equal(image_ops.imread_unicode(record["rawPath"]), self.frame))
            self.assertTrue(Path(record["focusPath"]).is_file())
            self.assertFalse(Path(record["loupePath"]).exists())
            second = self.post(key="1")["capture"]
            self.assertIn("duplicate_frame", [w["code"] for w in second["quality"]["warnings"]])
            self.write_module(40)
            retake = self.post(key="1")["capture"]
            self.assertEqual(image_ops.imread_unicode(retake["focusPath"]).shape[1], 40 + 28)
            self.assertNotIn("duplicate_frame", [w["code"] for w in retake["quality"]["warnings"]])

    def test_retake_failure_restores_old_frame_previews_and_metadata(self):
        record = self.post()["capture"]
        paths = [Path(record[k]) for k in ("rawPath", "focusPath", "thumbPath")]
        paths.append(Path(self.ctx.store.meta_path("JP", "demo")))
        before = [p.read_bytes() for p in paths]
        self.adb.return_value = 255 - self.frame
        for target, attr in ((image_ops, "render_preview_artifacts"), (self.ctx.store, "save_meta")):
            with self.subTest(stage=attr), patch.object(target, attr, side_effect=OSError("disk full")):
                self.post(expected=500)
                self.assertEqual([p.read_bytes() for p in paths], before)
        with patch.object(self.ctx.store, "save_meta", side_effect=OSError("disk full")):
            self.post("/capture/clear", expected=500)
            self.assertEqual([p.read_bytes() for p in paths], before)

    def test_stale_clear_and_crop_leave_retake_intact(self):
        first = self.post()["capture"]
        second = self.post()["capture"]
        self.post("/capture/clear", capturedAt=first["capturedAt"], expected=409)
        self.post("/crop/apply", capturedAt=first["capturedAt"], box=[0, 0, 8, 8], expected=409)
        self.assertTrue(Path(second["rawPath"]).exists())
        self.assertFalse((self.root / "src/images/JP/demo/0.png").exists())
        self.post("/capture/clear", capturedAt=second["capturedAt"])
        self.assertFalse(Path(second["rawPath"]).exists())

    def test_poll_reuses_git_but_explicit_refresh_expiry_and_repo_switch_do_not(self):
        with patch.object(server, "get_git_status", return_value={"branch": "main"}) as git, \
                patch.object(server.time, "monotonic", return_value=1) as clock:
            self.ctx.hud_git_status("a", False)
            for _ in range(7):
                self.ctx.hud_git_status("a", True)
            self.assertEqual(git.call_count, 1)
            clock.return_value = 17
            self.ctx.hud_git_status("a", True)
            self.ctx.hud_git_status("b", True)
            self.ctx.hud_git_status("b", False)
            self.assertEqual(git.call_count, 4)
