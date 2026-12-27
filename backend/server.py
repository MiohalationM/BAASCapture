#!/usr/bin/env python3
"""Cross-platform localhost HTTP API backend for BAAS Capture.

Designed to be driven by any thin native shell (macOS SwiftUI, future Windows/Linux UI)
while reusing BAAS's own Python/OpenCV stack with zero drift.
"""

import argparse
from contextlib import contextmanager
import datetime
import importlib.util
import json
import os

# Prevent OpenBLAS / OpenMP worker threads inside long-lived server.py from deadlocking macOS fork()
os.environ.setdefault("OPENBLAS_NUM_THREADS", "1")
os.environ.setdefault("OMP_NUM_THREADS", "1")
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, Optional, Tuple

BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import adb_manager  # noqa: E402
import baas_scanner  # noqa: E402
import battle_manager  # noqa: E402

_IMAGE_OPS_MOD = None


def _image_ops():
    global _IMAGE_OPS_MOD
    if _IMAGE_OPS_MOD is None:
        import image_ops as mod
        _IMAGE_OPS_MOD = mod
    return _IMAGE_OPS_MOD


def _prewarm_cv_stack() -> None:
    """Warm up OpenCV/NumPy in a background daemon thread right after printing READY."""
    def _load():
        try:
            _image_ops()
        except Exception:
            pass
    threading.Thread(target=_load, name="cv-prewarm", daemon=True).start()


def default_sessions_root() -> str:
    if sys.platform == "darwin":
        return os.path.expanduser("~/Library/Application Support/BAASCapture/sessions")
    if sys.platform == "win32":
        base = os.environ.get("LOCALAPPDATA", os.path.expanduser("~"))
        return os.path.join(base, "BAASCapture", "sessions")
    return os.path.expanduser("~/.local/share/BAASCapture/sessions")


def safe_segment(value: str) -> str:
    cleaned = re.sub(r"[^a-zA-Z0-9._-]+", "_", value.strip())
    if not cleaned or cleaned in (".", ".."):
        raise ValueError("Invalid identifier segment: %r" % value)
    return cleaned


class StaleCaptureError(Exception):
    pass


@contextmanager
def _preserve_files(directory: str, paths):
    """Keep the previous versions until all PNG replacements and session.json succeed."""
    with tempfile.TemporaryDirectory(dir=directory) as staging:
        backups = {}
        for index, path in enumerate(paths):
            if os.path.isfile(path):
                backup = os.path.join(staging, str(index))
                try:
                    os.link(path, backup)
                except OSError:
                    shutil.copyfile(path, backup)
                backups[path] = backup
            else:
                backups[path] = None
        try:
            yield
        except BaseException:
            for path, backup in backups.items():
                if backup:
                    os.replace(backup, path)
                elif os.path.isfile(path):
                    os.remove(path)
            raise


class SessionStore:
    """Manages lossless raw capture sessions and dynamic AI plans outside the BAAS git repository."""

    def __init__(self, sessions_root: str):
        self.sessions_root = os.path.abspath(sessions_root)
        self.base_dir = os.path.dirname(self.sessions_root)
        self.plans_root = os.path.join(self.base_dir, "plans")
        self.hud_state_path = os.path.join(self.base_dir, "hud_control.json")
        self.config_path = os.path.join(self.base_dir, "config.json")
        os.makedirs(self.sessions_root, exist_ok=True)
        os.makedirs(self.plans_root, exist_ok=True)

    def load_config(self) -> Dict[str, Any]:
        default_cfg: Dict[str, Any] = {"lastRepo": "", "recentRepos": [], "adbPath": ""}
        if not os.path.isfile(self.config_path):
            return default_cfg
        try:
            with open(self.config_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                merged = dict(default_cfg)
                merged.update(data)
                if not isinstance(merged.get("recentRepos"), list):
                    merged["recentRepos"] = []
                return merged
        except Exception:
            pass
        return default_cfg

    def save_config(
        self,
        last_repo: Optional[str] = None,
        adb_path: Optional[str] = None,
    ) -> Dict[str, Any]:
        cfg = self.load_config()
        if last_repo is not None:
            cleaned = last_repo.strip()
            if cleaned:
                abs_repo = os.path.abspath(os.path.expanduser(cleaned))
                cfg["lastRepo"] = abs_repo
                recents = [r for r in cfg.get("recentRepos", []) if isinstance(r, str) and r != abs_repo]
                recents.insert(0, abs_repo)
                cfg["recentRepos"] = recents[:8]
            else:
                cfg["lastRepo"] = ""
        if adb_path is not None:
            cfg["adbPath"] = adb_path.strip()
        tmp = self.config_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(cfg, f, ensure_ascii=False, indent=2)
        os.replace(tmp, self.config_path)
        return cfg

    def load_hud_control(self) -> Dict[str, Any]:
        if not os.path.isfile(self.hud_state_path):
            return {"seq": 0, "repo": None, "locale": None, "module": None, "gapsOnly": None, "mode": None, "updatedAt": None}
        try:
            with open(self.hud_state_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                data.setdefault("seq", 0)
                data.setdefault("mode", None)
                return data
        except Exception:
            pass
        return {"seq": 0, "repo": None, "locale": None, "module": None, "gapsOnly": None, "mode": None, "updatedAt": None}

    @contextmanager
    def edit_session(self, locale: str, module_id: str):
        """Serialize short session edits across the HTTP server and independent MCP processes."""
        directory = self.session_dir(locale, module_id)
        with open(os.path.join(directory, ".capture.lock"), "a+b") as lock:
            if sys.platform == "win32":
                import msvcrt
                lock.seek(0)
                msvcrt.locking(lock.fileno(), msvcrt.LK_LOCK, 1)
            else:
                import fcntl
                fcntl.flock(lock, fcntl.LOCK_EX)
            # Closing the descriptor releases the lock, also on exceptions.
            yield self.load_meta(locale, module_id)

    @staticmethod
    def check_version(cap: Optional[dict], captured_at: Optional[str]) -> None:
        if captured_at is not None and (not cap or cap.get("capturedAt") != captured_at):
            raise StaleCaptureError("截图已变化，请刷新清单后重试")

    def clear_capture(self, locale: str, module_id: str, key: str, captured_at: Optional[str] = None) -> bool:
        with self.edit_session(locale, module_id) as meta:
            cap = meta["captures"].pop(key, None)
            self.check_version(cap, captured_at)
            if not cap:
                return False
            paths = [cap.get(k) for k in ("rawPath", "focusPath", "thumbPath", "loupePath")]
            existing = [p for p in paths if p and os.path.isfile(p)]
            with _preserve_files(self.session_dir(locale, module_id), existing):
                for path in existing:
                    os.remove(path)
                if meta.get("lastCapturedKey") == key:
                    meta["lastCapturedKey"] = None
                self.save_meta(locale, module_id, meta)
            return True

    def push_hud_control(
        self,
        repo: Optional[str] = None,
        locale: Optional[str] = None,
        module: Optional[str] = None,
        gaps_only: Optional[bool] = None,
        active_key: Optional[str] = None,
        note: Optional[str] = None,
        mode: Optional[str] = None,
    ) -> Dict[str, Any]:
        cur = self.load_hud_control()
        cur["seq"] = int(cur.get("seq", 0)) + 1
        if repo is not None:
            cleaned_repo = os.path.abspath(os.path.expanduser(repo.strip())) if repo.strip() else ""
            cur["repo"] = cleaned_repo or None
        if locale is not None:
            cur["locale"] = locale
        if module is not None:
            cur["module"] = module
        if gaps_only is not None:
            cur["gapsOnly"] = bool(gaps_only)
        if mode is not None and mode in ("template", "battle"):
            cur["mode"] = mode
        cur["activeKey"] = active_key
        if note is not None:
            cur["note"] = note
        cur["updatedAt"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        tmp = self.hud_state_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(cur, f, ensure_ascii=False, indent=2)
        os.replace(tmp, self.hud_state_path)
        return cur

    def battle_plan_mtime(self) -> float:
        p = os.path.join(self.base_dir, "battle_plan.json")
        if os.path.isfile(p):
            try:
                return round(os.path.getmtime(p), 3)
            except OSError:
                pass
        return 0.0

    def latest_plans_mtime(self) -> float:
        latest = 0.0
        if os.path.isdir(self.plans_root):
            for fname in os.listdir(self.plans_root):
                if fname.endswith(".json"):
                    try:
                        mt = os.path.getmtime(os.path.join(self.plans_root, fname))
                        if mt > latest:
                            latest = mt
                    except OSError:
                        pass
        return round(latest, 3)

    def plan_path(self, locale: str, module_id: str) -> str:
        name = "%s__%s.json" % (safe_segment(locale), safe_segment(module_id.replace("/", "__")))
        return os.path.join(self.plans_root, name)

    def load_plan(self, locale: str, module_id: str) -> Optional[Dict[str, Any]]:
        p = self.plan_path(locale, module_id)
        if not os.path.isfile(p):
            return None
        try:
            with open(p, "r", encoding="utf-8") as f:
                data = json.load(f)
            return data if isinstance(data, dict) else None
        except Exception:
            return None

    def save_plan(self, locale: str, module_id: str, plan: Dict[str, Any]) -> str:
        p = self.plan_path(locale, module_id)
        tmp = p + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(plan, f, ensure_ascii=False, indent=2)
        os.replace(tmp, p)
        return p

    def clear_plan(self, locale: str, module_id: str) -> bool:
        p = self.plan_path(locale, module_id)
        if os.path.isfile(p):
            os.remove(p)
            return True
        return False

    def session_dir(self, locale: str, module_id: str) -> str:
        name = "%s__%s" % (safe_segment(locale), safe_segment(module_id.replace("/", "__")))
        path = os.path.join(self.sessions_root, name)
        os.makedirs(os.path.join(path, "raw"), exist_ok=True)
        os.makedirs(os.path.join(path, "preview"), exist_ok=True)
        return path

    def meta_path(self, locale: str, module_id: str) -> str:
        return os.path.join(self.session_dir(locale, module_id), "session.json")

    def load_meta(self, locale: str, module_id: str) -> Dict[str, Any]:
        p = self.meta_path(locale, module_id)
        if not os.path.isfile(p):
            return {"captures": {}, "lastCapturedKey": None}
        try:
            with open(p, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                data.setdefault("captures", {})
                data.setdefault("lastCapturedKey", None)
                return data
        except Exception:
            pass
        return {"captures": {}, "lastCapturedKey": None}

    def save_meta(self, locale: str, module_id: str, data: Dict[str, Any]) -> None:
        p = self.meta_path(locale, module_id)
        tmp = p + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
        os.replace(tmp, p)


_SUBPROCESS_KWARGS: Dict[str, Any] = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def get_git_status(repo_root: str) -> Dict[str, Any]:
    """Read current branch, local branch list, and working tree status without mutating the repo."""
    if not repo_root or not os.path.isdir(repo_root):
        return {"isGit": False, "branch": "", "branches": [], "dirtyCount": 0, "dirtyFiles": []}
    try:
        br = subprocess.run(
            ["git", "-C", repo_root, "rev-parse", "--abbrev-ref", "HEAD"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=3.0,
            **_SUBPROCESS_KWARGS,
        )
        if br.returncode != 0:
            return {"isGit": False, "branch": "", "branches": [], "dirtyCount": 0, "dirtyFiles": []}
        branch = br.stdout.decode("utf-8", errors="replace").strip()
        st = subprocess.run(
            ["git", "-C", repo_root, "status", "--porcelain"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=3.0,
            **_SUBPROCESS_KWARGS,
        )
        lines = [ln for ln in st.stdout.decode("utf-8", errors="replace").splitlines() if ln.strip()]
        bl = subprocess.run(
            ["git", "-C", repo_root, "for-each-ref", "--format=%(refname:short)", "refs/heads/"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=3.0,
            **_SUBPROCESS_KWARGS,
        )
        branches = [
            b.strip() for b in bl.stdout.decode("utf-8", errors="replace").splitlines() if b.strip()
        ]
        return {
            "isGit": True,
            "branch": branch,
            "branches": branches[:25],
            "dirtyCount": len(lines),
            "dirtyFiles": lines[:30],
        }
    except Exception:
        return {"isGit": False, "branch": "", "branches": [], "dirtyCount": 0, "dirtyFiles": []}


def checkout_git_branch(repo_root: str, branch: str, create_from: Optional[str] = None) -> Dict[str, Any]:
    """Safely switch or create a git branch (refuses if working tree has uncommitted edits)."""
    if not re.match(r"^[A-Za-z0-9._/-]+$", branch) or ".." in branch or branch.startswith("-"):
        raise ValueError("Invalid branch name: %r" % branch)
    status = get_git_status(repo_root)
    if not status["isGit"]:
        raise RuntimeError("Not a git repository: %s" % repo_root)
    if status["dirtyCount"] > 0:
        raise RuntimeError(
            "Refusing to switch branch while working tree has %d uncommitted changes." % status["dirtyCount"]
        )
    if create_from:
        cmd = ["git", "-C", repo_root, "checkout", "-b", branch, create_from]
    else:
        cmd = ["git", "-C", repo_root, "checkout", branch]
    res = subprocess.run(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=10.0,
        **_SUBPROCESS_KWARGS,
    )
    out = (res.stdout + res.stderr).decode("utf-8", errors="replace").strip()
    if res.returncode != 0:
        raise RuntimeError(out or "git checkout failed")
    return {"ok": True, "branch": branch, "output": out}


class AppContext:
    def __init__(self, default_repo: str, sessions_root: str):
        self.default_repo = os.path.abspath(default_repo) if default_repo else ""
        self.store = SessionStore(sessions_root)
        self.battle = battle_manager.BattleRecorderManager(self.store.base_dir, default_repo=self.default_repo)
        self.allowed_image_roots = [os.path.abspath(sessions_root), os.path.abspath(self.battle.previews_root)]
        self.last_frame = None
        self._git_lock = threading.Lock()
        self._hud_git: Optional[Tuple[str, float, Dict[str, Any]]] = None
        cfg = self.store.load_config()
        if cfg.get("adbPath"):
            adb_manager.set_custom_adb_path(cfg["adbPath"])
        if not self.default_repo and cfg.get("lastRepo"):
            self.default_repo = cfg["lastRepo"]
        if self.default_repo:
            self.register_repo(self.default_repo)
            self.battle.default_repo = self.default_repo

    def hud_git_status(self, repo: str, allow_cached: bool) -> Dict[str, Any]:
        """Only periodic HUD polls may reuse a snapshot. Checkout always checks live status."""
        with self._git_lock:
            cached = self._hud_git
            if allow_cached and cached and cached[0] == repo and time.monotonic() < cached[1]:
                return cached[2]
            status = get_git_status(repo)
            self._hud_git = (repo, time.monotonic() + 15, status)
            return status

    def save_frame(self, repo: str, locale: str, module_id: str, module: dict, key: str, serial: str, img: Any) -> dict:
        """Publish a lossless frame and its previews, then update the duplicate detector."""
        box = module["x_y_range"][key]
        import cv2
        ops = _image_ops()
        ref = baas_scanner.find_reference_template(repo, locale, module_id, key, {locale: module})
        small = cv2.resize(img, (160, 90), interpolation=cv2.INTER_AREA)
        scope = (repo, locale, module_id, serial)
        directory = self.store.session_dir(locale, module_id)
        name = safe_segment(key)
        raw = os.path.join(directory, "raw", name + ".png")
        preview = os.path.join(directory, "preview")
        paths = ops.preview_paths(preview, name)

        with self.store.edit_session(locale, module_id) as meta:
            previous = None
            last = self.last_frame
            last_key = meta.get("lastCapturedKey")
            if last and last[0] == scope and last_key and last_key != key:
                if meta["captures"].get(last_key, {}).get("capturedAt") == last[1]:
                    previous = last[2]
            quality = ops.evaluate_capture_quality(
                img, box, ref_path=ref["path"] if ref else None, prev_small=previous, small_cur=small
            )
            record = {
                "key": key,
                "capturedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "rawPath": raw,
                **paths,
                "width": int(img.shape[1]),
                "height": int(img.shape[0]),
                "channels": int(img.shape[2]) if img.ndim == 3 else 1,
                "quality": quality,
            }
            with _preserve_files(directory, [raw, paths["thumbPath"], paths["focusPath"]]):
                # OpenCV's fast PNG defaults are lossless. Publish metadata only after all PNGs.
                ops.imwrite_unicode(raw, img)
                ops.render_preview_artifacts(img, box, preview, name)
                meta["captures"][key] = record
                meta["lastCapturedKey"] = key
                self.store.save_meta(locale, module_id, meta)
            self.last_frame = (scope, record["capturedAt"], small)
            return record

    def register_repo(self, repo_root: str, persist: bool = False) -> str:
        cleaned = (repo_root or "").strip()
        if not cleaned:
            return ""
        abs_root = os.path.abspath(os.path.expanduser(cleaned))
        images_dir = os.path.join(abs_root, "src", "images")
        if os.path.isdir(images_dir):
            if images_dir not in self.allowed_image_roots:
                self.allowed_image_roots.append(images_dir)
            adb_manager.set_active_repo_root(abs_root)
            if persist and baas_scanner.validate_baas_repo(abs_root)["valid"]:
                cur_cfg = self.store.load_config()
                if cur_cfg.get("lastRepo") != abs_root:
                    self.store.save_config(last_repo=abs_root)
        return abs_root

    def is_allowed_image_path(self, path: str) -> bool:
        abs_p = os.path.abspath(path)
        if not abs_p.lower().endswith(".png") or not os.path.isfile(abs_p):
            return False
        norm_p = os.path.normcase(abs_p)
        for root in self.allowed_image_roots:
            try:
                norm_root = os.path.normcase(os.path.abspath(root))
                if os.path.commonpath([norm_p, norm_root]) == norm_root:
                    return True
            except ValueError:
                continue
        return False


def make_handler(ctx: AppContext):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            # Keep stdout reserved for READY banner; log quietly to stderr
            sys.stderr.write("[baas-capture-api] " + (fmt % args) + "\n")

        def _send_json(self, code: int, payload: Any) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _read_json(self) -> Dict[str, Any]:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0:
                return {}
            raw = self.rfile.read(length)
            return json.loads(raw.decode("utf-8"))

        def _query(self) -> Dict[str, str]:
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            return {k: v[0] for k, v in qs.items() if v}

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            route = parsed.path
            q = self._query()

            try:
                if route == "/health":
                    self._send_json(
                        200,
                        {
                            "ok": True,
                            "service": "baas-capture-backend",
                            "version": "1.1.0",
                            "defaultRepo": ctx.default_repo,
                            "sessionsRoot": ctx.store.sessions_root,
                        },
                    )
                    return

                if route == "/config":
                    cfg = ctx.store.load_config()
                    cfg["resolvedAdbPath"] = adb_manager.find_adb_binary()
                    self._send_json(200, cfg)
                    return

                if route == "/devices":
                    probe = q.get("probe", "0") in ("1", "true", "yes")
                    self._send_json(200, adb_manager.list_devices(probe_local=probe))
                    return

                if route == "/devices/health":
                    serial = q.get("serial", "")
                    self._send_json(200, adb_manager.get_device_health(serial))
                    return

                if route == "/repo/audit":
                    repo = ctx.register_repo(q.get("repo", ctx.default_repo), persist=True)
                    self._send_json(200, baas_scanner.build_repo_audit_summary(repo))
                    return

                if route == "/repo/modules":
                    repo = ctx.register_repo(q.get("repo", ctx.default_repo), persist=True)
                    locale = q.get("locale", "Global_zh-tw")
                    self._send_json(
                        200,
                        {
                            "repoRoot": repo,
                            "locale": locale,
                            "modules": baas_scanner.list_modules_with_audit(repo, locale),
                        },
                    )
                    return

                if route == "/session/tasks":
                    repo = ctx.register_repo(q.get("repo", ctx.default_repo), persist=True)
                    locale = q.get("locale", "Global_zh-tw")
                    module_id = q.get("module", "total_assault")
                    data = baas_scanner.get_module_tasks(repo, locale, module_id)
                    sess_dir = ctx.store.session_dir(locale, module_id)
                    sess_meta = ctx.store.load_meta(locale, module_id)
                    captures = sess_meta.get("captures", {})

                    # Merge optional AI-pushed dynamic capture plan overrides
                    plan = ctx.store.load_plan(locale, module_id)
                    plan_items = plan.get("items", {}) if plan else {}
                    if plan and plan.get("displayName"):
                        data["displayName"] = str(plan["displayName"])

                    for task in data["tasks"]:
                        k = task["key"]
                        ov = plan_items.get(k)
                        if isinstance(ov, dict):
                            if "order" in ov:
                                task["order"] = int(ov["order"])
                            if "group" in ov and ov["group"]:
                                task["group"] = str(ov["group"])
                            if "cost" in ov and ov["cost"] in ("free", "cancel", "daily"):
                                task["cost"] = str(ov["cost"])
                            if "title" in ov and ov["title"]:
                                task["title"] = str(ov["title"])
                            if "instruction" in ov and ov["instruction"]:
                                task["instruction"] = str(ov["instruction"])
                            if "caution" in ov:
                                task["caution"] = str(ov["caution"])
                        cap = captures.get(k)
                        if cap and os.path.isfile(cap.get("rawPath", "")):
                            task["capture"] = cap
                        else:
                            task["capture"] = None

                    if plan_items:
                        data["tasks"].sort(key=lambda t: (t["order"], t["key"]))
                        for idx, t in enumerate(data["tasks"], start=1):
                            t["index"] = idx

                    data["sessionDir"] = sess_dir
                    data["lastCapturedKey"] = sess_meta.get("lastCapturedKey")
                    data["planSource"] = plan.get("source") if plan else None
                    data["planUpdatedAt"] = plan.get("updatedAt") if plan else None
                    self._send_json(200, data)
                    return

                if route == "/plan":
                    locale = q.get("locale", "Global_zh-tw")
                    module_id = q.get("module", "total_assault")
                    self._send_json(200, {"plan": ctx.store.load_plan(locale, module_id)})
                    return

                if route == "/hud/state":
                    repo = ctx.register_repo(q.get("repo", ctx.default_repo))
                    ctrl = ctx.store.load_hud_control()
                    self._send_json(
                        200,
                        {
                            "seq": ctrl.get("seq", 0),
                            "repo": ctrl.get("repo"),
                            "locale": ctrl.get("locale"),
                            "module": ctrl.get("module"),
                            "gapsOnly": ctrl.get("gapsOnly"),
                            "activeKey": ctrl.get("activeKey"),
                            "mode": ctrl.get("mode"),
                            "note": ctrl.get("note"),
                            "updatedAt": ctrl.get("updatedAt"),
                            "plansMtime": ctx.store.latest_plans_mtime(),
                            "battlePlanMtime": ctx.store.battle_plan_mtime(),
                            "git": ctx.hud_git_status(repo, allow_cached=q.get("git") == "cached"),
                        },
                    )
                    return

                if route == "/battle/state":
                    repo = ctx.register_repo(q.get("repo", ctx.default_repo))
                    self._send_json(200, ctx.battle.get_state(repo_root=repo))
                    return

                if route == "/repo/git":
                    repo = ctx.register_repo(q.get("repo", ctx.default_repo))
                    self._send_json(200, get_git_status(repo))
                    return

                if route == "/image":
                    img_path = q.get("path", "")
                    if not ctx.is_allowed_image_path(img_path):
                        self._send_json(403, {"error": "Image path not allowed or not found"})
                        return
                    with open(img_path, "rb") as f:
                        blob = f.read()
                    self.send_response(200)
                    self.send_header("Content-Type", "image/png")
                    self.send_header("Content-Length", str(len(blob)))
                    self.send_header("Cache-Control", "no-store")
                    self.end_headers()
                    self.wfile.write(blob)
                    return

                self._send_json(404, {"error": "Unknown endpoint: " + route})
            except Exception as exc:
                self._send_json(500, {"error": str(exc)})

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)
            route = parsed.path
            try:
                body = self._read_json()

                if route == "/config":
                    last_repo = body.get("lastRepo")
                    adb_path = body.get("adbPath")
                    if adb_path is not None:
                        adb_manager.set_custom_adb_path(str(adb_path))
                    if isinstance(last_repo, str) and last_repo.strip():
                        ctx.register_repo(last_repo, persist=False)
                    cfg = ctx.store.save_config(
                        last_repo=str(last_repo) if last_repo is not None else None,
                        adb_path=str(adb_path) if adb_path is not None else None,
                    )
                    cfg["resolvedAdbPath"] = adb_manager.find_adb_binary()
                    self._send_json(200, cfg)
                    return

                if route == "/devices/connect":
                    addr = str(body.get("address", ""))
                    self._send_json(200, adb_manager.connect_device(addr))
                    return

                if route == "/devices/fix-pointer":
                    serial = str(body.get("serial", ""))
                    self._send_json(200, adb_manager.disable_pointer_location(serial))
                    return

                if route == "/capture":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    serial = str(body.get("serial", ""))
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    key = str(body.get("key", ""))
                    if not serial:
                        self._send_json(400, {"error": "未选择 ADB 设备"})
                        return
                    if not key:
                        self._send_json(400, {"error": "缺少模板 key"})
                        return

                    module = baas_scanner.load_module(repo, locale, module_id)
                    if key not in module["x_y_range"]:
                        self._send_json(404, {"error": "未找到模板 key: " + key})
                        return

                    # Take the frame immediately after validating the key, before any session or reference I/O.
                    img = adb_manager.capture_lossless_bgr(serial)
                    capture_record = ctx.save_frame(repo, locale, module_id, module, key, serial, img)
                    self._send_json(200, {"ok": True, "capture": capture_record})
                    return

                if route == "/loupe":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    key = str(body.get("key", ""))
                    box = baas_scanner.load_module(repo, locale, module_id)["x_y_range"].get(key)
                    if box is None:
                        self._send_json(404, {"error": "未找到模板 key: " + key})
                        return
                    cap = ctx.store.load_meta(locale, module_id).get("captures", {}).get(key)
                    if not cap or not os.path.isfile(cap.get("rawPath", "")):
                        self._send_json(404, {"error": "未找到已拍原图: " + key})
                        return
                    loupe_path = _image_ops().ensure_loupe_artifact(
                        cap["rawPath"], cap["loupePath"], box, key
                    )
                    self._send_json(200, {"ok": True, "loupePath": loupe_path})
                    return

                if route == "/capture/clear":
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    key = str(body.get("key", ""))
                    removed = ctx.store.clear_capture(locale, module_id, key, body.get("capturedAt"))
                    self._send_json(200, {"ok": True, "removed": removed})
                    return

                if route == "/session/contact-sheet":
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    sess_dir = ctx.store.session_dir(locale, module_id)
                    sess_meta = ctx.store.load_meta(locale, module_id)
                    out_path = os.path.join(sess_dir, "preview", "contact_sheet.png")
                    sheet = _image_ops().render_session_contact_sheet(sess_meta.get("captures", {}), out_path)
                    self._send_json(200, {"ok": True, "sheet": sheet})
                    return

                if route == "/plan/push":
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    items = body.get("items", {})
                    if not isinstance(items, dict) or not items:
                        self._send_json(400, {"error": "items must be a non-empty object keyed by template key"})
                        return
                    plan_doc = {
                        "locale": locale,
                        "module": module_id,
                        "displayName": body.get("displayName"),
                        "source": str(body.get("source", "mcp")),
                        "updatedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                        "items": items,
                    }
                    saved = ctx.store.save_plan(locale, module_id, plan_doc)
                    self._send_json(200, {"ok": True, "planPath": saved, "itemCount": len(items)})
                    return

                if route == "/plan/clear":
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    removed = ctx.store.clear_plan(locale, module_id)
                    self._send_json(200, {"ok": True, "removed": removed})
                    return

                if route == "/hud/command":
                    ctrl = ctx.store.push_hud_control(
                        repo=body.get("repo"),
                        locale=body.get("locale"),
                        module=body.get("module"),
                        gaps_only=body.get("gapsOnly"),
                        active_key=body.get("activeKey"),
                        note=body.get("note"),
                        mode=body.get("mode"),
                    )
                    self._send_json(200, {"ok": True, "control": ctrl})
                    return

                if route == "/battle/plan":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    if isinstance(body.get("upsertItem"), dict):
                        ctx.battle.upsert_item(body["upsertItem"])
                    else:
                        auto_sc = body.get("autoSkillCasts")
                        ctx.battle.save_plan(
                            items=body.get("items"),
                            dataset_root=body.get("datasetRoot"),
                            server=body.get("server"),
                            language=body.get("language"),
                            auto_skill_casts=bool(auto_sc) if auto_sc is not None else None,
                        )
                    self._send_json(200, ctx.battle.get_state(repo_root=repo))
                    return

                if route == "/battle/select":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    item_id = str(body.get("itemId", "")).strip()
                    if item_id:
                        ctx.battle.select_item(item_id)
                    self._send_json(200, ctx.battle.get_state(repo_root=repo))
                    return

                if route == "/battle/start":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    serial = str(body.get("serial", "")).strip()
                    item_id = body.get("itemId")
                    fps_ov = body.get("fps")
                    dur_ov = body.get("duration")
                    auto_sc = body.get("autoSkillCasts")
                    state = ctx.battle.start_recording(
                        serial=serial,
                        adb_path=adb_manager.find_adb_binary(),
                        item_id=str(item_id) if item_id else None,
                        fps_override=float(fps_ov) if fps_ov is not None else None,
                        duration_override=float(dur_ov) if dur_ov is not None else None,
                        auto_skill_casts=bool(auto_sc) if auto_sc is not None else None,
                        repo_root=repo,
                    )
                    self._send_json(200, state)
                    return

                if route == "/battle/stop":
                    res = ctx.battle.stop_recording()
                    self._send_json(200, res)
                    return

                if route == "/battle/mark":
                    res = ctx.battle.mark_frame()
                    self._send_json(200, res)
                    return

                if route == "/battle/assemble":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    serial = str(body.get("serial", "")).strip()
                    item_id = body.get("itemId")
                    state = ctx.battle.start_auto_formation(
                        serial=serial,
                        adb_path=adb_manager.find_adb_binary(),
                        item_id=str(item_id) if item_id else None,
                        repo_root=repo,
                    )
                    self._send_json(200, state)
                    return

                if route == "/battle/autorun/start":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    serial = str(body.get("serial", "")).strip()
                    item_ids = body.get("itemIds")
                    fps_ov = body.get("fps")
                    dur_ov = body.get("duration")
                    auto_sc = body.get("autoSkillCasts")
                    reenter_last = bool(body.get("reenterAfterLast", True))
                    state = ctx.battle.start_autorun(
                        serial=serial,
                        adb_path=adb_manager.find_adb_binary(),
                        item_ids=list(item_ids) if isinstance(item_ids, list) else None,
                        fps_override=float(fps_ov) if fps_ov is not None else None,
                        duration_override=float(dur_ov) if dur_ov is not None else None,
                        auto_skill_casts=bool(auto_sc) if auto_sc is not None else None,
                        repo_root=repo,
                        reenter_after_last=reenter_last,
                    )
                    self._send_json(200, state)
                    return

                if route == "/battle/autorun/stop":
                    res = ctx.battle.stop_autorun()
                    self._send_json(200, res)
                    return

                if route == "/battle/delete":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    sample_id = str(body.get("sampleId", "")).strip()
                    item_id = body.get("itemId")
                    if not sample_id:
                        self._send_json(400, {"error": "缺少 sampleId"})
                        return
                    state = ctx.battle.delete_recording(
                        sample_id=sample_id,
                        item_id=str(item_id) if item_id else None,
                        repo_root=repo,
                    )
                    self._send_json(200, state)
                    return

                if route == "/repo/git/checkout":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    branch = str(body.get("branch", "")).strip()
                    create_from = body.get("createFrom")
                    res = checkout_git_branch(repo, branch, create_from=str(create_from) if create_from else None)
                    self._send_json(200, res)
                    return

                if route == "/crop/suggest":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    key = str(body.get("key", ""))
                    margin = int(body.get("margin", 2))
                    mod_data = baas_scanner.get_module_tasks(repo, locale, module_id)
                    task = next((t for t in mod_data["tasks"] if t["key"] == key), None)
                    if task is None:
                        self._send_json(404, {"error": "Key not found in module: " + key})
                        return
                    sess_meta = ctx.store.load_meta(locale, module_id)
                    cap = sess_meta.get("captures", {}).get(key)
                    if not cap or not os.path.isfile(cap.get("rawPath", "")):
                        self._send_json(404, {"error": "No captured raw frame for key: " + key})
                        return
                    suggestion = _image_ops().suggest_tight_box(
                        raw_path=cap["rawPath"],
                        seed_box=tuple(task["box"]),
                        margin=margin,
                    )
                    self._send_json(200, {"ok": True, "suggestion": suggestion})
                    return

                if route == "/crop/apply":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    key = str(body.get("key", ""))
                    box_list = body.get("box")
                    if not isinstance(box_list, list) or len(box_list) != 4:
                        self._send_json(400, {"error": "box must be [x1, y1, x2, y2]"})
                        return
                    box = (int(box_list[0]), int(box_list[1]), int(box_list[2]), int(box_list[3]))
                    module = baas_scanner.load_module(repo, locale, module_id)
                    if key not in module["x_y_range"]:
                        self._send_json(404, {"error": "未找到模板 key: " + key})
                        return
                    with ctx.store.edit_session(locale, module_id) as meta:
                        cap = meta["captures"].get(key)
                        ctx.store.check_version(cap, body.get("capturedAt"))
                        if not cap or not os.path.isfile(cap.get("rawPath", "")):
                            self._send_json(404, {"error": "No captured raw frame for key: " + key})
                            return
                        res = _image_ops().apply_crop_to_repo(
                            raw_path=cap["rawPath"],
                            tpl_dir=os.path.join(repo, "src", "images", locale, module["path"]),
                            xy_range_file=module["file"],
                            key=key,
                            box=box,
                        )
                    self._send_json(200, {"ok": True, "result": res})
                    return

                if route == "/verify":
                    repo = ctx.register_repo(str(body.get("repo", ctx.default_repo)))
                    locale = str(body.get("locale", "Global_zh-tw"))
                    module_id = str(body.get("module", "total_assault"))
                    sess_dir = ctx.store.session_dir(locale, module_id)
                    raw_dir = os.path.join(sess_dir, "raw")
                    report = _image_ops().verify_module_with_baas(
                        repo_root=repo, locale=locale, module_id=module_id, raw_dir=raw_dir
                    )
                    self._send_json(200, report)
                    return

                self._send_json(404, {"error": "Unknown endpoint: " + route})
            except StaleCaptureError as exc:
                self._send_json(409, {"error": str(exc)})
            except Exception as exc:
                self._send_json(500, {"error": str(exc)})

    return Handler


def _start_parent_watchdog(parent_pid: int, server: ThreadingHTTPServer) -> None:
    """Exit cleanly if the owning GUI shell dies abruptly (e.g. Force Quit / SIGTERM)."""
    if parent_pid <= 1:
        return

    def _watch():
        while True:
            time.sleep(2.0)
            alive = True
            if sys.platform == "win32":
                try:
                    import ctypes
                    kernel32 = ctypes.windll.kernel32
                    handle = kernel32.OpenProcess(0x100000, False, parent_pid)  # SYNCHRONIZE
                    if not handle:
                        alive = False
                    else:
                        wait_res = kernel32.WaitForSingleObject(handle, 0)
                        kernel32.CloseHandle(handle)
                        if wait_res == 0:
                            alive = False
                except Exception:
                    alive = True
            else:
                try:
                    os.kill(parent_pid, 0)
                except ProcessLookupError:
                    alive = False
                except PermissionError:
                    alive = True
                except OSError:
                    alive = False
                if alive and os.getppid() == 1:
                    alive = False
            if not alive:
                server.shutdown()
                return

    t = threading.Thread(target=_watch, name="parent-watchdog", daemon=True)
    t.start()


def main():
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            try:
                stream.reconfigure(encoding="utf-8", errors="replace")
            except Exception:
                pass

    parser = argparse.ArgumentParser(description="BAAS Capture shared HTTP backend")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=0, help="0 chooses a free localhost port")
    parser.add_argument("--repo", default="")
    parser.add_argument("--sessions-dir", default=default_sessions_root())
    parser.add_argument("--parent-pid", type=int, default=0, help="Auto-exit if parent PID terminates")
    args = parser.parse_args()

    # Fast ~1ms module spec check so missing OpenCV/NumPy fails immediately with exit code 42
    if importlib.util.find_spec("cv2") is None or importlib.util.find_spec("numpy") is None:
        sys.stderr.write("Missing required packages: cv2, numpy\n")
        sys.exit(42)

    ctx = AppContext(default_repo=args.repo, sessions_root=args.sessions_dir)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(ctx))
    _start_parent_watchdog(args.parent_pid, server)
    actual_port = server.server_address[1]
    print("READY http://%s:%d" % (args.host, actual_port), flush=True)
    _prewarm_cv_stack()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        ctx.battle.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
