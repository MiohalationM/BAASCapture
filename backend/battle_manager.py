#!/usr/bin/env python3
"""Battle MCAP recording queue & subprocess lifecycle manager for BAAS Capture.

Manages:
- Persistent battle queue (`battle_plan.json`) pushable via MCP or edited in the HUD.
- Recording result index (`battle_results.json`) + first/last-frame QC thumbnails.
- Spawning and controlling `battle_worker.py` with a protobuf+cv2+numpy Python runtime.
"""

from __future__ import annotations

import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

import adb_manager  # noqa: E402
import auto_formation_bridge  # noqa: E402
import battle_autorun  # noqa: E402

BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
WORKER_SCRIPT = os.path.join(BACKEND_DIR, "battle_worker.py")
FORMATION_WORKER_SCRIPT = os.path.join(BACKEND_DIR, "auto_formation_bridge.py")

_SUBPROCESS_KWARGS: Dict[str, Any] = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def _utf8_env() -> Dict[str, str]:
    env = dict(os.environ)
    env["PYTHONUTF8"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    return env


def _safe_slug(raw: str, fallback: str = "battle") -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9]+", "_", (raw or "").strip().lower()).strip("_")
    return cleaned[:48] or fallback


def _utc_now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def _python_has_battle_deps(py_path: str) -> bool:
    if not py_path or not os.path.isfile(py_path) or not os.access(py_path, os.X_OK):
        return False
    try:
        res = subprocess.run(
            [
                py_path,
                "-c",
                "import importlib.util, sys; "
                "ok = all(importlib.util.find_spec(m) for m in ('cv2', 'numpy', 'google.protobuf')); "
                "sys.exit(0 if ok else 1)",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3.0,
            **_SUBPROCESS_KWARGS,
        )
        return res.returncode == 0
    except Exception:
        return False


def _recorder_python_candidates(repo_root: str = "", platform: Optional[str] = None) -> List[str]:
    plat = platform or sys.platform
    home = os.path.expanduser("~")
    is_win = plat == "win32"
    venv_bins = (["Scripts", "python.exe"],) if is_win else (["bin", "python"], ["bin", "python3"])

    def _venv_paths(venv_dir: str) -> List[str]:
        return [os.path.join(venv_dir, *parts) for parts in venv_bins]

    candidates: List[str] = []
    env_py = os.environ.get("BAAS_RECORDER_PYTHON", "").strip()
    if env_py:
        candidates.append(os.path.expanduser(env_py))
    candidates.append(sys.executable)

    if repo_root:
        norm_repo = os.path.abspath(os.path.expanduser(repo_root))
        parent = os.path.dirname(norm_repo)
        candidates.extend(_venv_paths(os.path.join(parent, "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
        candidates.extend(_venv_paths(os.path.join(norm_repo, ".venv")))

    if is_win:
        local_app = os.environ.get("LOCALAPPDATA") or os.path.join(home, "AppData", "Local")
        candidates.extend(_venv_paths(os.path.join(local_app, "BAASCapture", ".venv")))
        candidates.extend(_venv_paths(os.path.join(home, "Projects", "BAAlis", "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
        candidates.extend(_venv_paths(os.path.join(home, "Projects", "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
    elif plat == "darwin":
        candidates.extend(_venv_paths(os.path.join(home, "Projects", "BAAlis", "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
        candidates.extend(_venv_paths(os.path.join(home, "Projects", "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
        candidates.extend(_venv_paths(os.path.join(home, "Library", "Application Support", "BAASCapture", ".venv")))
        candidates.extend(["/opt/homebrew/bin/python3", "/usr/local/bin/python3"])
    else:
        candidates.extend(_venv_paths(os.path.join(home, "Projects", "BAAlis", "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
        candidates.extend(_venv_paths(os.path.join(home, "Projects", "BAAS_Cpp", "apps", "tools", "battle_recorder", "python", ".venv")))
        candidates.extend(_venv_paths(os.path.join(home, ".local", "share", "BAASCapture", ".venv")))

    return candidates


def discover_recorder_python(repo_root: str = "") -> Optional[str]:
    seen = set()
    for cand in _recorder_python_candidates(repo_root):
        if not cand:
            continue
        norm = os.path.abspath(cand)
        if norm in seen:
            continue
        seen.add(norm)
        if _python_has_battle_deps(norm):
            return norm
    return None


def default_battle_dataset_root(repo_root: str = "") -> str:
    if repo_root:
        parent = os.path.dirname(os.path.abspath(os.path.expanduser(repo_root)))
        if os.path.isdir(parent):
            return os.path.join(parent, "baas_global_capture")
    baalis_dir = os.path.expanduser("~/Projects/BAAlis")
    if os.path.isdir(baalis_dir):
        return os.path.join(baalis_dir, "baas_global_capture")
    return os.path.join(os.path.expanduser("~"), "baas_global_capture")


class BattleRecorderManager:
    def __init__(self, base_dir: str, default_repo: str = ""):
        self.base_dir = os.path.abspath(base_dir)
        self.default_repo = default_repo
        self.plan_path = os.path.join(self.base_dir, "battle_plan.json")
        self.results_path = os.path.join(self.base_dir, "battle_results.json")
        self.previews_root = os.path.join(self.base_dir, "battle_previews")
        os.makedirs(self.base_dir, exist_ok=True)
        os.makedirs(self.previews_root, exist_ok=True)

        self._lock = threading.Lock()
        self._proc: Optional[subprocess.Popen] = None
        self._recorder_python: Optional[str] = None
        self._recorder_python_checked = False
        self._formation_repo: Optional[str] = None
        self._formation_repo_checked = False
        self._live: Dict[str, Any] = self._idle_live()
        self._assemble: Dict[str, Any] = self._idle_assemble()
        self._autorun: Dict[str, Any] = self._idle_autorun()
        self._autorun_stop: Optional[threading.Event] = None
        self._autorun_assemble_proc: Optional[subprocess.Popen] = None
        self._choreo: Optional[battle_autorun.CombatSkillChoreographer] = None
        self._last_result: Optional[Dict[str, Any]] = None
        self._active_item_id: Optional[str] = None

    @staticmethod
    def _idle_autorun() -> Dict[str, Any]:
        return {
            "running": False,
            "stopping": False,
            "itemId": None,
            "itemTitle": "",
            "currentIndex": 0,
            "totalCount": 0,
            "completedCount": 0,
            "stage": "",
            "message": None,
            "error": None,
            "updatedAt": None,
        }

    @staticmethod
    def _idle_assemble() -> Dict[str, Any]:
        return {
            "running": False,
            "itemId": None,
            "stage": "",
            "message": None,
            "error": None,
            "updatedAt": None,
        }

    def _get_formation_repo(self, repo_root: str = "") -> Optional[str]:
        if self._formation_repo and os.path.isdir(self._formation_repo):
            return self._formation_repo
        if not self._formation_repo_checked:
            self._formation_repo = auto_formation_bridge.discover_formation_repo(repo_root or self.default_repo)
            self._formation_repo_checked = True
        return self._formation_repo

    @staticmethod
    def _idle_live() -> Dict[str, Any]:
        return {
            "recording": False,
            "stopping": False,
            "itemId": None,
            "sampleId": None,
            "elapsedSec": 0.0,
            "durationSec": 50.0,
            "targetFps": 30.0,
            "actualFps": 0.0,
            "ticks": 0,
            "uniquePng": 0,
            "duplicateRate": 0.0,
            "droppedSlots": 0,
            "sizeMb": 0.0,
            "latP50Ms": 0.0,
            "markedCount": 0,
            "skillCastsDone": 0,
            "error": None,
        }

    def _get_recorder_python(self, repo_root: str = "") -> Optional[str]:
        if self._recorder_python and os.path.isfile(self._recorder_python):
            return self._recorder_python
        if not self._recorder_python_checked:
            self._recorder_python = discover_recorder_python(repo_root or self.default_repo)
            self._recorder_python_checked = True
        return self._recorder_python

    def _default_plan(self) -> Dict[str, Any]:
        return {
            "datasetRoot": default_battle_dataset_root(self.default_repo),
            "server": "Global",
            "language": "zh-tw",
            "autoSkillCasts": False,
            "updatedAt": None,
            "items": [],
        }

    def load_plan(self) -> Dict[str, Any]:
        if not os.path.isfile(self.plan_path):
            return self._default_plan()
        try:
            with open(self.plan_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                merged = self._default_plan()
                merged.update(data)
                if not isinstance(merged.get("items"), list):
                    merged["items"] = []
                return merged
        except Exception:
            pass
        return self._default_plan()

    def save_plan(
        self,
        items: Optional[List[Dict[str, Any]]] = None,
        dataset_root: Optional[str] = None,
        server: Optional[str] = None,
        language: Optional[str] = None,
        auto_skill_casts: Optional[bool] = None,
    ) -> Dict[str, Any]:
        with self._lock:
            plan = self.load_plan()
            if dataset_root is not None and dataset_root.strip():
                plan["datasetRoot"] = os.path.abspath(os.path.expanduser(dataset_root.strip()))
            if server is not None and server.strip():
                plan["server"] = server.strip()
            if language is not None and language.strip():
                plan["language"] = language.strip()
            if auto_skill_casts is not None:
                plan["autoSkillCasts"] = bool(auto_skill_casts)
            if items is not None:
                normalized: List[Dict[str, Any]] = []
                for idx, raw in enumerate(items, start=1):
                    if not isinstance(raw, dict):
                        continue
                    item_id = str(raw.get("id") or f"b{idx}").strip()
                    boss = str(raw.get("boss") or "Boss_Mock").strip()
                    fps = float(raw.get("fps") or 30.0)
                    duration = float(raw.get("duration") if raw.get("duration") is not None else 50.0)
                    formation = raw.get("formation") or []
                    if isinstance(formation, str):
                        formation = [x.strip() for x in formation.split(",") if x.strip()]
                    tags = raw.get("tags") or []
                    if isinstance(tags, str):
                        tags = [x.strip() for x in tags.split(",") if x.strip()]
                    sample_id = str(raw.get("sampleId") or "").strip()
                    if not sample_id:
                        date_str = datetime.datetime.now().strftime("%Y%m%d")
                        srv = _safe_slug(plan["server"], "global")
                        boss_slug = _safe_slug(boss, "battle")
                        id_slug = _safe_slug(item_id, f"b{idx}")
                        sample_id = f"{date_str}_{srv}_mumu_{boss_slug}_{id_slug}_{int(round(fps))}fps"
                    normalized.append({
                        "id": item_id,
                        "title": str(raw.get("title") or item_id).strip(),
                        "boss": boss,
                        "battleType": str(raw.get("battleType") or "normal").strip(),
                        "formation": [str(x).strip() for x in formation if str(x).strip()],
                        "formationDisplay": str(raw.get("formationDisplay") or ", ".join(formation)).strip(),
                        "fps": fps,
                        "duration": duration,
                        "slotCount": int(raw.get("slotCount") or 3),
                        "maxCost": float(raw.get("maxCost") or 10.0),
                        "tags": [str(x).strip() for x in tags if str(x).strip()],
                        "note": str(raw.get("note") or "").strip(),
                        "borrow": str(raw.get("borrow") or "").strip() or None,
                        "sampleId": sample_id,
                    })
                plan["items"] = normalized
                if normalized and not any(it["id"] == self._active_item_id for it in normalized):
                    self._active_item_id = normalized[0]["id"]
            plan["updatedAt"] = _utc_now()
            tmp = self.plan_path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(plan, f, ensure_ascii=False, indent=2)
            os.replace(tmp, self.plan_path)
            return plan

    def upsert_item(self, raw_item: Dict[str, Any]) -> Dict[str, Any]:
        plan = self.load_plan()
        items = list(plan.get("items", []))
        item_id = str(raw_item.get("id") or f"custom_{int(time.time())}").strip()
        raw_copy = dict(raw_item)
        raw_copy["id"] = item_id
        replaced = False
        for i, it in enumerate(items):
            if it.get("id") == item_id:
                items[i] = raw_copy
                replaced = True
                break
        if not replaced:
            items.append(raw_copy)
        saved = self.save_plan(items=items)
        with self._lock:
            self._active_item_id = item_id
        return saved

    def _load_results(self) -> Dict[str, Dict[str, Any]]:
        if not os.path.isfile(self.results_path):
            return {}
        try:
            with open(self.results_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}

    def _save_results(self, data: Dict[str, Dict[str, Any]]) -> None:
        tmp = self.results_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
        os.replace(tmp, self.results_path)

    def _result_for_item(self, dataset_root: str, item: Dict[str, Any], results: Dict[str, Dict[str, Any]]) -> Optional[Dict[str, Any]]:
        sid = item.get("sampleId", "")
        res = results.get(sid)
        mcap_path = os.path.join(dataset_root, "samples", sid, f"{sid}_0.mcap")
        if not os.path.isfile(mcap_path):
            return None
        if res and os.path.isfile(res.get("mcapPath", "")):
            return res
        size_mb = round(os.path.getsize(mcap_path) / (1024 * 1024), 2)
        return {
            "sampleId": sid,
            "mcapPath": mcap_path,
            "sampleDir": os.path.dirname(mcap_path),
            "elapsedSec": 0.0,
            "ticks": 0,
            "uniquePng": 0,
            "duplicateCount": 0,
            "duplicateRate": 0.0,
            "actualFps": float(item.get("fps") or 30.0),
            "targetFps": float(item.get("fps") or 30.0),
            "droppedSlots": 0,
            "sizeMb": size_mb,
            "latP50Ms": 0.0,
            "latP95Ms": 0.0,
            "jitterP95Ms": 0.0,
            "markedCount": 0,
            "firstPreviewPath": "",
            "lastPreviewPath": "",
            "recordedAt": "",
        }

    def get_state(self, repo_root: str = "") -> Dict[str, Any]:
        plan = self.load_plan()
        results = self._load_results()
        dataset_root = plan["datasetRoot"]
        py_path = self._get_recorder_python(repo_root)
        formation_repo = self._get_formation_repo(repo_root)

        enriched_items: List[Dict[str, Any]] = []
        for it in plan.get("items", []):
            res = self._result_for_item(dataset_root, it, results)
            row = dict(it)
            row["recorded"] = res is not None
            row["result"] = res
            enriched_items.append(row)

        with self._lock:
            active_id = self._active_item_id
            if not active_id or not any(x["id"] == active_id for x in enriched_items):
                first_pending = next((x["id"] for x in enriched_items if not x["recorded"]), None)
                active_id = first_pending or (enriched_items[0]["id"] if enriched_items else None)
                self._active_item_id = active_id

            last_res = self._last_result
            if last_res and not os.path.isfile(last_res.get("mcapPath", "")):
                last_res = None
                self._last_result = None
            if last_res is None:
                recorded_list = [x["result"] for x in enriched_items if x["result"]]
                if recorded_list:
                    recorded_list.sort(key=lambda r: r.get("recordedAt") or "", reverse=True)
                    last_res = recorded_list[0]

            return {
                "datasetRoot": dataset_root,
                "server": plan["server"],
                "language": plan["language"],
                "autoSkillCasts": bool(plan.get("autoSkillCasts", False)),
                "recorderPythonReady": py_path is not None,
                "recorderPythonPath": py_path or "",
                "autoFormationReady": formation_repo is not None,
                "autoFormationRepo": formation_repo or "",
                "activeItemId": active_id,
                "planUpdatedAt": plan.get("updatedAt"),
                "live": dict(self._live),
                "assemble": dict(self._assemble),
                "autorun": dict(self._autorun),
                "lastResult": dict(last_res) if last_res else None,
                "items": enriched_items,
            }

    def start_auto_formation(
        self,
        serial: str,
        adb_path: str,
        item_id: Optional[str] = None,
        repo_root: str = "",
    ) -> Dict[str, Any]:
        if not serial:
            raise ValueError("未连接 ADB 设备")
        plan = self.load_plan()
        items = plan.get("items", [])
        target_item: Optional[Dict[str, Any]] = None
        if item_id:
            target_item = next((x for x in items if x["id"] == item_id), None)
        elif items:
            with self._lock:
                cur_id = self._active_item_id
            target_item = next((x for x in items if x["id"] == cur_id), None) or items[0]
        if target_item is None:
            raise ValueError("当前没有选中的战斗局")
        if not (target_item.get("formation") or []):
            raise ValueError("该局未配置阵容名单，无法自动编队")

        formation_repo = self._get_formation_repo(repo_root)
        if not formation_repo:
            raise RuntimeError("未找到自动编队模块（core/matcher/formation_planner.py）")

        with self._lock:
            if self._proc is not None and self._proc.poll() is None:
                raise RuntimeError("正在录屏中，请先停止录屏再自动编队")
            if self._assemble.get("running"):
                raise RuntimeError("自动编队正在执行中，请稍候")
            if self._autorun.get("running"):
                raise RuntimeError("自动连录正在运行中，请先中止连录")
            self._active_item_id = target_item["id"]
            self._assemble = {
                "running": True,
                "itemId": target_item["id"],
                "stage": "启动自动编队…",
                "message": None,
                "error": None,
                "updatedAt": _utc_now(),
            }

        server_name = str(plan.get("server") or "Global")
        item_snapshot = dict(target_item)
        effective_adb = adb_path or adb_manager.find_adb_binary()
        effective_repo = repo_root or self.default_repo

        def _worker():
            # Run in an isolated subprocess so OpenBLAS threads in core.matcher never share
            # the long-lived server.py process (prevents macOS fork()-after-OpenBLAS deadlocks)
            # and picks up live edits to core-auto-formation immediately.
            cmd = [
                sys.executable,
                "-u",
                FORMATION_WORKER_SCRIPT,
                "--serial", serial,
                "--adb-path", effective_adb,
                "--server", server_name,
                "--repo-root", effective_repo,
                "--item-json", json.dumps(item_snapshot, ensure_ascii=False),
            ]
            done_msg: Optional[str] = None
            err_msg: Optional[str] = None
            try:
                proc = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    bufsize=1,
                    env=_utf8_env(),
                    **_SUBPROCESS_KWARGS,
                )
                assert proc.stdout is not None
                for raw_line in proc.stdout:
                    line = raw_line.strip()
                    if not line:
                        continue
                    try:
                        ev = json.loads(line)
                    except Exception:
                        continue
                    kind = ev.get("event")
                    if kind == "stage":
                        with self._lock:
                            self._assemble["stage"] = str(ev.get("stage") or "")
                            self._assemble["updatedAt"] = _utc_now()
                    elif kind == "done":
                        done_msg = str(ev.get("message") or "自动编队完成")
                    elif kind == "error":
                        err_msg = str(ev.get("message") or "自动编队失败")
                rc = proc.wait()
                stderr_txt = proc.stderr.read().strip() if proc.stderr else ""
                if rc != 0 and not err_msg and done_msg is None:
                    err_msg = stderr_txt or f"自动编队进程异常退出 (code {rc})"
            except Exception as exc:
                err_msg = str(exc)

            with self._lock:
                if done_msg is not None:
                    self._assemble = {
                        "running": False,
                        "itemId": item_snapshot["id"],
                        "stage": "",
                        "message": done_msg,
                        "error": None,
                        "updatedAt": _utc_now(),
                    }
                else:
                    self._assemble = {
                        "running": False,
                        "itemId": item_snapshot["id"],
                        "stage": "",
                        "message": None,
                        "error": err_msg or "自动编队失败",
                        "updatedAt": _utc_now(),
                    }

        threading.Thread(
            target=_worker,
            name=f"battle-assemble-{target_item['id']}",
            daemon=True,
        ).start()

        return self.get_state(repo_root)

    def select_item(self, item_id: str) -> None:
        with self._lock:
            self._active_item_id = item_id

    def start_recording(
        self,
        serial: str,
        adb_path: str,
        item_id: Optional[str] = None,
        fps_override: Optional[float] = None,
        duration_override: Optional[float] = None,
        auto_skill_casts: Optional[bool] = None,
        repo_root: str = "",
    ) -> Dict[str, Any]:
        if not serial:
            raise ValueError("未连接 ADB 设备")

        py_path = self._get_recorder_python(repo_root)
        if not py_path:
            raise RuntimeError("未找到带 google.protobuf + cv2 的 Python 环境（请确认 BAAS_Cpp/.venv 已安装）")

        plan = self.load_plan()
        items = plan.get("items", [])
        target_item: Optional[Dict[str, Any]] = None
        if item_id:
            target_item = next((x for x in items if x["id"] == item_id), None)
        elif items:
            with self._lock:
                cur_id = self._active_item_id
            target_item = next((x for x in items if x["id"] == cur_id), None) or items[0]

        if target_item is None:
            now_tag = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
            fps_val = float(fps_override or 30.0)
            dur_val = float(duration_override if duration_override is not None else 50.0)
            target_item = {
                "id": f"quick_{now_tag}",
                "title": f"快速录制 {now_tag}",
                "boss": "Battle_Mock",
                "battleType": "normal",
                "formation": [],
                "formationDisplay": "",
                "fps": fps_val,
                "duration": dur_val,
                "slotCount": 3,
                "maxCost": 10.0,
                "tags": ["global_focus", f"{int(round(fps_val))}fps"],
                "note": "",
                "sampleId": f"{now_tag}_{_safe_slug(plan['server'])}_mumu_quick_{int(round(fps_val))}fps",
            }

        fps = float(fps_override if fps_override is not None else target_item.get("fps", 30.0))
        duration = float(duration_override if duration_override is not None else target_item.get("duration", 50.0))
        sample_id = str(target_item["sampleId"])
        dataset_root = plan["datasetRoot"]
        preview_dir = os.path.join(self.previews_root, sample_id)

        with self._lock:
            if self._proc is not None and self._proc.poll() is None:
                raise RuntimeError("已有正在进行的录制，请先停止")
            if self._autorun.get("running"):
                raise RuntimeError("自动连录正在运行中，请先中止连录")
            self._active_item_id = target_item["id"]
            self._live = self._idle_live()
            self._live.update({
                "recording": True,
                "stopping": False,
                "itemId": target_item["id"],
                "sampleId": sample_id,
                "durationSec": duration,
                "targetFps": fps,
                "error": None,
            })

        tags = list(target_item.get("tags") or [])
        fps_tag = f"{int(round(fps))}fps"
        if fps_tag not in tags:
            tags.append(fps_tag)

        enable_skill_casts = (
            bool(auto_skill_casts)
            if auto_skill_casts is not None
            else bool(plan.get("autoSkillCasts", False))
        )
        live_frame_path = os.path.join(preview_dir, "live.rgba") if enable_skill_casts else ""

        cmd = [
            py_path,
            "-u",
            WORKER_SCRIPT,
            "--dataset-root", dataset_root,
            "--sample-id", sample_id,
            "--serial", serial,
            "--adb-path", adb_path or "",
            "--preview-dir", preview_dir,
            "--fps", str(fps),
            "--duration", str(duration),
            "--server", str(plan.get("server") or "Global"),
            "--language", str(plan.get("language") or "zh-tw"),
            "--battle-type", str(target_item.get("battleType") or "normal"),
            "--boss", str(target_item.get("boss") or ""),
            "--slot-count", str(int(target_item.get("slotCount") or 3)),
            "--max-cost", str(float(target_item.get("maxCost") or 10.0)),
            "--formation", ",".join(target_item.get("formation") or []),
            "--tags", ",".join(tags),
        ]
        if live_frame_path:
            cmd.extend(["--live-frame-path", live_frame_path])

        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
            env=_utf8_env(),
            **_SUBPROCESS_KWARGS,
        )

        with self._lock:
            self._proc = proc

        ready_event = threading.Event()
        choreo: Optional[battle_autorun.CombatSkillChoreographer] = None
        if enable_skill_casts:
            effective_adb = adb_path or adb_manager.find_adb_binary()
            driver = battle_autorun.AdbDriver(
                serial=serial,
                adb_path=effective_adb,
                live_frame_path=live_frame_path,
            )
            choreo = battle_autorun.CombatSkillChoreographer(
                driver=driver,
                duration_sec=duration,
                slot_count=int(target_item.get("slotCount") or 3),
                ready_event=ready_event,
                mark_fn=self.mark_frame,
                on_cast_done=self._on_skill_cast_done,
            )
            with self._lock:
                self._choreo = choreo
            choreo.start()

        threading.Thread(
            target=self._watch_worker,
            args=(proc, target_item["id"], sample_id, ready_event, choreo),
            name=f"battle-watch-{sample_id}",
            daemon=True,
        ).start()

        return self.get_state(repo_root)

    def _on_skill_cast_done(self, res: Dict[str, Any]) -> None:
        if res.get("aimed") or res.get("casted"):
            with self._lock:
                self._live["skillCastsDone"] = int(self._live.get("skillCastsDone", 0)) + 1

    def _watch_worker(
        self,
        proc: subprocess.Popen,
        item_id: str,
        sample_id: str,
        ready_event: Optional[threading.Event] = None,
        choreo: Optional[battle_autorun.CombatSkillChoreographer] = None,
    ) -> None:
        done_payload: Optional[Dict[str, Any]] = None
        err_msg: Optional[str] = None
        try:
            assert proc.stdout is not None
            for raw_line in proc.stdout:
                line = raw_line.strip()
                if not line:
                    continue
                try:
                    ev = json.loads(line)
                except Exception:
                    continue
                kind = ev.get("event")
                if kind == "ready":
                    if ready_event is not None:
                        ready_event.set()
                elif kind == "status":
                    if ready_event is not None and not ready_event.is_set():
                        ready_event.set()
                    with self._lock:
                        self._live.update({
                            "elapsedSec": float(ev.get("elapsedSec", 0.0)),
                            "durationSec": float(ev.get("durationSec", self._live["durationSec"])),
                            "ticks": int(ev.get("ticks", 0)),
                            "uniquePng": int(ev.get("uniquePng", 0)),
                            "duplicateRate": float(ev.get("duplicateRate", 0.0)),
                            "actualFps": float(ev.get("actualFps", 0.0)),
                            "droppedSlots": int(ev.get("droppedSlots", 0)),
                            "sizeMb": float(ev.get("sizeMb", 0.0)),
                            "latP50Ms": float(ev.get("latP50Ms", 0.0)),
                            "markedCount": int(ev.get("markedCount", 0)),
                        })
                elif kind == "done":
                    done_payload = ev
                elif kind == "error":
                    err_msg = str(ev.get("message") or "录制失败")
            rc = proc.wait()
            stderr_txt = proc.stderr.read().strip() if proc.stderr else ""
            if rc != 0 and not err_msg and done_payload is None:
                err_msg = stderr_txt or f"录制进程异常退出 (code {rc})"
        except Exception as exc:
            err_msg = str(exc)
        finally:
            if ready_event is not None:
                ready_event.set()
            if choreo is not None:
                choreo.stop_and_join(timeout=2.5)
                with self._lock:
                    if self._choreo is choreo:
                        self._choreo = None

        if done_payload is not None:
            results = self._load_results()
            record = dict(done_payload)
            record.pop("event", None)
            record["itemId"] = item_id
            results[sample_id] = record
            self._save_results(results)

            # Advance to next unrecorded item in queue
            plan = self.load_plan()
            dataset_root = plan["datasetRoot"]
            next_id = item_id
            items = plan.get("items", [])
            cur_idx = next((i for i, x in enumerate(items) if x["id"] == item_id), -1)
            for offset in range(1, len(items) + 1):
                cand = items[(cur_idx + offset) % len(items)]
                if self._result_for_item(dataset_root, cand, results) is None:
                    next_id = cand["id"]
                    break

            with self._lock:
                self._proc = None
                self._last_result = record
                self._active_item_id = next_id
                self._live = self._idle_live()
        else:
            with self._lock:
                self._proc = None
                idle = self._idle_live()
                idle["error"] = err_msg or "录制已中止"
                self._live = idle

    def stop_recording(self) -> Dict[str, Any]:
        with self._lock:
            proc = self._proc
            choreo = self._choreo
            if proc is None or proc.poll() is not None:
                return {"ok": True, "stopping": False}
            self._live["stopping"] = True
        if choreo is not None:
            choreo._stop.set()
        try:
            if proc.stdin:
                proc.stdin.write("stop\n")
                proc.stdin.flush()
        except Exception:
            try:
                proc.terminate()
            except Exception:
                pass
        return {"ok": True, "stopping": True}

    def mark_frame(self) -> Dict[str, Any]:
        with self._lock:
            proc = self._proc
            if proc is None or proc.poll() is not None:
                return {"ok": False, "message": "当前未在录制"}
        try:
            if proc.stdin:
                proc.stdin.write("mark\n")
                proc.stdin.flush()
            return {"ok": True, "message": "已标记难例帧"}
        except Exception as exc:
            return {"ok": False, "message": str(exc)}

    def delete_recording(self, sample_id: str, item_id: Optional[str] = None, repo_root: str = "") -> Dict[str, Any]:
        with self._lock:
            if self._proc is not None and self._proc.poll() is None:
                raise RuntimeError("请先停止当前录制")
            if self._autorun.get("running"):
                raise RuntimeError("请先中止自动连录再删除录像")
        plan = self.load_plan()
        dataset_root = plan["datasetRoot"]
        sample_dir = os.path.join(dataset_root, "samples", sample_id)
        if os.path.isdir(sample_dir):
            shutil.rmtree(sample_dir, ignore_errors=True)
        pdir = os.path.join(self.previews_root, sample_id)
        if os.path.isdir(pdir):
            shutil.rmtree(pdir, ignore_errors=True)

        py_path = self._get_recorder_python(repo_root)
        if py_path:
            subprocess.run(
                [py_path, WORKER_SCRIPT, "--delete-index-only", "--dataset-root", dataset_root, "--sample-id", sample_id],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5.0,
                **_SUBPROCESS_KWARGS,
            )

        results = self._load_results()
        results.pop(sample_id, None)
        self._save_results(results)

        with self._lock:
            if self._last_result and self._last_result.get("sampleId") == sample_id:
                self._last_result = None
            if item_id:
                self._active_item_id = item_id
        return self.get_state(repo_root)

    def _run_formation_subprocess(
        self,
        serial: str,
        adb_path: str,
        server_name: str,
        repo_root: str,
        item: Dict[str, Any],
        on_stage: Callable[[str], None],
        stop_event: threading.Event,
    ) -> None:
        cmd = [
            sys.executable,
            "-u",
            FORMATION_WORKER_SCRIPT,
            "--serial", serial,
            "--adb-path", adb_path,
            "--server", server_name,
            "--repo-root", repo_root,
            "--item-json", json.dumps(item, ensure_ascii=False),
        ]
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
            env=_utf8_env(),
            **_SUBPROCESS_KWARGS,
        )
        with self._lock:
            self._autorun_assemble_proc = proc
        done_msg: Optional[str] = None
        err_msg: Optional[str] = None
        try:
            assert proc.stdout is not None
            for raw_line in proc.stdout:
                if stop_event.is_set():
                    try:
                        proc.terminate()
                    except Exception:
                        pass
                    break
                line = raw_line.strip()
                if not line:
                    continue
                try:
                    ev = json.loads(line)
                except Exception:
                    continue
                kind = ev.get("event")
                if kind == "stage":
                    on_stage(str(ev.get("stage") or "正在自动编队…"))
                elif kind == "done":
                    done_msg = str(ev.get("message") or "自动编队完成")
                elif kind == "error":
                    err_msg = str(ev.get("message") or "自动编队失败")
            rc = proc.wait()
            stderr_txt = proc.stderr.read().strip() if proc.stderr else ""
            if stop_event.is_set():
                return
            if done_msg is None:
                raise RuntimeError(err_msg or stderr_txt or f"自动编队进程异常退出 (code {rc})")
        finally:
            with self._lock:
                if self._autorun_assemble_proc is proc:
                    self._autorun_assemble_proc = None

    def _run_recording_blocking(
        self,
        serial: str,
        adb_path: str,
        py_path: str,
        plan: Dict[str, Any],
        item: Dict[str, Any],
        fps_override: Optional[float],
        duration_override: Optional[float],
        auto_skill_casts: bool = False,
        on_stage: Optional[Callable[[str], None]] = None,
    ) -> Dict[str, Any]:
        fps = float(fps_override if fps_override is not None else item.get("fps", 30.0))
        duration = float(duration_override if duration_override is not None else item.get("duration", 50.0))
        if duration <= 0:
            duration = 50.0
        sample_id = str(item["sampleId"])
        dataset_root = plan["datasetRoot"]
        preview_dir = os.path.join(self.previews_root, sample_id)

        with self._lock:
            self._active_item_id = item["id"]
            self._live = self._idle_live()
            self._live.update({
                "recording": True,
                "stopping": False,
                "itemId": item["id"],
                "sampleId": sample_id,
                "durationSec": duration,
                "targetFps": fps,
                "error": None,
            })

        tags = list(item.get("tags") or [])
        fps_tag = f"{int(round(fps))}fps"
        if fps_tag not in tags:
            tags.append(fps_tag)

        live_frame_path = os.path.join(preview_dir, "live.rgba") if auto_skill_casts else ""

        cmd = [
            py_path,
            "-u",
            WORKER_SCRIPT,
            "--dataset-root", dataset_root,
            "--sample-id", sample_id,
            "--serial", serial,
            "--adb-path", adb_path or "",
            "--preview-dir", preview_dir,
            "--fps", str(fps),
            "--duration", str(duration),
            "--server", str(plan.get("server") or "Global"),
            "--language", str(plan.get("language") or "zh-tw"),
            "--battle-type", str(item.get("battleType") or "normal"),
            "--boss", str(item.get("boss") or ""),
            "--slot-count", str(int(item.get("slotCount") or 3)),
            "--max-cost", str(float(item.get("maxCost") or 10.0)),
            "--formation", ",".join(item.get("formation") or []),
            "--tags", ",".join(tags),
        ]
        if live_frame_path:
            cmd.extend(["--live-frame-path", live_frame_path])
        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
            env=_utf8_env(),
            **_SUBPROCESS_KWARGS,
        )
        with self._lock:
            self._proc = proc

        ready_event = threading.Event()
        choreo: Optional[battle_autorun.CombatSkillChoreographer] = None
        if auto_skill_casts:
            driver = battle_autorun.AdbDriver(
                serial=serial,
                adb_path=adb_path,
                live_frame_path=live_frame_path,
            )
            choreo = battle_autorun.CombatSkillChoreographer(
                driver=driver,
                duration_sec=duration,
                slot_count=int(item.get("slotCount") or 3),
                ready_event=ready_event,
                mark_fn=self.mark_frame,
                on_stage=on_stage,
                on_cast_done=self._on_skill_cast_done,
            )
            with self._lock:
                self._choreo = choreo
            choreo.start()

        self._watch_worker(proc, item["id"], sample_id, ready_event, choreo)
        with self._lock:
            err = self._live.get("error")
            last_res = dict(self._last_result) if self._last_result else None
        if err:
            raise RuntimeError(str(err))
        if last_res is None or last_res.get("sampleId") != sample_id:
            raise RuntimeError(f"录制 {sample_id} 未生成有效结果")
        return last_res

    def start_autorun(
        self,
        serial: str,
        adb_path: str,
        item_ids: Optional[List[str]] = None,
        fps_override: Optional[float] = None,
        duration_override: Optional[float] = None,
        auto_skill_casts: Optional[bool] = None,
        repo_root: str = "",
        reenter_after_last: bool = True,
    ) -> Dict[str, Any]:
        if not serial:
            raise ValueError("未连接 ADB 设备")
        py_path = self._get_recorder_python(repo_root)
        if not py_path:
            raise RuntimeError("未找到带 google.protobuf + cv2 的 Python 环境（请确认 BAAS_Cpp/.venv 已安装）")

        plan = self.load_plan()
        results = self._load_results()
        dataset_root = plan["datasetRoot"]
        all_items = list(plan.get("items") or [])
        if not all_items:
            raise ValueError("当前录屏清单为空，请先推送或添加战斗局")

        if item_ids:
            wanted = set(str(x).strip() for x in item_ids if str(x).strip())
            pending = [it for it in all_items if it["id"] in wanted]
        else:
            pending = [it for it in all_items if self._result_for_item(dataset_root, it, results) is None]

        if not pending:
            raise ValueError("清单内所有局均已录制完成，如需重录请先删除对应局")

        if any(it.get("formation") for it in pending):
            if not self._get_formation_repo(repo_root):
                raise RuntimeError("未找到自动编队模块（core/matcher/formation_planner.py）")

        with self._lock:
            if self._proc is not None and self._proc.poll() is None:
                raise RuntimeError("正在录屏中，请先停止录屏再启动自动连录")
            if self._assemble.get("running"):
                raise RuntimeError("自动编队正在执行中，请稍候")
            if self._autorun.get("running"):
                raise RuntimeError("自动连录已在运行中")
            stop_ev = threading.Event()
            self._autorun_stop = stop_ev
            self._active_item_id = pending[0]["id"]
            self._autorun = {
                "running": True,
                "stopping": False,
                "itemId": pending[0]["id"],
                "itemTitle": str(pending[0].get("title") or pending[0]["id"]),
                "currentIndex": 1,
                "totalCount": len(pending),
                "completedCount": 0,
                "stage": "启动自动连录…",
                "message": None,
                "error": None,
                "updatedAt": _utc_now(),
            }

        effective_adb = adb_path or adb_manager.find_adb_binary()
        effective_repo = repo_root or self.default_repo
        server_name = str(plan.get("server") or "Global")
        lang_name = str(plan.get("language") or "zh-tw")
        effective_skill_casts = (
            bool(auto_skill_casts)
            if auto_skill_casts is not None
            else bool(plan.get("autoSkillCasts", False))
        )
        pending_snapshot = [dict(it) for it in pending]
        plan_snapshot = dict(plan)

        def _worker():
            driver = battle_autorun.AdbDriver(serial=serial, adb_path=effective_adb)

            def _on_progress(prog: Dict[str, Any]) -> None:
                with self._lock:
                    if prog.get("itemId"):
                        self._active_item_id = prog["itemId"]
                    self._autorun.update({
                        "itemId": prog.get("itemId"),
                        "itemTitle": prog.get("itemTitle", ""),
                        "currentIndex": int(prog.get("currentIndex", 0)),
                        "totalCount": int(prog.get("totalCount", len(pending_snapshot))),
                        "completedCount": int(prog.get("completedCount", 0)),
                        "stage": str(prog.get("stage", "")),
                        "updatedAt": _utc_now(),
                    })

            try:
                summary = battle_autorun.run_autorun_queue(
                    driver=driver,
                    items=pending_snapshot,
                    stop_event=stop_ev,
                    assemble_fn=lambda item, cb: self._run_formation_subprocess(
                        serial=serial,
                        adb_path=effective_adb,
                        server_name=server_name,
                        repo_root=effective_repo,
                        item=item,
                        on_stage=cb,
                        stop_event=stop_ev,
                    ),
                    record_fn=lambda item: self._run_recording_blocking(
                        serial=serial,
                        adb_path=effective_adb,
                        py_path=py_path,
                        plan=plan_snapshot,
                        item=item,
                        fps_override=fps_override,
                        duration_override=duration_override,
                        auto_skill_casts=effective_skill_casts,
                        on_stage=lambda s: _on_progress({
                            "itemId": item["id"],
                            "itemTitle": str(item.get("title") or item["id"]),
                            "currentIndex": int(self._autorun.get("currentIndex", 0)),
                            "totalCount": int(self._autorun.get("totalCount", len(pending_snapshot))),
                            "completedCount": int(self._autorun.get("completedCount", 0)),
                            "stage": s,
                        }),
                    ),
                    on_progress=_on_progress,
                    repo_root=effective_repo,
                    server=server_name,
                    language=lang_name,
                    reenter_after_last=reenter_after_last,
                )
                done_cnt = int(summary.get("completedCount", 0))
                tot_cnt = int(summary.get("totalCount", len(pending_snapshot)))
                cancelled = bool(summary.get("cancelled", False))
                msg = (
                    f"已中止自动连录（已完成 {done_cnt}/{tot_cnt} 局）"
                    if cancelled
                    else f"自动连录全部完成（{done_cnt}/{tot_cnt} 局无损 MCAP 已保存）"
                )
                with self._lock:
                    self._autorun.update({
                        "running": False,
                        "stopping": False,
                        "completedCount": done_cnt,
                        "totalCount": tot_cnt,
                        "stage": "",
                        "message": msg,
                        "error": None,
                        "updatedAt": _utc_now(),
                    })
                    self._autorun_stop = None
            except Exception as exc:
                with self._lock:
                    self._autorun.update({
                        "running": False,
                        "stopping": False,
                        "stage": "",
                        "message": None,
                        "error": str(exc),
                        "updatedAt": _utc_now(),
                    })
                    self._autorun_stop = None

        threading.Thread(target=_worker, name="battle-autorun-queue", daemon=True).start()
        return self.get_state(repo_root)

    def stop_autorun(self) -> Dict[str, Any]:
        with self._lock:
            ev = self._autorun_stop
            asm_proc = self._autorun_assemble_proc
            running = bool(self._autorun.get("running"))
            if running:
                self._autorun["stopping"] = True
                self._autorun["stage"] = "正在安全中止连录…"
                self._autorun["updatedAt"] = _utc_now()
        if ev is not None:
            ev.set()
        if asm_proc is not None and asm_proc.poll() is None:
            try:
                asm_proc.terminate()
            except Exception:
                pass
        self.stop_recording()
        return {"ok": True, "stopping": running}

    def shutdown(self) -> None:
        self.stop_autorun()
        self.stop_recording()
        with self._lock:
            proc = self._proc
            asm_proc = self._autorun_assemble_proc
        for p in (proc, asm_proc):
            if p is not None:
                try:
                    p.wait(timeout=3.0)
                except Exception:
                    try:
                        p.kill()
                    except Exception:
                        pass
