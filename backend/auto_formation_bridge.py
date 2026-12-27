#!/usr/bin/env python3
"""Bridge between BAAS Capture's Battle Recorder and BAAS core.matcher auto-formation.

Auto-discovers the active BAAS repository or git worktree containing
`core/matcher/formation_planner.py`, resolves student names (including dual-form
disambiguation and `(借)` assistant hints), opens the Quick Formation modal if
currently on the outer Formation Edit screen, runs `assemble_team`, and confirms
cleanly back to the outer battle launch screen.
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import os
import re
import subprocess
import sys
import time
from typing import Any, Callable, Dict, List, Optional, Tuple

import cv2
import numpy as np

BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import adb_manager  # noqa: E402
import battle_autorun  # noqa: E402

# Outer Formation Edit screen -> "快速編輯 / Quick Formation" button (1280x720)
OUTER_QUICK_FORMATION_XY = (1195, 185)
# Inner Quick Formation modal -> "確認 / Confirm" button (1280x720)
QF_MODAL_CONFIRM_XY = (1166, 600)

_SUBPROCESS_KWARGS: Dict[str, Any] = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def _has_formation_planner(repo_dir: str) -> bool:
    if not repo_dir:
        return False
    p = os.path.join(repo_dir, "core", "matcher", "formation_planner.py")
    a = os.path.join(repo_dir, "src", "assets", "icon_matcher")
    return os.path.isfile(p) and os.path.isdir(a)


def _formation_repo_priority(repo_dir: str) -> int:
    """Prefer hardened auto-formation worktrees (e.g. feat/auto-formation-hardening) over older checkouts."""
    score = 0
    if "core-auto-formation" in repo_dir:
        score += 10
    init_py = os.path.join(repo_dir, "core", "matcher", "__init__.py")
    try:
        with open(init_py, "r", encoding="utf-8") as f:
            txt = f.read()
        if "is_formation_screen" in txt:
            score += 5
    except OSError:
        pass
    return score


def _git_worktrees(repo_root: str) -> List[str]:
    if not repo_root or not os.path.isdir(repo_root):
        return []
    try:
        res = subprocess.run(
            ["git", "-C", repo_root, "worktree", "list", "--porcelain"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=3.0,
            **_SUBPROCESS_KWARGS,
        )
        if res.returncode != 0:
            return []
        paths: List[str] = []
        for line in res.stdout.decode("utf-8", errors="replace").splitlines():
            if line.startswith("worktree "):
                wt = line[len("worktree "):].strip()
                if wt:
                    paths.append(wt)
        return paths
    except Exception:
        return []


def discover_formation_repo(repo_root: str = "") -> Optional[str]:
    candidates: List[str] = []
    env_repo = os.environ.get("BAAS_FORMATION_REPO", "").strip()
    if env_repo:
        candidates.append(os.path.abspath(os.path.expanduser(env_repo)))
    if repo_root and repo_root.strip():
        norm = os.path.abspath(os.path.expanduser(repo_root.strip()))
        candidates.append(norm)
        candidates.extend(_git_worktrees(norm))

    home = os.path.expanduser("~")
    default_baas = os.path.join(home, "Projects", "BAAlis", "blue_archive_auto_script")
    if os.path.isdir(default_baas):
        candidates.append(default_baas)
        candidates.extend(_git_worktrees(default_baas))

    seen = set()
    matched: List[str] = []
    for cand in candidates:
        if not cand or cand in seen:
            continue
        seen.add(cand)
        if _has_formation_planner(cand):
            matched.append(cand)
    if not matched:
        return None
    matched.sort(key=_formation_repo_priority, reverse=True)
    return matched[0]


def _fallback_is_formation_screen(frame: Any, mode: Optional[str] = None, _server: Optional[str] = None) -> bool:
    """Fallback Quick Formation / FRR modal detector for upstream branches predating PR #684."""
    if frame is None or not isinstance(frame, np.ndarray) or frame.ndim != 3:
        return False
    f = frame if frame.shape[:2] == (720, 1280) else cv2.resize(frame, (1280, 720), interpolation=cv2.INTER_AREA)
    if float(cv2.cvtColor(f[66:106, 1140:1215], cv2.COLOR_BGR2GRAY).mean()) < 200.0:
        return False
    x_dark = float((cv2.cvtColor(f[72:102, 1226:1258], cv2.COLOR_BGR2GRAY) < 120).mean())
    if not (0.04 <= x_dark <= 0.45):
        return False
    btn = f[572:624, 1095:1245]
    sky = float(((btn[:, :, 0] > 185) & (btn[:, :, 1] > 170) & ((btn[:, :, 0].astype(np.int16) - btn[:, :, 2].astype(np.int16)) > 45)).mean())
    if sky < 0.45:
        return False
    strip = f[551:554, 450:510]
    rb_diff = float(strip[:, :, 2].astype(np.float32).mean() - strip[:, :, 0].astype(np.float32).mean())
    is_frr, is_qf = rb_diff >= 60.0, rb_diff <= -80.0
    if mode == "frr":
        return is_frr
    if mode == "qf":
        return is_qf
    return is_frr or is_qf


def _fallback_is_outer_formation_screen(frame: Any, _mode: Optional[str] = None, _server: Optional[str] = None) -> bool:
    return battle_autorun.is_outer_formation_edit(frame)


def _ensure_matcher_imported(formation_repo: str):
    norm = os.path.abspath(formation_repo)
    if norm not in sys.path:
        sys.path.insert(0, norm)
    from core.matcher import FormationSpec, assemble_team, get_catalog
    from core.matcher.catalog import AmbiguousDualFormError
    from core.matcher import formation_matcher as _fm

    is_form = getattr(_fm, "is_formation_screen", _fallback_is_formation_screen)
    is_outer = getattr(_fm, "is_outer_formation_screen", _fallback_is_outer_formation_screen)
    spec_fields = {f.name for f in dataclasses.fields(FormationSpec)} if dataclasses.is_dataclass(FormationSpec) else set()
    return {
        "FormationSpec": FormationSpec,
        "assemble_team": assemble_team,
        "get_catalog": get_catalog,
        "is_formation_screen": is_form,
        "is_outer_formation_screen": is_outer,
        "AmbiguousDualFormError": AmbiguousDualFormError,
        "supports_borrow": "borrow" in spec_fields,
        "supports_notice_confirm": hasattr(_fm, "is_confirm_notice_popup_open"),
    }


def _disambiguate_dual_form(catalog: Any, candidates: Tuple[str, ...], hint_text: str) -> str:
    low = (hint_text or "").lower()
    want_dealer = any(k in low for k in ("(攻)", "（攻）", "攻击", "攻擊", "dealer", "attack"))
    want_tank = any(k in low for k in ("(防)", "（防）", "防御", "防禦", "tank"))
    if want_dealer or want_tank:
        target_role = "DamageDealer" if want_dealer else "Tanker"
        for uid in candidates:
            entry = catalog.student_by_uid.get(uid) or {}
            if entry.get("tactic_role") == target_role:
                return uid
            pname = str(entry.get("path_name") or "").lower()
            if want_dealer and "dealer" in pname:
                return uid
            if want_tank and "tank" in pname:
                return uid
    return candidates[0]


def _resolve_single_student(catalog: Any, raw: str, hint_text: str, ambiguous_err_cls: type) -> str:
    cleaned = str(raw or "").strip()
    if not cleaned:
        raise ValueError("空的学生名称")
    try:
        uid = catalog.resolve_student(cleaned)
    except ambiguous_err_cls as exc:
        cands = getattr(exc, "candidates", ()) or ()
        if not cands:
            raise
        uid = _disambiguate_dual_form(catalog, tuple(cands), hint_text)
    if not uid:
        raise ValueError(f"图标库未识别学生：{cleaned}")
    return str(uid)


def _infer_borrow_from_display(
    catalog: Any,
    resolved_uids: List[str],
    formation_display: str,
) -> Optional[str]:
    """Detect `(借)` / `（借）` markers in formationDisplay and match to one of the resolved UIDs."""
    if not formation_display or ("(借)" not in formation_display and "（借）" not in formation_display):
        return None
    tokens = re.split(r"[·•|,，/]+", formation_display)
    borrow_tokens = [t for t in tokens if "(借)" in t or "（借）" in t]
    if not borrow_tokens:
        return None

    # Common Simplified Chinese BA community nicknames -> official CN name fragments
    nickname_hints = {
        "礼春": "春香（礼服）",
        "礼服春香": "春香（礼服）",
        "武爱": "爱丽丝（武装）",
        "临战爱丽丝": "爱丽丝（武装）",
        "临战柚子": "柚子（武装）",
        "水168": "伊吕波（泳装）",
        "水伊吕波": "伊吕波（泳装）",
        "水圣娅": "圣娅（泳装）",
        "水星野": "星野（泳装）",
        "水大叔": "星野（泳装）",
        "临战星野": "星野（武装）",
        "临战时": "时（武装）",
        "礼服满": "满（礼服）",
        "水伊吹": "伊吹（泳装）",
        "水渚": "渚（泳装）",
        "黑子": "白子＊恐怖",
        "魔法铃美": "铃美（魔法）",
        "魔法玲纱": "玲纱（魔法）",
    }

    for bt in borrow_tokens:
        clean = re.sub(r"[\(（]借[\)）]", "", bt).strip()
        if not clean:
            continue
        mapped = nickname_hints.get(clean, clean)
        for uid in resolved_uids:
            entry = catalog.student_by_uid.get(uid) or {}
            names = [
                str(entry.get(k) or "")
                for k in ("cn_name", "tw_name", "en_name", "jp_name", "kr_name")
            ]
            if any(mapped and (mapped in n or n in mapped) for n in names if n):
                return uid
    return None


def resolve_formation_plan(catalog: Any, item: Dict[str, Any], ambiguous_err_cls: type) -> Dict[str, Any]:
    raw_list = item.get("formation") or []
    if isinstance(raw_list, str):
        raw_list = [x.strip() for x in raw_list.split(",") if x.strip()]
    if not raw_list:
        raise ValueError("当前局未填写英文/UID 阵容（formation 为空），无法自动编队")

    hint_text = " ".join([
        str(item.get("formationDisplay") or ""),
        str(item.get("note") or ""),
        " ".join(str(t) for t in (item.get("tags") or [])),
    ])

    strikers: List[str] = []
    specials: List[str] = []
    all_uids: List[str] = []
    for raw in raw_list:
        uid = _resolve_single_student(catalog, str(raw), hint_text, ambiguous_err_cls)
        all_uids.append(uid)
        entry = catalog.student_by_uid.get(uid) or {}
        if entry.get("squad_type") == "Support":
            specials.append(uid)
        else:
            strikers.append(uid)

    borrow_raw = str(item.get("borrow") or "").strip()
    borrow_uid: Optional[str] = None
    if borrow_raw:
        borrow_uid = _resolve_single_student(catalog, borrow_raw, hint_text, ambiguous_err_cls)
    else:
        borrow_uid = _infer_borrow_from_display(catalog, all_uids, str(item.get("formationDisplay") or ""))

    # Place borrowed unit at the LAST slot of its row so left-to-right selection never needs a placeholder hole
    if borrow_uid:
        if borrow_uid in strikers:
            strikers = [u for u in strikers if u != borrow_uid] + [borrow_uid]
        elif borrow_uid in specials:
            specials = [u for u in specials if u != borrow_uid] + [borrow_uid]

    slot_count = int(item.get("slotCount") or 3)
    mode = "frr" if (slot_count >= 5 or len(strikers) > 4 or len(specials) > 2) else "qf"

    return {
        "mode": mode,
        "strikers": tuple(strikers),
        "specials": tuple(specials),
        "borrow_uid": borrow_uid,
        "borrow_if_unavailable": borrow_uid is None,
    }


class _AdbBaasAdapter:
    """Minimal duck-typed BAAS adapter driving `core.matcher.assemble_team` directly via ADB."""

    def __init__(self, serial: str, adb_path: str, server: str = "Global"):
        self.serial = serial
        self.adb = adb_path or adb_manager.find_adb_binary()
        self.server = server
        self.identifier = server
        self.latest_img_array = None

    def get_screenshot_array(self):
        img = adb_manager.capture_lossless_bgr(self.serial)
        self.latest_img_array = img
        return img

    def update_screenshot_array(self):
        return self.get_screenshot_array()

    def click(self, x, y, wait_over=True, duration=0.1, **_kw):
        subprocess.run(
            [self.adb, "-s", self.serial, "shell", "input", "tap", str(int(x)), str(int(y))],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
            timeout=5.0,
            **_SUBPROCESS_KWARGS,
        )
        time.sleep(max(0.22, float(duration or 0.1)))

    def swipe(self, x1, y1, x2, y2, duration=0.35, post_sleep_time=0.5, **_kw):
        ms = max(120, int(round(float(duration) * 1000)))
        subprocess.run(
            [
                self.adb, "-s", self.serial, "shell", "input", "swipe",
                str(int(x1)), str(int(y1)), str(int(x2)), str(int(y2)), str(ms),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
            timeout=5.0,
            **_SUBPROCESS_KWARGS,
        )
        time.sleep(max(0.45, float(post_sleep_time or 0.45)))


def _friendly_error(code: Optional[str], raw_msg: Optional[str]) -> str:
    c = (code or "").upper()
    if c == "NOT_FORMATION_SCREEN":
        return "请先进入游戏的「模擬總力戰 編輯」或「快速編輯」界面后再点一键编队"
    if c == "ASSISTANT_UNAVAILABLE":
        return "当前界面没有「幫手」助战页签（请确认处于总力战/模拟战编队界面）"
    if c == "SCAN_INCOMPLETE":
        return "列表滚动未到底，请重试一次一键编队"
    if c == "CLEAR_FAILED":
        return "清空旧阵容失败，请确认没有弹窗遮挡后重试"
    if raw_msg:
        return raw_msg
    return f"自动编队失败 ({code or 'UNKNOWN'})"


def run_auto_formation(
    serial: str,
    adb_path: str,
    item: Dict[str, Any],
    server: str = "Global",
    repo_root: str = "",
    on_stage: Optional[Callable[[str], None]] = None,
) -> Dict[str, Any]:
    def _stage(msg: str) -> None:
        if on_stage:
            on_stage(msg)

    formation_repo = discover_formation_repo(repo_root)
    if not formation_repo:
        raise RuntimeError("未找到带自动编队模块（core/matcher/formation_planner.py）的 BAAS 仓库或 worktree")

    _stage("解析目标阵容与双形态/助战配置…")
    m = _ensure_matcher_imported(formation_repo)
    catalog = m["get_catalog"]()
    resolved = resolve_formation_plan(catalog, item, m["AmbiguousDualFormError"])
    mode = resolved["mode"]

    baas = _AdbBaasAdapter(serial=serial, adb_path=adb_path, server=server)
    t0 = time.perf_counter()

    _stage("检测当前编队界面…")
    frame = baas.get_screenshot_array()
    in_modal = bool(m["is_formation_screen"](frame, mode, server))
    if not in_modal:
        if mode == "qf" and m["is_outer_formation_screen"](frame, mode, server):
            _stage("正在打开「快速編輯」…")
            baas.click(*OUTER_QUICK_FORMATION_XY, duration=0.65)
            deadline = time.monotonic() + 2.5
            while time.monotonic() < deadline:
                frame = baas.get_screenshot_array()
                if m["is_formation_screen"](frame, mode, server):
                    in_modal = True
                    break
                time.sleep(0.25)
    if not in_modal:
        raise RuntimeError("请先进入游戏的「編輯」或「快速編輯」界面后再点一键编队")

    borrow_desc = ""
    if resolved["borrow_uid"]:
        b_entry = catalog.student_by_uid.get(resolved["borrow_uid"]) or {}
        borrow_desc = f"（含助战 {b_entry.get('cn_name') or resolved['borrow_uid']}）"
    _stage(f"正在自动勾选 {len(resolved['strikers'])}+{len(resolved['specials'])} 阵容{borrow_desc}…")

    if resolved["borrow_uid"] and not m.get("supports_borrow", False):
        raise RuntimeError(
            "当前 BAAS 分支的 FormationSpec 尚不支持自动借助战，请切换或 worktree 检出 PR #684（feat/auto-formation-hardening）"
        )

    use_upstream_confirm = (mode == "qf") and bool(m.get("supports_notice_confirm", False))
    spec_kwargs: Dict[str, Any] = {
        "mode": mode,
        "strikers": resolved["strikers"],
        "specials": resolved["specials"],
        "strict_special_order": False,
        "confirm": use_upstream_confirm,
    }
    if m.get("supports_borrow", False):
        spec_kwargs["borrow"] = resolved["borrow_uid"]
        spec_kwargs["borrow_if_unavailable"] = resolved["borrow_if_unavailable"]
    spec = m["FormationSpec"](**spec_kwargs)
    res = m["assemble_team"](baas, spec, server=server)
    if not res.ok:
        raise RuntimeError(_friendly_error(res.error_code, res.error_message))

    # Confirm and wait for modal close animation back to outer launch screen
    confirmed = bool(use_upstream_confirm and getattr(res, "confirmed", False))
    if mode == "qf" and not confirmed:
        _stage("正在点击「確認」返回出击界面…")
        for _attempt in range(2):
            baas.click(*QF_MODAL_CONFIRM_XY, duration=0.55)
            deadline = time.monotonic() + 2.4
            while time.monotonic() < deadline:
                cur = baas.get_screenshot_array()
                if battle_autorun.is_notice_confirm_popup(cur):
                    _stage("检测到跨部队调人确认弹窗，正在点击「確認」…")
                    baas.click(*battle_autorun.NOTICE_CONFIRM_XY, duration=0.55)
                    deadline = time.monotonic() + 2.4
                    continue
                if (not m["is_formation_screen"](cur, mode, server)) and m["is_outer_formation_screen"](cur, mode, server):
                    confirmed = True
                    break
                time.sleep(0.22)
            if confirmed:
                break

    elapsed = round(time.perf_counter() - t0, 1)
    borrowed_uid = getattr(res, "borrowed_uid", None)
    borrowed_name = ""
    if borrowed_uid:
        b_entry = catalog.student_by_uid.get(borrowed_uid) or {}
        borrowed_name = str(b_entry.get("cn_name") or borrowed_uid)

    summary = f"自动编队完成（{len(res.strikers)}+{len(res.specials)}，耗时 {elapsed}s"
    if borrowed_name:
        summary += f"，已借 {borrowed_name}"
    summary += "）"

    return {
        "ok": True,
        "confirmed": confirmed,
        "mode": mode,
        "strikers": list(res.strikers),
        "specials": list(res.specials),
        "borrowedUid": borrowed_uid,
        "borrowedName": borrowed_name,
        "switchedDualForms": list(getattr(res, "switched_dual_forms", ()) or ()),
        "pagesScanned": int(getattr(res, "pages_scanned", 0) or 0),
        "elapsedSec": elapsed,
        "message": summary,
    }


def _emit(payload: Dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            try:
                stream.reconfigure(encoding="utf-8", errors="replace")
            except Exception:
                pass

    p = argparse.ArgumentParser(description="Isolated auto-formation worker subprocess")
    p.add_argument("--serial", required=True)
    p.add_argument("--adb-path", default="")
    p.add_argument("--server", default="Global")
    p.add_argument("--repo-root", default="")
    p.add_argument("--item-json", required=True)
    args = p.parse_args()
    try:
        item = json.loads(args.item_json)
        res = run_auto_formation(
            serial=args.serial,
            adb_path=args.adb_path,
            item=item,
            server=args.server,
            repo_root=args.repo_root,
            on_stage=lambda msg: _emit({"event": "stage", "stage": msg}),
        )
        _emit({"event": "done", **res})
        return 0
    except Exception as exc:
        _emit({"event": "error", "message": str(exc)})
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
