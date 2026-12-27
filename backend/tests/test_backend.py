"""Unit tests for the shared BAAS Capture Python backend."""

import os
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

import cv2
import numpy as np

BACKEND_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import adb_manager  # noqa: E402
import baas_scanner  # noqa: E402
import capture_bridge  # noqa: E402
import image_ops  # noqa: E402
import mcp_server  # noqa: E402
import server  # noqa: E402


class _FakeAdbSocket:
    def __init__(self, payload):
        self.payload = bytearray(payload)
        self.sent = []
        self.timeout = None

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def settimeout(self, value):
        self.timeout = value

    def sendall(self, value):
        self.sent.append(bytes(value))

    def recv(self, size):
        if not self.payload:
            return b""
        part = self.payload[:size]
        del self.payload[:size]
        return bytes(part)


class BackendTests(unittest.TestCase):
    def test_script_capture_bridge_prepares_and_imports_only_staged_frames(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "repo")
            xy_dir = os.path.join(repo, "src", "images", "JP", "x_y_range")
            os.makedirs(xy_dir)
            with open(os.path.join(xy_dir, "demo.py"), "w", encoding="utf-8") as f:
                f.write('prefix = "demo"\npath = "demo"\nx_y_range = {"menu": (10, 10, 100, 40)}\n')
            prepared = capture_bridge.prepare_capture_script(
                repo=repo,
                sessions_root=os.path.join(tmp, "sessions"),
                locale="JP",
                module="demo",
            )
            self.assertEqual(prepared["tasks"][0]["key"], "menu")
            self.assertIn("co_detect", " ".join(prepared["contract"]))
            staging = prepared["stagingDir"]
            staged = os.path.join(staging, "menu.png")
            cv2.imwrite(staged, np.full((720, 1280, 3), 180, dtype=np.uint8))
            imported = capture_bridge.import_capture_frames(
                repo=repo,
                sessions_root=os.path.join(tmp, "sessions"),
                serial="script",
                locale="JP",
                module="demo",
                files={"menu": staged},
            )
            self.assertEqual(imported["count"], 1)
            self.assertTrue(os.path.isfile(imported["imported"][0]["rawPath"]))
            with self.assertRaises(capture_bridge.CaptureBridgeError):
                capture_bridge.import_capture_frames(
                    repo=repo,
                    sessions_root=os.path.join(tmp, "sessions"),
                    serial="script",
                    locale="JP",
                    module="demo",
                    files={"menu": os.path.join(tmp, "outside.png")},
                )

    def test_local_adb_smart_socket_reads_fragmented_status_and_raw_frame(self):
        # 2x1 RGBA frame with a 16-byte screencap header, returned in small pieces.
        raw = struct.pack("<IIII", 2, 1, 1, 0) + bytes((10, 20, 30, 255, 40, 50, 60, 255))
        fake = _FakeAdbSocket(b"O" + b"KAY" + b"OK" + b"AY" + raw)
        with patch.object(adb_manager.socket, "create_connection", return_value=fake), \
                patch.object(adb_manager, "_run", side_effect=AssertionError("CLI fallback")):
            frame = adb_manager.capture_lossless_bgr("127.0.0.1:16384")
        self.assertEqual(frame.shape, (1, 2, 3))
        self.assertEqual(frame[0, 0].tolist(), [30, 20, 10])
        self.assertEqual(frame[0, 1].tolist(), [60, 50, 40])
        self.assertEqual(
            fake.sent,
            [b"001ehost:transport:127.0.0.1:16384", b"000eexec:screencap"],
        )

    def test_local_adb_smart_socket_respects_configuration_overrides(self):
        with patch.object(adb_manager.socket, "create_connection") as create, \
                patch.object(adb_manager, "_run", return_value=(1, b"", "failed")):
            with patch.dict(os.environ, {"ANDROID_ADB_SERVER_PORT": "5038"}, clear=False):
                with self.assertRaises(RuntimeError):
                    adb_manager.capture_lossless_bgr("127.0.0.1:16384")
        create.assert_not_called()

    def test_parse_wm_size_override_and_physical(self):
        self.assertEqual(adb_manager.parse_wm_size("Physical size: 720x1280\n"), (720, 1280))
        self.assertEqual(
            adb_manager.parse_wm_size("Physical size: 1080x2400\nOverride size: 720x1280\n"),
            (720, 1280),
        )
        self.assertIsNone(adb_manager.parse_wm_size("unexpected output"))

    def test_parse_adb_devices(self):
        raw = (
            "List of devices attached\n"
            "127.0.0.1:16384        device product:dm3q model:SM_S9180 device:dm3q transport_id:1\n"
            "R5CT123456A            device usb:1-1 model:Pixel_8 transport_id:2\n"
        )
        parsed = adb_manager._parse_adb_devices(raw)
        self.assertEqual(len(parsed), 2)
        self.assertEqual(parsed[0]["serial"], "127.0.0.1:16384")
        self.assertEqual(parsed[0]["transport"], "tcp")
        self.assertEqual(parsed[0]["model"], "SM S9180")
        self.assertEqual(parsed[1]["transport"], "usb")

    def test_quality_checks_detect_resolution_dark_and_duplicate(self):
        # Wrong resolution
        portrait = np.full((1280, 720, 3), 200, dtype=np.uint8)
        q_bad = image_ops.evaluate_capture_quality(portrait, (100, 10, 300, 40))
        self.assertEqual(q_bad["status"], "error")
        self.assertEqual(q_bad["warnings"][0]["code"], "wrong_resolution")

        # Good high-contrast landscape frame
        good = np.full((720, 1280, 3), 220, dtype=np.uint8)
        cv2.putText(good, "Total Assault ?", (110, 32), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (30, 30, 30), 2)
        q_ok = image_ops.evaluate_capture_quality(good, (107, 9, 320, 36))
        self.assertEqual(q_ok["status"], "ok")

        # Duplicate detection
        q_dup = image_ops.evaluate_capture_quality(good, (107, 9, 320, 36), prev_img=good.copy())
        self.assertEqual(q_dup["status"], "warning")
        self.assertTrue(any(w["code"] == "duplicate_frame" for w in q_dup["warnings"]))

        # Dark fade transition
        dark = np.full((720, 1280, 3), 15, dtype=np.uint8)
        q_dark = image_ops.evaluate_capture_quality(dark, (107, 9, 320, 36))
        self.assertEqual(q_dark["status"], "warning")
        self.assertTrue(any(w["code"] == "too_dark" for w in q_dark["warnings"]))

    def test_scanner_audit_and_xy_update_in_temp_repo(self):
        with tempfile.TemporaryDirectory() as tmp:
            xy_dir = os.path.join(tmp, "src", "images", "Global_zh-tw", "x_y_range")
            tpl_dir = os.path.join(tmp, "src", "images", "Global_zh-tw", "total_assault")
            os.makedirs(xy_dir)
            os.makedirs(tpl_dir)
            py_path = os.path.join(xy_dir, "total_assault.py")
            with open(py_path, "w", encoding="utf-8", newline="\n") as f:
                f.write(
                    'prefix = "total_assault"\n'
                    'path = "total_assault"\n'
                    "x_y_range = {\n"
                    "    'menu': (107, 9, 307, 36),\n"
                    "    'total-assault-result': (400, 109, 500, 145),\n"
                    "}\n"
                )
            # Create one wrong-name underscore file and leave menu missing
            bad_png = np.zeros((36, 100, 3), dtype=np.uint8)
            cv2.imwrite(os.path.join(tpl_dir, "total_assault_result.png"), bad_png)

            mods = baas_scanner.list_modules_with_audit(tmp, "Global_zh-tw")
            self.assertEqual(len(mods), 1)
            self.assertEqual(mods[0]["missing"], 1)
            self.assertEqual(mods[0]["underscore"], 1)

            # Update box safely and verify LF preserved
            baas_scanner.update_xy_range_box(py_path, "menu", (107, 9, 280, 36))
            parsed = baas_scanner.parse_xy_range_file(py_path)
            self.assertEqual(parsed["x_y_range"]["menu"], (107, 9, 280, 36))

    def test_image_path_allowlist_blocks_traversal(self):
        with tempfile.TemporaryDirectory() as tmp:
            ctx = server.AppContext(default_repo="", sessions_root=tmp)
            valid = os.path.join(tmp, "ok.png")
            cv2.imwrite(valid, np.zeros((10, 10, 3), dtype=np.uint8))
            self.assertTrue(ctx.is_allowed_image_path(valid))
            self.assertFalse(ctx.is_allowed_image_path("/etc/passwd"))
            self.assertFalse(ctx.is_allowed_image_path(os.path.join(tmp, "..", "nope.png")))

    def test_suggest_tight_box_catches_shifted_header(self):
        with tempfile.TemporaryDirectory() as tmp:
            # Uniform light header background with dark text shifted 18px above seed box
            img = np.full((720, 1280, 3), 245, dtype=np.uint8)
            cv2.rectangle(img, (560, 126), (720, 152), (40, 50, 70), -1)
            raw_path = os.path.join(tmp, "room-info.png")
            cv2.imwrite(raw_path, img)

            res = image_ops.suggest_tight_box(raw_path, (529, 147, 793, 180), margin=2)
            self.assertTrue(res["changed"])
            x1, y1, x2, y2 = res["box"]
            self.assertAlmostEqual(x1, 558, delta=2)
            self.assertAlmostEqual(y1, 124, delta=2)
            self.assertAlmostEqual(x2, 722, delta=2)
            self.assertAlmostEqual(y2, 154, delta=2)

    def test_mcp_dispatcher_tools_and_plan_push(self):
        with tempfile.TemporaryDirectory() as tmp:
            sess_root = os.path.join(tmp, "sessions")
            disp = mcp_server.MCPDispatcher(default_repo="", sessions_root=sess_root)

            init_resp = disp.handle_request({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})
            self.assertEqual(init_resp["result"]["serverInfo"]["name"], "baas-capture-mcp")

            list_resp = disp.handle_request({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
            tool_names = [t["name"] for t in list_resp["result"]["tools"]]
            self.assertIn("baas_push_capture_plan", tool_names)
            self.assertIn("baas_suggest_crop", tool_names)
            self.assertIn("baas_prepare_capture_script", tool_names)
            self.assertIn("baas_import_capture_frames", tool_names)
            self.assertIn("baas_push_battle_plan", tool_names)
            self.assertIn("baas_get_battle_status", tool_names)
            self.assertIn("baas_scan_student_roster", tool_names)
            self.assertIn("baas_scan_assistants", tool_names)
            self.assertIn("baas_get_assistants", tool_names)

            push_resp = disp.handle_request(
                {
                    "jsonrpc": "2.0",
                    "id": 3,
                    "method": "tools/call",
                    "params": {
                        "name": "baas_push_capture_plan",
                        "arguments": {
                            "locale": "Global_ko-kr",
                            "module": "total_assault",
                            "items": {
                                "menu": {
                                    "order": 1,
                                    "group": "AI Plan",
                                    "cost": "free",
                                    "title": "韩文总力战主界面",
                                    "instruction": "进入韩文总力战大厅拍摄",
                                }
                            },
                        },
                    },
                }
            )
            self.assertFalse(push_resp["result"].get("isError", False))
            loaded = disp.store.load_plan("Global_ko-kr", "total_assault")
            self.assertIsNotNone(loaded)
            self.assertEqual(loaded["items"]["menu"]["title"], "韩文总力战主界面")

            sw_resp = disp.handle_request(
                {
                    "jsonrpc": "2.0",
                    "id": 4,
                    "method": "tools/call",
                    "params": {
                        "name": "baas_switch_hud",
                        "arguments": {"locale": "Global_ko-kr", "module": "total_assault", "note": "切到韩文"},
                    },
                }
            )
            self.assertFalse(sw_resp["result"].get("isError", False))
            ctrl = disp.store.load_hud_control()
            self.assertEqual(ctrl["seq"], 1)
            self.assertEqual(ctrl["locale"], "Global_ko-kr")

            # Seed one raw capture and test contact sheet + clear_capture + clear_plan
            sess_dir = disp.store.session_dir("Global_ko-kr", "total_assault")
            raw_p = os.path.join(sess_dir, "raw", "menu.png")
            focus_p = os.path.join(sess_dir, "preview", "menu_focus.png")
            thumb_p = os.path.join(sess_dir, "preview", "menu_thumb.png")
            cv2.imwrite(raw_p, np.full((720, 1280, 3), 200, dtype=np.uint8))
            cv2.imwrite(focus_p, np.full((40, 120, 3), 210, dtype=np.uint8))
            cv2.imwrite(thumb_p, np.full((180, 320, 3), 200, dtype=np.uint8))
            disp.store.save_meta(
                "Global_ko-kr",
                "total_assault",
                {
                    "lastCapturedKey": "menu",
                    "captures": {
                        "menu": {
                            "key": "menu",
                            "rawPath": raw_p,
                            "focusPath": focus_p,
                            "thumbPath": thumb_p,
                            "width": 1280,
                            "height": 720,
                            "quality": {"status": "ok", "roiMeanLuma": 200.0},
                        }
                    },
                },
            )
            sheet_resp = disp.handle_request(
                {
                    "jsonrpc": "2.0",
                    "id": 5,
                    "method": "tools/call",
                    "params": {
                        "name": "baas_render_contact_sheet",
                        "arguments": {"locale": "Global_ko-kr", "module": "total_assault"},
                    },
                }
            )
            self.assertFalse(sheet_resp["result"].get("isError", False))
            self.assertTrue(os.path.isfile(os.path.join(sess_dir, "preview", "contact_sheet.png")))

            clr_cap = disp.handle_request(
                {
                    "jsonrpc": "2.0",
                    "id": 6,
                    "method": "tools/call",
                    "params": {
                        "name": "baas_clear_capture",
                        "arguments": {"locale": "Global_ko-kr", "module": "total_assault", "key": "menu"},
                    },
                }
            )
            self.assertFalse(clr_cap["result"].get("isError", False))
            self.assertEqual(disp.store.load_hud_control()["activeKey"], "menu")

            clr_plan = disp.handle_request(
                {
                    "jsonrpc": "2.0",
                    "id": 7,
                    "method": "tools/call",
                    "params": {
                        "name": "baas_clear_plan",
                        "arguments": {"locale": "Global_ko-kr", "module": "total_assault"},
                    },
                }
            )
            self.assertFalse(clr_plan["result"].get("isError", False))
            self.assertIsNone(disp.store.load_plan("Global_ko-kr", "total_assault"))

    def test_decode_raw_screencap_12_and_16_byte_headers(self):
        import struct
        w, h = 4, 2
        rgba = np.zeros((h, w, 4), dtype=np.uint8)
        rgba[0, 0] = [10, 20, 30, 255]  # R=10, G=20, B=30
        payload = rgba.tobytes()

        hdr12 = struct.pack("<III", w, h, 1)
        bgr12 = adb_manager.decode_raw_screencap(hdr12 + payload)
        self.assertIsNotNone(bgr12)
        self.assertEqual(bgr12.shape, (2, 4, 3))
        self.assertEqual(tuple(bgr12[0, 0].tolist()), (30, 20, 10))

        hdr16 = struct.pack("<IIII", w, h, 1, 0)
        bgr16 = adb_manager.decode_raw_screencap(hdr16 + payload)
        self.assertIsNotNone(bgr16)
        self.assertEqual(tuple(bgr16[0, 0].tolist()), (30, 20, 10))

        self.assertIsNone(adb_manager.decode_raw_screencap(b"corrupt"))

    def test_find_adb_binary_prefers_custom_and_env_override(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe_name = "adb.bat" if sys.platform == "win32" else "adb"
            fake_adb = os.path.join(tmp, exe_name)
            with open(fake_adb, "w", encoding="utf-8") as f:
                f.write("@echo off\necho ok\n" if sys.platform == "win32" else "#!/bin/sh\necho ok\n")
            if sys.platform != "win32":
                os.chmod(fake_adb, 0o755)

            self.assertEqual(adb_manager.find_adb_binary(custom_adb=fake_adb), os.path.abspath(fake_adb))

            prev_custom = adb_manager.get_custom_adb_path()
            prev_env = os.environ.get("BAAS_CAPTURE_ADB")
            try:
                adb_manager.set_custom_adb_path("")
                os.environ["BAAS_CAPTURE_ADB"] = fake_adb
                self.assertEqual(adb_manager.find_adb_binary(), os.path.abspath(fake_adb))
            finally:
                adb_manager.set_custom_adb_path(prev_custom)
                if prev_env is None:
                    os.environ.pop("BAAS_CAPTURE_ADB", None)
                else:
                    os.environ["BAAS_CAPTURE_ADB"] = prev_env

    def test_repo_local_guides_overlay_and_mcp_last_repo_fallback(self):
        import json

        with tempfile.TemporaryDirectory() as tmp:
            repo = os.path.join(tmp, "baas_repo")
            xy_dir = os.path.join(repo, "src", "images", "Global_zh-tw", "x_y_range")
            os.makedirs(xy_dir)
            with open(os.path.join(xy_dir, "raid_demo.py"), "w", encoding="utf-8") as f:
                f.write(
                    'prefix = "raid_demo"\n'
                    'path = "raid_demo"\n'
                    "x_y_range = {'entry': (10, 10, 110, 40)}\n"
                )
            with open(os.path.join(repo, ".baas-capture-guides.json"), "w", encoding="utf-8") as f:
                json.dump(
                    {
                        "raid_demo": {
                            "displayName": "演示活动",
                            "priority": "P1",
                            "items": {
                                "entry": {
                                    "order": 1,
                                    "group": "活动入口",
                                    "title": "活动主页标题",
                                    "instruction": "进入活动主页后拍摄",
                                }
                            },
                        }
                    },
                    f,
                )

            self.assertTrue(baas_scanner.validate_baas_repo(repo)["valid"])
            self.assertFalse(baas_scanner.validate_baas_repo(tmp)["valid"])

            tasks_doc = baas_scanner.get_module_tasks(repo, "Global_zh-tw", "raid_demo")
            self.assertEqual(tasks_doc["displayName"], "演示活动")
            self.assertEqual(tasks_doc["tasks"][0]["title"], "活动主页标题")

            # MCP without --repo resolves dynamically from config.json lastRepo saved by HUD
            sess_root = os.path.join(tmp, "appdata", "sessions")
            ctx = server.AppContext(default_repo="", sessions_root=sess_root)
            ctx.register_repo(repo, persist=True)

            disp = mcp_server.MCPDispatcher(default_repo="", sessions_root=sess_root)
            prev_env = os.environ.pop("BAAS_REPO_ROOT", None)
            try:
                audit = disp.call_tool("baas_audit_repo", {})
                self.assertTrue(audit["valid"])
                self.assertEqual(audit["repoRoot"], os.path.abspath(repo))
            finally:
                if prev_env is not None:
                    os.environ["BAAS_REPO_ROOT"] = prev_env

    def test_png_ihdr_fast_header_reader_matches_rgb_and_rgba(self):
        with tempfile.TemporaryDirectory() as tmp:
            bgr_path = os.path.join(tmp, "rgb.png")
            bgra_path = os.path.join(tmp, "rgba.png")
            cv2.imwrite(bgr_path, np.zeros((36, 120, 3), dtype=np.uint8))
            cv2.imwrite(bgra_path, np.zeros((24, 80, 4), dtype=np.uint8))
            self.assertEqual(baas_scanner._inspect_png_header(bgr_path), (120, 36, 3))
            self.assertEqual(baas_scanner._inspect_png_header(bgra_path), (80, 24, 4))

    def test_unicode_path_image_io_and_allowlist(self):
        with tempfile.TemporaryDirectory() as tmp:
            uni_dir = os.path.join(tmp, "中文路径_测试")
            os.makedirs(uni_dir)
            img_path = os.path.join(uni_dir, "样本.png")
            sample = np.full((24, 48, 3), 123, dtype=np.uint8)
            self.assertTrue(image_ops.imwrite_unicode(img_path, sample))
            loaded = image_ops.imread_unicode(img_path, cv2.IMREAD_COLOR)
            self.assertIsNotNone(loaded)
            self.assertEqual(loaded.shape, (24, 48, 3))
            ctx = server.AppContext(default_repo="", sessions_root=tmp)
            self.assertTrue(ctx.is_allowed_image_path(img_path))

    def test_battle_plan_push_and_status_via_mcp_and_manager(self):
        with tempfile.TemporaryDirectory() as tmp:
            sess_root = os.path.join(tmp, "appdata", "sessions")
            out_root = os.path.join(tmp, "global_dataset")
            disp = mcp_server.MCPDispatcher(default_repo="", sessions_root=sess_root)
            pushed = disp.call_tool(
                "baas_push_battle_plan",
                {
                    "datasetRoot": out_root,
                    "server": "Global",
                    "language": "zh-tw",
                    "switchHud": True,
                    "items": [
                        {
                            "id": "d1",
                            "title": "D1 · 油桶蟹 EX",
                            "boss": "Drumbarka_Extreme_Mock",
                            "formation": ["Aris (Armed)", "Otogi", "Kurumi", "Niko", "Yuzu (Armed)", "Ibuki (Swimsuit)"],
                            "formationDisplay": "临战爱丽丝 · 御伽 · 胡桃 · 妮可 | 临战柚子 · 水伊吹",
                            "fps": 30,
                            "duration": 50,
                            "tags": ["ta_mock", "global_focus"],
                        }
                    ],
                },
            )
            self.assertTrue(pushed["ok"])
            self.assertEqual(pushed["itemCount"], 1)

            ctrl = disp.store.load_hud_control()
            self.assertEqual(ctrl["mode"], "battle")

            status = disp.call_tool("baas_get_battle_status", {})
            self.assertEqual(status["datasetRoot"], os.path.abspath(out_root))
            self.assertEqual(len(status["items"]), 1)
            self.assertEqual(status["items"][0]["id"], "d1")
            self.assertFalse(status["items"][0]["recorded"])
            self.assertEqual(status["activeItemId"], "d1")

    def test_auto_formation_bridge_resolves_dual_form_and_moves_borrow_last(self):
        import auto_formation_bridge

        repo = auto_formation_bridge.discover_formation_repo("/Users/mio/Projects/BAAlis/blue_archive_auto_script")
        if not repo:
            self.skipTest("No local BAAS repo/worktree with core/matcher/formation_planner.py")
        m = auto_formation_bridge._ensure_matcher_imported(repo)
        cat = m["get_catalog"]()

        # Case 1: Borrow inferred from formationDisplay `(借)` + moved to LAST striker slot
        d2 = {
            "formation": ["Seia (Swimsuit)", "Haruka (Dress)", "Izuna", "Hoshino (Swimsuit)", "Kisaki", "Rio"],
            "formationDisplay": "水圣娅 · 礼服春香(借) · 原皮泉奈 · 水星野 | 妃咲 · 莉音",
            "note": "",
            "tags": ["ta_mock"],
            "slotCount": 3,
        }
        plan2 = auto_formation_bridge.resolve_formation_plan(cat, d2, m["AmbiguousDualFormError"])
        self.assertEqual(plan2["mode"], "qf")
        self.assertEqual(plan2["borrow_uid"], "student:10141")
        self.assertEqual(plan2["strikers"][-1], "student:10141")
        self.assertEqual(set(plan2["specials"]), {"student:20039", "student:20041"})

        # Case 2: Dual-form `Hoshino (Armed)` disambiguated as attack (`student:10099`) + borrowed special moved last
        d5 = {
            "formation": ["Shiroko*Terror", "Kei", "Hoshino (Armed)", "Suzumi (Magical)", "Erika", "Reisa (Magical)"],
            "formationDisplay": "黑子 · Kei · 临战星野(攻) · 魔法铃美 | 绘梨香(借) · 魔法玲纱",
            "note": "临战星野切攻击型",
            "tags": ["dual_form"],
            "slotCount": 3,
        }
        plan5 = auto_formation_bridge.resolve_formation_plan(cat, d5, m["AmbiguousDualFormError"])
        self.assertIn("student:10099", plan5["strikers"])
        self.assertEqual(plan5["borrow_uid"], "student:20058")
        self.assertEqual(plan5["specials"][-1], "student:20058")

    def test_battle_autorun_classifiers_safety_gate_and_loop(self):
        import threading
        import battle_autorun as ba

        def _blank():
            return np.zeros((720, 1280, 3), dtype=np.uint8)

        # 1. Combat HUD (AUTO OFF vs ON)
        combat_off = _blank()
        combat_off[22:72, 1208:1258] = (240, 240, 240)
        combat_off[35:58, 1226:1232] = (40, 40, 40)
        combat_off[35:58, 1236:1242] = (40, 40, 40)
        combat_off[652:702, 780:825] = (180, 120, 40)
        combat_off[656:700, 1166:1264] = (245, 245, 245)
        self.assertEqual(ba.classify_screen(combat_off), "combat_auto_off")

        combat_on = combat_off.copy()
        combat_on[656:700, 1166:1264] = (30, 215, 250)  # yellow BGR
        self.assertEqual(ba.classify_screen(combat_on), "combat_auto_on")

        # 2. Pause modal
        pause = _blank()
        pause[130:175, 420:860] = (245, 245, 245)
        pause[515:570, 625:815] = (240, 210, 120)
        self.assertEqual(ba.classify_screen(pause), "pause_modal")

        # 3. Notice confirm popup
        notice = _blank()
        notice[175:230, 420:860] = (240, 240, 240)
        notice[475:535, 655:875] = (240, 200, 100)
        self.assertEqual(ba.classify_screen(notice), "notice_confirm")

        # 4. Mock Lobby Re-enter (off-season & active-season), Room Info Re-enter & Practice
        lobby = _blank()
        lobby[160:215, 1075:1195] = (235, 205, 130)
        self.assertEqual(ba.classify_screen(lobby), "mock_lobby_reenter")
        self.assertEqual(ba.find_lobby_reenter_xy(lobby), ba.LOBBY_MOCK_REENTER_XY)

        season_lobby = _blank()
        season_lobby[198:248, 1095:1215] = (235, 205, 130)
        self.assertEqual(ba.classify_screen(season_lobby), "mock_lobby_reenter")
        self.assertEqual(ba.find_lobby_reenter_xy(season_lobby), ba.LOBBY_SEASON_REENTER_XY)

        room_popup = _blank()
        room_popup[115:165, 420:860] = (245, 245, 245)
        room_popup[515:580, 910:1120] = (235, 205, 110)
        self.assertEqual(ba.classify_screen(room_popup), "room_info_reenter")

        room_practice = _blank()
        room_practice[115:165, 420:860] = (245, 245, 245)
        room_practice[515:578, 955:1130] = (50, 210, 245)   # yellow 入場
        room_practice[515:578, 715:875] = (235, 225, 210)   # light 模擬戰
        self.assertEqual(ba.classify_screen(room_practice), "room_info_practice")

        # 5. Outer Formation Edit (works for both 模擬總力戰 編輯 AND active-season 編輯總力戰 模擬戰)
        outer_mock = _blank()
        outer_mock[615:690, 1095:1245] = (60, 220, 245)
        outer_mock[155:455, 0:155] = (245, 245, 245)
        outer_mock[545:595, 10:155] = (245, 245, 245)
        self.assertEqual(ba.classify_screen(outer_mock), "outer_formation_edit")

        # 5b. Ticket-spend popup safety guard auto-cancels & aborts if real TA `use-ticket-notice` appears
        class _TicketGuardDriver:
            def __init__(self):
                self.state = "outer_edit"
                self.taps = []

            def capture(self):
                return outer_mock if self.state == "outer_edit" else notice

            def tap(self, x, y, sleep_after=0.0):
                self.taps.append((x, y))
                if self.state == "outer_edit" and (x, y) == ba.OUTER_LAUNCH_XY:
                    self.state = "ticket_popup"

        tguard = _TicketGuardDriver()
        with patch.object(ba, "_sleep_interruptible", return_value=False):
            with self.assertRaises(RuntimeError) as cm:
                ba._enter_combat_and_enable_auto(
                    driver=tguard,
                    stop_event=threading.Event(),
                    on_stage=lambda _s: None,
                    repo_root="",
                    server="Global",
                    language="zh-tw",
                )
        self.assertIn("安全中止", str(cm.exception))
        self.assertIn(ba.NOTICE_CANCEL_XY, tguard.taps)
        self.assertNotIn(ba.NOTICE_CONFIRM_XY, tguard.taps)

        # 6. End-to-end simulated 1-battle autorun state machine:
        #    Mock Lobby -> Room Info -> Outer Edit -> Assemble -> Launch -> Combat(OFF->ON) -> Record -> Pause -> Lobby -> Re-enter -> Outer Edit
        class _FakeDriver:
            def __init__(self):
                self.state = "lobby"
                self.taps = []

            def capture(self):
                return {
                    "lobby": lobby,
                    "room_popup": room_popup,
                    "outer_edit": outer_mock,
                    "combat_off": combat_off,
                    "combat_on": combat_on,
                    "pause": pause,
                    "lobby_confirm": notice,
                }[self.state]

            def tap(self, x, y, sleep_after=0.0):
                self.taps.append((x, y))
                if self.state == "lobby" and (x, y) == ba.LOBBY_REENTER_XY:
                    self.state = "room_popup"
                elif self.state == "room_popup" and (x, y) == ba.ROOM_INFO_REENTER_XY:
                    self.state = "outer_edit"
                elif self.state == "outer_edit" and (x, y) == ba.OUTER_LAUNCH_XY:
                    self.state = "combat_off"
                elif self.state == "combat_off" and (x, y) == ba.COMBAT_AUTO_XY:
                    self.state = "combat_on"
                elif self.state == "combat_on" and (x, y) == ba.COMBAT_PAUSE_XY:
                    self.state = "pause"
                elif self.state == "pause" and (x, y) == ba.PAUSE_LOBBY_XY:
                    self.state = "lobby_confirm"
                elif self.state == "lobby_confirm" and (x, y) == ba.NOTICE_CONFIRM_XY:
                    self.state = "lobby"

        drv = _FakeDriver()
        assembled = []
        recorded = []
        stages = []
        stop_ev = threading.Event()
        with patch.object(ba, "_sleep_interruptible", return_value=False):
            summary = ba.run_autorun_queue(
                driver=drv,
                items=[{"id": "d1", "title": "D1", "formation": ["Aris (Armed)"], "fps": 30, "duration": 50}],
                stop_event=stop_ev,
                assemble_fn=lambda item, cb: (assembled.append(item["id"]), cb("done")),
                record_fn=lambda item: (recorded.append(item["id"]), {"sampleId": "s1"})[1],
                on_progress=lambda p: stages.append(p["stage"]),
                server="Global",
                language="zh-tw",
                reenter_after_last=True,
            )
        self.assertFalse(summary["cancelled"])
        self.assertEqual(summary["completedCount"], 1)
        self.assertEqual(assembled, ["d1"])
        self.assertEqual(recorded, ["d1"])
        self.assertEqual(drv.state, "outer_edit")
        self.assertIn(ba.PAUSE_LOBBY_XY, drv.taps)

    def test_manual_skill_cast_cycle_schedule_detectors_and_ally_fallback(self):
        import threading
        import battle_autorun as ba

        # 1. Schedule scaling for 15s / 50s / 60s / 90s / manual-stop
        self.assertEqual(len(ba.compute_skill_cast_schedule(15.0)), 1)
        self.assertEqual(len(ba.compute_skill_cast_schedule(50.0)), 2)
        self.assertEqual(len(ba.compute_skill_cast_schedule(60.0)), 2)
        sched90 = ba.compute_skill_cast_schedule(90.0)
        self.assertEqual(len(sched90), 3)
        self.assertTrue(14.0 <= sched90[0] < sched90[1] < sched90[2] <= 79.0)
        self.assertEqual(len(ba.compute_skill_cast_schedule(0.0)), 6)

        def _combat(auto_on: bool, selected_slot=None, ally_bar_xy=None):
            f = np.zeros((720, 1280, 3), dtype=np.uint8)
            f[22:72, 1208:1258] = (240, 240, 240)
            f[35:58, 1226:1232] = (40, 40, 40)
            f[35:58, 1236:1242] = (40, 40, 40)
            f[652:702, 780:825] = (180, 120, 40)
            f[656:700, 1166:1264] = (30, 215, 250) if auto_on else (245, 245, 245)
            if selected_slot is not None:
                for x in ba.SKILL_SELECTED_BAR_XS_3[selected_slot]:
                    # BGR for official BAAS_Cpp red bar RGB(202, 45, 46)
                    f[ba.SKILL_SELECTED_BAR_Y, x] = (46, 45, 202)
            if ally_bar_xy is not None:
                ax, ay = ally_bar_xy
                f[ay - 3:ay + 3, ax - 24:ax + 24] = (40, 220, 50)
            return f

        # 2. Selected slot detector & green ally HP bar body target finder
        f_sel1 = _combat(auto_on=False, selected_slot=1, ally_bar_xy=(360, 310))
        self.assertEqual(ba.find_selected_skill_slot(f_sel1, slot_count=3), 1)
        self.assertFalse(ba.is_skill_slot_selected(f_sel1, 0))
        ally_pts = ba.find_ally_target_points(f_sel1, max_points=3)
        self.assertAlmostEqual(ally_pts[0][0], 360, delta=3)
        self.assertAlmostEqual(ally_pts[0][1], 352, delta=4)

        # 3. Ally-targeted EX skill flow: AUTO ON -> OFF -> raise slot 1 -> enemy tap ignored -> ally body tap casts -> AUTO ON
        class _AllyExDriver:
            def __init__(self):
                self.auto_on = True
                self.selected = None
                self.taps = []

            def capture(self):
                return _combat(auto_on=self.auto_on, selected_slot=self.selected, ally_bar_xy=(360, 310))

            def tap(self, x, y, sleep_after=0.0):
                self.taps.append((x, y))
                if (x, y) == ba.COMBAT_AUTO_XY:
                    self.auto_on = not self.auto_on
                elif (x, y) == ba.SKILL_SLOTS_3[1]:
                    self.selected = 1
                elif self.selected == 1 and abs(x - 360) <= 10 and abs(y - 352) <= 10:
                    self.selected = None

        drv = _AllyExDriver()
        marked = []
        with patch.object(ba, "_sleep_interruptible", return_value=False):
            res = ba.run_manual_skill_cast_cycle(
                driver=drv,
                stop_event=threading.Event(),
                slot_count=3,
                round_index=1,
                hold_aim_sec=1.8,
                mark_fn=lambda: marked.append(True),
            )
        self.assertTrue(res["aimed"])
        self.assertTrue(res["casted"])
        self.assertEqual(res["slot"], 1)
        self.assertEqual(len(marked), 1)
        self.assertTrue(drv.auto_on)

    def test_adb_driver_reads_live_rgba_frame_without_adb_screencap(self):
        import time
        import battle_autorun

        with tempfile.TemporaryDirectory() as tmp:
            live_p = os.path.join(tmp, "live.rgba")
            rgba = np.zeros((720, 1280, 4), dtype=np.uint8)
            rgba[:, :, 0] = 200  # R
            rgba[:, :, 1] = 100  # G
            rgba[:, :, 2] = 50   # B
            rgba[:, :, 3] = 255  # A
            with open(live_p, "wb") as f:
                f.write(rgba.tobytes())

            drv = battle_autorun.AdbDriver(serial="127.0.0.1:16384", adb_path="/usr/bin/adb", live_frame_path=live_p)
            with patch.object(battle_autorun.adb_manager, "capture_lossless_bgr", side_effect=AssertionError("should not call adb screencap")):
                bgr = drv.capture()
            self.assertEqual(bgr.shape, (720, 1280, 3))
            self.assertEqual(tuple(int(v) for v in bgr[10, 10]), (50, 100, 200))

            # Stale live file falls back cleanly to adb_manager.capture_lossless_bgr
            old_ts = time.time() - 5.0
            os.utime(live_p, (old_ts, old_ts))
            fallback = np.full((720, 1280, 3), 7, dtype=np.uint8)
            with patch.object(battle_autorun.adb_manager, "capture_lossless_bgr", return_value=fallback) as m_cap:
                got = drv.capture()
            m_cap.assert_called_once_with("127.0.0.1:16384")
            self.assertEqual(int(got[0, 0, 0]), 7)

    def test_windows_recorder_python_candidates_and_appdata_paths(self):
        import battle_manager
        import student_roster_bridge

        win_cands = battle_manager._recorder_python_candidates(
            repo_root="/tmp/work/blue_archive_auto_script",
            platform="win32",
        )
        self.assertTrue(
            any("BAAS_Cpp" in p and p.endswith(os.path.join("Scripts", "python.exe")) for p in win_cands)
        )
        self.assertTrue(
            any("BAASCapture" in p and p.endswith(os.path.join("Scripts", "python.exe")) for p in win_cands)
        )
        with patch.dict(os.environ, {"LOCALAPPDATA": "/tmp/win_localappdata"}, clear=False):
            win_app = student_roster_bridge._default_appdata_dir(platform="win32")
            self.assertTrue(win_app.endswith(os.path.join("win_localappdata", "BAASCapture")))

    def test_verify_module_with_baas_real_repo_no_logger_crash(self):
        repo = os.environ.get("BAAS_TEST_REPO", "").strip()
        if not repo or not os.path.isdir(repo):
            self.skipTest("Set BAAS_TEST_REPO to run live BAAS repo verification test")
        report = image_ops.verify_module_with_baas(repo, "Global_en-us", "total_assault", raw_dir=None)
        self.assertIn("rows", report)
        self.assertEqual(len(report["rows"]), 13)
        loaded_count = sum(1 for r in report["rows"] if r["loaded"])
        self.assertGreaterEqual(loaded_count, 12)


if __name__ == "__main__":
    unittest.main()
