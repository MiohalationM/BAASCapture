#!/usr/bin/env python3
"""Unattended Battle Auto-Run Queue engine for BAAS Capture.

Orchestrates the verified Mock Total Assault (`模擬總力戰`) capture loop:
  1. Verify safe Mock Total Assault entry (`模擬總力戰 編輯` or `模擬總力戰` active room).
  2. For each pending queue item:
     a. Run isolated `auto_formation_bridge.py` subprocess (4+2 / dual-form / borrow).
     b. Tap `出擊`, wait for Pure Combat HUD (auto-skipping Boss intro cutscene).
     c. Verify & enable `AUTO` battle toggle.
     d. Run isolated lossless `battle_worker.py` MCAP recording (0 extra ADB interference).
     e. Pause -> `前往大廳` -> `確認` (resets squad progress & keeps Boss 100% HP + all 6 students fresh!).
     f. Tap `再次進入` -> `再次進入` back to `模擬總力戰 編輯` for the next queued battle.
"""

from __future__ import annotations

import os
import subprocess
import sys
import threading
import time
from typing import Any, Callable, Dict, List, Optional, Tuple

import cv2
import numpy as np

BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import adb_manager  # noqa: E402
import baas_scanner  # noqa: E402

# Verified 1280x720 coordinates (Global / JP / CN standard 16:9 layout)
OUTER_LAUNCH_XY = (1155, 650)        # 模擬總力戰 編輯 / 編輯總力戰 -> 出擊
CUTSCENE_SKIP_TAP_XY = (640, 360)    # Center tap to summon Boss intro skip prompt
NOTICE_CANCEL_XY = (510, 505)        # Notice popup left grey button (取消)
NOTICE_CONFIRM_XY = (760, 505)       # Notice popup right cyan button (確認)
COMBAT_PAUSE_XY = (1232, 48)         # Combat HUD top-right Pause (||)
COMBAT_AUTO_XY = (1215, 678)         # Combat HUD bottom-right AUTO toggle
PAUSE_LOBBY_XY = (725, 542)          # Pause modal -> 前往大廳 (resets squad progress!)
LOBBY_MOCK_REENTER_XY = (1135, 185)  # 常驻 模擬總力戰 active room card -> 再次進入
LOBBY_SEASON_REENTER_XY = (1157, 219)  # 当期开放 總力戰 active practice room card -> 再次進入
LOBBY_REENTER_XY = LOBBY_MOCK_REENTER_XY
ROOM_INFO_REENTER_XY = (1045, 546)   # Room Info popup -> cyan 再次進入 (works for both 2-btn & 3-btn)
ROOM_INFO_PRACTICE_XY_GLOBAL = (790, 544)  # 当期开放 總力戰 房間資訊 -> 模擬戰 (Global / JP)
ROOM_INFO_PRACTICE_XY_CN = (808, 524)      # 当期开放 總力戰 房間資訊 -> 模拟战 (CN)
FALLBACK_CONFIRM_XY = (640, 650)     # Neutral confirm tap if battle ended early
BATTLE_COMPLETE_CONFIRM_XY = (1160, 665)  # Battle Complete / Result screen bottom-right cyan 確認

# Official BAAS_Cpp 1280x720 EX skill card centers (3-slot normal/TA & 5-slot FRR)
SKILL_SLOTS_3: Tuple[Tuple[int, int], ...] = (
    (926, 586),
    (1024, 586),
    (1127, 586),
)
SKILL_SLOTS_5: Tuple[Tuple[int, int], ...] = (
    (742, 586),
    (836, 586),
    (930, 586),
    (1024, 586),
    (1118, 586),
)
# Official BAAS_Cpp red cancel bar sample points at y=663 when slot 0/1/2 is raised in aiming dark-screen
SKILL_SELECTED_BAR_Y = 663
SKILL_SELECTED_BAR_XS_3: Tuple[Tuple[int, ...], ...] = (
    (851, 869, 893, 920, 931),
    (953, 967, 994, 1023, 1033),
    (1056, 1063, 1089, 1106, 1132),
)
# Battlefield tap targets: enemy/center-right zone first, then ally formation fallback zone
ENEMY_CAST_TARGETS_XY: Tuple[Tuple[int, int], ...] = (
    (860, 340),
    (760, 360),
    (920, 325),
)
ALLY_FALLBACK_TARGETS_XY: Tuple[Tuple[int, int], ...] = (
    (385, 405),
    (470, 365),
    (320, 455),
    (545, 430),
)

_SUBPROCESS_KWARGS: Dict[str, Any] = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def _valid_frame(frame: Optional[np.ndarray]) -> bool:
    return (
        frame is not None
        and isinstance(frame, np.ndarray)
        and frame.ndim == 3
        and frame.shape[0] == 720
        and frame.shape[1] == 1280
        and frame.shape[2] >= 3
    )


def _ratio(mask: np.ndarray) -> float:
    return float(mask.mean()) if mask.size else 0.0


def is_combat_hud(frame: Optional[np.ndarray]) -> bool:
    """Detect active pure-combat HUD (Pause box + dark || bars + blue Cost orb)."""
    if not _valid_frame(frame):
        return False
    pbox = frame[22:72, 1208:1258]
    p_w = _ratio((pbox[:, :, 0] > 200) & (pbox[:, :, 1] > 200) & (pbox[:, :, 2] > 200))
    if p_w < 0.60:
        return False
    pbar = frame[35:58, 1222:1244]
    p_d = _ratio((pbar[:, :, 0] < 110) & (pbar[:, :, 1] < 110) & (pbar[:, :, 2] < 110))
    if not (0.20 <= p_d <= 0.65):
        return False
    cost = frame[652:702, 780:825]
    c_b = _ratio((cost[:, :, 0] > 90) & ((cost[:, :, 0].astype(np.int16) - cost[:, :, 2].astype(np.int16)) > 25))
    return c_b >= 0.40


def is_auto_enabled(frame: Optional[np.ndarray]) -> bool:
    """Detect whether the yellow AUTO combat button is toggled ON."""
    if not is_combat_hud(frame):
        return False
    assert frame is not None
    ab = frame[656:700, 1166:1264]
    a_y = _ratio((ab[:, :, 2] > 210) & (ab[:, :, 1] > 180) & (ab[:, :, 0] < 90))
    return a_y >= 0.45


def is_skill_slot_selected(frame: Optional[np.ndarray], slot_idx: int, slot_count: int = 3) -> bool:
    """Detect whether EX skill slot `slot_idx` is currently raised in bullet-time aiming mode.

    Matches BAAS_Cpp `fight_slot_{0,1,2}_selected` crimson cancel bar under the raised card
    (RGB ~ (202, 45, 46) at y=663), with tolerant bounds for cross-server gamma and 5-slot FRR.
    """
    if not _valid_frame(frame):
        return False
    assert frame is not None
    if slot_count == 3 and 0 <= slot_idx < len(SKILL_SELECTED_BAR_XS_3):
        xs = SKILL_SELECTED_BAR_XS_3[slot_idx]
        hits = 0
        for x in xs:
            b, g, r = (int(frame[SKILL_SELECTED_BAR_Y, x, 0]),
                       int(frame[SKILL_SELECTED_BAR_Y, x, 1]),
                       int(frame[SKILL_SELECTED_BAR_Y, x, 2]))
            if 170 <= r <= 240 and 15 <= g <= 80 and 15 <= b <= 80 and (r - g) >= 110:
                hits += 1
        return hits >= 3

    slots = SKILL_SLOTS_5 if slot_count == 5 else SKILL_SLOTS_3
    if not (0 <= slot_idx < len(slots)):
        return False
    cx = slots[slot_idx][0]
    x1 = max(0, cx - 44)
    x2 = min(1280, cx + 44)
    strip = frame[655:672, x1:x2]
    red_mask = (
        (strip[:, :, 2] >= 170)
        & (strip[:, :, 1] <= 85)
        & (strip[:, :, 0] <= 85)
        & ((strip[:, :, 2].astype(np.int16) - strip[:, :, 1].astype(np.int16)) >= 105)
    )
    return _ratio(red_mask) >= 0.25


def find_selected_skill_slot(frame: Optional[np.ndarray], slot_count: int = 3) -> Optional[int]:
    """Return index of currently raised EX skill card (0..slot_count-1), or None."""
    if not _valid_frame(frame):
        return None
    count = 5 if slot_count == 5 else 3
    for idx in range(count):
        if is_skill_slot_selected(frame, idx, slot_count=count):
            return idx
    return None


def find_ally_target_points(frame: Optional[np.ndarray], max_points: int = 4) -> List[Tuple[int, int]]:
    """Locate visible student body tap points directly below green ally HP bars, with safe fallbacks."""
    points: List[Tuple[int, int]] = []
    if _valid_frame(frame):
        assert frame is not None
        roi = frame[130:540, 80:920]
        # Bright ally HP green bar (G strongly dominates R & B even in V~90 aiming overlay)
        b = roi[:, :, 0].astype(np.int16)
        g = roi[:, :, 1].astype(np.int16)
        r = roi[:, :, 2].astype(np.int16)
        green_mask = ((g >= 150) & ((g - r) >= 45) & ((g - b) >= 45)).astype(np.uint8)
        n_labels, _labels, stats, centroids = cv2.connectedComponentsWithStats(green_mask, connectivity=8)
        bars: List[Tuple[int, int, int]] = []
        for i in range(1, n_labels):
            bw = int(stats[i, cv2.CC_STAT_WIDTH])
            bh = int(stats[i, cv2.CC_STAT_HEIGHT])
            if 18 <= bw <= 90 and 2 <= bh <= 14 and (bw / max(1, bh)) >= 2.5:
                cx = int(round(centroids[i][0])) + 80
                cy = int(round(centroids[i][1])) + 130
                bars.append((bw, cx, min(555, cy + 42)))
        bars.sort(key=lambda t: t[0], reverse=True)
        for _bw, cx, cy in bars:
            if all(abs(cx - px) > 38 or abs(cy - py) > 38 for px, py in points):
                points.append((cx, cy))
                if len(points) >= max_points:
                    break

    for fx, fy in ALLY_FALLBACK_TARGETS_XY:
        if len(points) >= max_points:
            break
        if all(abs(fx - px) > 35 or abs(fy - py) > 35 for px, py in points):
            points.append((fx, fy))
    return points


def compute_skill_cast_schedule(duration_sec: float, cast_count: Optional[int] = None) -> List[float]:
    """Compute recording-relative trigger times (sec) for automated AUTO-off manual EX casts."""
    if duration_sec <= 0:
        # Manual-stop mode: trigger periodically every 28s starting at 16s
        n = cast_count if (cast_count is not None and cast_count > 0) else 6
        return [round(16.0 + 28.0 * i, 2) for i in range(n)]

    if duration_sec < 12.0:
        return []

    if cast_count is None:
        if duration_sec >= 80.0:
            n = 3
        elif duration_sec >= 35.0:
            n = 2
        else:
            n = 1
    else:
        n = max(0, int(cast_count))

    if n == 0:
        return []
    if n == 1:
        return [round(max(4.0, min(duration_sec - 9.0, duration_sec * 0.35)), 2)]

    start_t = min(18.0, max(5.0, duration_sec * 0.20))
    end_t = max(start_t, duration_sec - 12.0)
    if end_t - start_t < 6.0:
        return [round(start_t, 2)]
    step = (end_t - start_t) / float(n - 1)
    return [round(start_t + step * i, 2) for i in range(n)]


def run_manual_skill_cast_cycle(
    *,
    driver: AdbDriver,
    stop_event: threading.Event,
    slot_count: int = 3,
    round_index: int = 0,
    hold_aim_sec: float = 1.8,
    mark_fn: Optional[Callable[[], Any]] = None,
    on_stage: Optional[Callable[[str], None]] = None,
) -> Dict[str, Any]:
    """Execute one safe AUTO-off -> raise EX card -> hold dark-screen aiming -> cast -> AUTO-on cycle.

    Never raises fatal errors so recording always continues uninterrupted.
    """
    def _stage(msg: str) -> None:
        if on_stage:
            on_stage(msg)

    slots = SKILL_SLOTS_5 if slot_count == 5 else SKILL_SLOTS_3
    n_slots = len(slots)

    cur = driver.capture()
    if not is_combat_hud(cur):
        return {"attempted": False, "aimed": False, "casted": False, "reason": "not_in_combat"}

    # 1. Pause AUTO so the AI doesn't immediately spend cost before we raise a skill card
    if is_auto_enabled(cur):
        _stage(f"技能暗屏 #{round_index + 1}：暂关 AUTO…")
        for _ in range(3):
            if stop_event.is_set():
                return {"attempted": False, "aimed": False, "casted": False, "reason": "stopped"}
            driver.tap(*COMBAT_AUTO_XY, sleep_after=0.35)
            cur = driver.capture()
            if not is_auto_enabled(cur):
                break

    if stop_event.is_set():
        return {"attempted": False, "aimed": False, "casted": False, "reason": "stopped"}

    # 2. Try rotating EX skill slots until one raises into bullet-time aiming dark-screen
    selected_slot: Optional[int] = find_selected_skill_slot(cur, slot_count=n_slots)
    tapped_slot: Optional[int] = None
    aimed = False
    casted = False

    if selected_slot is None:
        for offset in range(n_slots):
            if stop_event.is_set():
                break
            idx = (round_index + offset) % n_slots
            sx, sy = slots[idx]
            tapped_slot = idx
            _stage(f"技能暗屏 #{round_index + 1}：尝试提起技能卡 {idx + 1}…")
            driver.tap(sx, sy, sleep_after=0.45)
            cur = driver.capture()
            selected_slot = find_selected_skill_slot(cur, slot_count=n_slots)
            if selected_slot is not None:
                break
            # If HUD disappeared right after tap, a non-targeted instant EX 2D animation fired!
            if not is_combat_hud(cur):
                casted = True
                break

    # 3. Hold real V~90 bullet-time aiming dark-screen, auto-mark frame, then cast
    if selected_slot is not None and not stop_event.is_set():
        aimed = True
        if mark_fn is not None:
            try:
                mark_fn()
            except Exception:
                pass
        _stage(f"技能暗屏 #{round_index + 1}：保持瞄准暗屏 {hold_aim_sec:.1f}s…")
        if _sleep_interruptible(stop_event, hold_aim_sec):
            # Recording stopped mid-aim; cancel raised card cleanly
            sx, _ = slots[selected_slot]
            driver.tap(sx, 658, sleep_after=0.2)
            return {"attempted": True, "aimed": True, "casted": False, "slot": selected_slot, "reason": "stopped_mid_aim"}

        # Pass A: try enemy / ground / directional battlefield target first
        ex, ey = ENEMY_CAST_TARGETS_XY[round_index % len(ENEMY_CAST_TARGETS_XY)]
        _stage(f"技能暗屏 #{round_index + 1}：释放 EX 技能…")
        driver.tap(ex, ey, sleep_after=0.45)
        cur = driver.capture()
        still_sel = find_selected_skill_slot(cur, slot_count=n_slots)

        if still_sel is None:
            casted = True
        else:
            # Pass B: ally-targeted buff/heal EX (e.g. Kisaki / Ako / Himari / Swimsuit Seia)
            ally_pts = find_ally_target_points(cur, max_points=3)
            for ax, ay in ally_pts:
                if stop_event.is_set():
                    break
                driver.tap(ax, ay, sleep_after=0.40)
                cur = driver.capture()
                still_sel = find_selected_skill_slot(cur, slot_count=n_slots)
                if still_sel is None:
                    casted = True
                    break

            # Pass C: safety cancel if card is still raised so game never stays in slow-mo
            if still_sel is not None and not stop_event.is_set():
                sx, _ = slots[still_sel]
                driver.tap(sx, 658, sleep_after=0.30)

    # 4. Restore AUTO ON once combat HUD is back (wait briefly if a 2D EX cutscene is playing)
    if not stop_event.is_set():
        _sleep_interruptible(stop_event, 0.85)
        wait_hud_deadline = time.monotonic() + 3.5
        while not stop_event.is_set() and time.monotonic() < wait_hud_deadline:
            cur = driver.capture()
            if is_combat_hud(cur):
                break
            _sleep_interruptible(stop_event, 0.35)

        if not stop_event.is_set() and is_combat_hud(cur) and not is_auto_enabled(cur):
            _stage(f"技能暗屏 #{round_index + 1}：恢复 AUTO…")
            for _ in range(3):
                if stop_event.is_set():
                    break
                driver.tap(*COMBAT_AUTO_XY, sleep_after=0.35)
                chk = driver.capture()
                if is_auto_enabled(chk):
                    break

        if not stop_event.is_set():
            _stage(f"技能暗屏 #{round_index + 1} 完成，继续无损录制…")

    return {
        "attempted": True,
        "aimed": aimed,
        "casted": casted,
        "slot": selected_slot if selected_slot is not None else tapped_slot,
    }


class CombatSkillChoreographer:
    """Background daemon that injects realistic AUTO-off manual EX aiming + casts during recording."""

    def __init__(
        self,
        *,
        driver: AdbDriver,
        duration_sec: float,
        slot_count: int = 3,
        cast_count: Optional[int] = None,
        hold_aim_sec: float = 1.8,
        ready_event: Optional[threading.Event] = None,
        mark_fn: Optional[Callable[[], Any]] = None,
        on_stage: Optional[Callable[[str], None]] = None,
        on_cast_done: Optional[Callable[[Dict[str, Any]], None]] = None,
    ):
        self.driver = driver
        self.duration_sec = float(duration_sec)
        self.slot_count = int(slot_count or 3)
        self.schedule = compute_skill_cast_schedule(self.duration_sec, cast_count=cast_count)
        self.hold_aim_sec = float(hold_aim_sec)
        self.ready_event = ready_event
        self.mark_fn = mark_fn
        self.on_stage = on_stage
        self.on_cast_done = on_cast_done
        self._stop = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self.completed_cycles: List[Dict[str, Any]] = []

    def start(self) -> None:
        if not self.schedule:
            return
        self._thread = threading.Thread(
            target=self._run,
            name="battle-skill-choreo",
            daemon=True,
        )
        self._thread.start()

    def stop_and_join(self, timeout: float = 3.0) -> None:
        self._stop.set()
        if self._thread is not None and self._thread.is_alive():
            self._thread.join(timeout=timeout)

    def _run(self) -> None:
        if self.ready_event is not None:
            # Wait up to 10s for battle_worker to start streaming frame 0
            deadline = time.monotonic() + 10.0
            while not self._stop.is_set() and not self.ready_event.is_set() and time.monotonic() < deadline:
                self._stop.wait(0.1)
            if self._stop.is_set():
                return

        t0 = time.monotonic()
        for round_idx, target_sec in enumerate(self.schedule):
            wait_sec = target_sec - (time.monotonic() - t0)
            if wait_sec > 0 and _sleep_interruptible(self._stop, wait_sec):
                return
            if self._stop.is_set():
                return
            try:
                res = run_manual_skill_cast_cycle(
                    driver=self.driver,
                    stop_event=self._stop,
                    slot_count=self.slot_count,
                    round_index=round_idx,
                    hold_aim_sec=self.hold_aim_sec,
                    mark_fn=self.mark_fn,
                    on_stage=self.on_stage,
                )
                self.completed_cycles.append(res)
                if self.on_cast_done:
                    self.on_cast_done(res)
            except Exception:
                # Never interrupt an active lossless recording due to transient ADB tap/capture hiccup
                pass


def is_notice_confirm_popup(frame: Optional[np.ndarray]) -> bool:
    """Detect standard 2-button Notice modal (`是否跳過？` / `要前往大廳嗎？`)."""
    if not _valid_frame(frame):
        return False
    assert frame is not None
    nb = frame[475:535, 655:875]
    nb_c = _ratio((nb[:, :, 0] > 200) & (nb[:, :, 1] > 170) & (nb[:, :, 2] < 140))
    if nb_c < 0.70:
        return False
    nh = frame[175:230, 420:860]
    nh_w = _ratio((nh[:, :, 0] > 220) & (nh[:, :, 1] > 220) & (nh[:, :, 2] > 220))
    return nh_w >= 0.55


def is_room_info_reenter_popup(frame: Optional[np.ndarray]) -> bool:
    """Detect Total Assault Room Info popup showing the cyan `再次進入` button."""
    if not _valid_frame(frame):
        return False
    assert frame is not None
    ri = frame[515:580, 910:1120]
    ri_c = _ratio((ri[:, :, 0] > 200) & (ri[:, :, 1] > 175) & (ri[:, :, 2] < 150))
    if ri_c < 0.65:
        return False
    rh = frame[115:165, 420:860]
    rh_w = _ratio((rh[:, :, 0] > 220) & (rh[:, :, 1] > 220) & (rh[:, :, 2] > 220))
    return rh_w >= 0.70


def is_room_info_practice_popup(frame: Optional[np.ndarray]) -> bool:
    """Detect active-season Room Info popup with yellow `入場` on right & `模擬戰` on left."""
    if not _valid_frame(frame):
        return False
    assert frame is not None
    rh = frame[115:165, 420:860]
    rh_w = _ratio((rh[:, :, 0] > 220) & (rh[:, :, 1] > 220) & (rh[:, :, 2] > 220))
    if rh_w < 0.70:
        return False
    ry = frame[515:578, 955:1130]
    ry_y = _ratio((ry[:, :, 2] > 215) & (ry[:, :, 1] > 185) & (ry[:, :, 0] < 115))
    if ry_y < 0.55:
        return False
    lp = frame[515:578, 715:875]
    lp_bright = _ratio((lp[:, :, 0] > 195) & (lp[:, :, 1] > 185) & (lp[:, :, 2] > 140))
    return lp_bright >= 0.55


def is_pause_modal(frame: Optional[np.ndarray]) -> bool:
    """Detect in-combat Pause modal containing the cyan `前往大廳` button."""
    if not _valid_frame(frame):
        return False
    assert frame is not None
    pbox = frame[22:72, 1208:1258]
    p_w = _ratio((pbox[:, :, 0] > 200) & (pbox[:, :, 1] > 200) & (pbox[:, :, 2] > 200))
    if p_w >= 0.20:
        return False
    ph = frame[130:175, 420:860]
    ph_w = _ratio((ph[:, :, 0] > 225) & (ph[:, :, 1] > 225) & (ph[:, :, 2] > 225))
    if ph_w < 0.80:
        return False
    pl = frame[515:570, 625:815]
    pl_c = _ratio((pl[:, :, 0] > 215) & (pl[:, :, 1] > 185) & (pl[:, :, 2] < 165))
    if pl_c < 0.50:
        return False
    return (
        (not is_notice_confirm_popup(frame))
        and (not is_room_info_reenter_popup(frame))
        and (not is_room_info_practice_popup(frame))
    )


def find_lobby_reenter_xy(frame: Optional[np.ndarray]) -> Optional[Tuple[int, int]]:
    """Return tap coordinate for active room's cyan `再次進入` in either Mock or active-season TA lobby."""
    if not _valid_frame(frame):
        return None
    assert frame is not None
    if (
        is_pause_modal(frame)
        or is_notice_confirm_popup(frame)
        or is_room_info_reenter_popup(frame)
        or is_room_info_practice_popup(frame)
    ):
        return None
    re_mock = frame[160:215, 1075:1195]
    if _ratio((re_mock[:, :, 0] > 200) & (re_mock[:, :, 1] > 175) & (re_mock[:, :, 2] < 170)) >= 0.55:
        return LOBBY_MOCK_REENTER_XY
    re_season = frame[198:248, 1095:1215]
    if _ratio((re_season[:, :, 0] > 200) & (re_season[:, :, 1] > 175) & (re_season[:, :, 2] < 170)) >= 0.55:
        return LOBBY_SEASON_REENTER_XY
    return None


def is_mock_lobby_reenter(frame: Optional[np.ndarray]) -> bool:
    """Detect Total Assault Lobby (either Mock or active-season) with a cyan `再次進入` card button."""
    return find_lobby_reenter_xy(frame) is not None


def is_outer_formation_edit(frame: Optional[np.ndarray]) -> bool:
    """Detect outer Formation Edit screen (`1部隊..4部隊` + `STRIKER` + yellow `出擊`)."""
    if not _valid_frame(frame):
        return False
    assert frame is not None
    if (
        is_pause_modal(frame)
        or is_notice_confirm_popup(frame)
        or is_room_info_reenter_popup(frame)
        or is_room_info_practice_popup(frame)
    ):
        return False
    go = frame[615:690, 1095:1245]
    go_y = _ratio((go[:, :, 2] > 220) & (go[:, :, 1] > 195) & (go[:, :, 0] < 110))
    if go_y < 0.65:
        return False
    sb = frame[155:455, 0:155]
    sb_w = _ratio((sb[:, :, 0] > 225) & (sb[:, :, 1] > 225) & (sb[:, :, 2] > 225))
    if sb_w < 0.45:
        return False
    st = frame[545:595, 10:155]
    st_w = _ratio((st[:, :, 0] > 230) & (st[:, :, 1] > 230) & (st[:, :, 2] > 230))
    return st_w >= 0.55


def classify_screen(frame: Optional[np.ndarray]) -> str:
    """Return canonical screen state label for diagnostics & tests."""
    if not _valid_frame(frame):
        return "invalid"
    if is_combat_hud(frame):
        return "combat_auto_on" if is_auto_enabled(frame) else "combat_auto_off"
    if is_notice_confirm_popup(frame):
        return "notice_confirm"
    if is_room_info_reenter_popup(frame):
        return "room_info_reenter"
    if is_room_info_practice_popup(frame):
        return "room_info_practice"
    if is_pause_modal(frame):
        return "pause_modal"
    if is_outer_formation_edit(frame):
        return "outer_formation_edit"
    if is_mock_lobby_reenter(frame):
        return "mock_lobby_reenter"
    return "other"


def _resolve_locale_name(server: str, language: str) -> str:
    srv = (server or "Global").strip()
    lang = (language or "zh-tw").strip()
    if srv.lower() == "global":
        return f"Global_{lang}"
    return srv


def _direct_roi_match(frame: np.ndarray, tpl_path: str, box: Tuple[int, int, int, int]) -> float:
    if not os.path.isfile(tpl_path):
        return 0.0
    tpl = cv2.imread(tpl_path, cv2.IMREAD_COLOR)
    if tpl is None:
        return 0.0
    x1, y1, x2, y2 = box
    if x1 < 0 or y1 < 0 or x2 > frame.shape[1] or y2 > frame.shape[0]:
        return 0.0
    roi = frame[y1:y2, x1:x2]
    if roi.shape != tpl.shape:
        return 0.0
    res = cv2.matchTemplate(roi, tpl, cv2.TM_CCOEFF_NORMED)
    return float(res[0, 0]) if res.size else 0.0


def detect_ticket_spend_popup(
    frame: Optional[np.ndarray],
    repo_root: str = "",
    server: str = "Global",
    language: str = "zh-tw",
) -> Optional[str]:
    """Detect real Total Assault ticket-consumption popups using BAAS's 5-locale templates."""
    if not _valid_frame(frame):
        return None
    assert frame is not None
    if not repo_root or not os.path.isdir(repo_root):
        return None

    primary = _resolve_locale_name(server, language)
    locales = [primary] + [
        loc for loc in ("Global_zh-tw", "Global_en-us", "Global_ko-kr", "CN", "JP") if loc != primary
    ]
    for locale in locales:
        try:
            mod = baas_scanner.load_module(repo_root, locale, "total_assault")
        except Exception:
            continue
        tpl_dir = os.path.join(repo_root, "src", "images", locale, mod["path"])
        for key, label in (
            ("use-ticket-notice", "正式总力战扣票确认弹窗"),
            ("use-ticket-notice-insurance", "正式总力战扣票确认弹窗"),
            ("inadequate-ticket", "总力战入场券不足弹窗"),
        ):
            box = mod["x_y_range"].get(key)
            if not box:
                continue
            score = _direct_roi_match(frame, os.path.join(tpl_dir, f"{key}.png"), tuple(box))
            if score >= 0.85:
                return (
                    f"安全中止：检测到{label}（{locale}/{key} 匹配度 {score:.2f}），"
                    "已自动点「取消」避免消耗票券；请确认使用「模擬戰」或「模擬總力戰」"
                )
    return None


class AdbDriver:
    """Thin lossless screencap + input tap driver for Auto-Run Queue.

    When ``live_frame_path`` is supplied (populated by ``battle_worker.py`` directly
    from its active ``RawFrameServer`` RGBA stream), ``capture()`` reads the latest
    in-flight frame with zero ADB / SurfaceFlinger contention, falling back to
    ``adb screencap`` only if the snapshot is absent or stale.
    """

    def __init__(self, serial: str, adb_path: str, live_frame_path: str = ""):
        self.serial = serial
        self.adb = adb_path or adb_manager.find_adb_binary()
        self.live_frame_path = live_frame_path or ""
        self._last_tap_wall_ts = 0.0

    def _read_live_frame(self) -> Optional[np.ndarray]:
        if not self.live_frame_path:
            return None
        expected_bytes = 1280 * 720 * 4
        # After a tap, wait briefly for the active 30 FPS stream to publish a post-tap frame
        min_mtime = self._last_tap_wall_ts + 0.05 if self._last_tap_wall_ts > 0 else 0.0
        deadline = time.monotonic() + (0.28 if min_mtime > 0 else 0.0)
        while True:
            try:
                st = os.stat(self.live_frame_path)
                age = time.time() - st.st_mtime
                if st.st_size == expected_bytes and age <= 1.5 and st.st_mtime >= min_mtime:
                    with open(self.live_frame_path, "rb") as f:
                        raw = f.read()
                    if len(raw) == expected_bytes:
                        rgba = np.frombuffer(raw, dtype=np.uint8).reshape((720, 1280, 4))
                        return cv2.cvtColor(rgba, cv2.COLOR_RGBA2BGR)
            except OSError:
                pass
            if time.monotonic() >= deadline:
                return None
            time.sleep(0.04)

    def capture(self) -> np.ndarray:
        live = self._read_live_frame()
        if live is not None:
            return live
        return adb_manager.capture_lossless_bgr(self.serial)

    def tap(self, x: int, y: int, sleep_after: float = 0.25) -> None:
        subprocess.run(
            [self.adb, "-s", self.serial, "shell", "input", "tap", str(int(x)), str(int(y))],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
            timeout=5.0,
            **_SUBPROCESS_KWARGS,
        )
        self._last_tap_wall_ts = time.time()
        if sleep_after > 0:
            time.sleep(sleep_after)


def _sleep_interruptible(stop_event: threading.Event, seconds: float) -> bool:
    """Sleep up to `seconds`, returning True immediately if `stop_event` was set."""
    if seconds <= 0:
        return stop_event.is_set()
    return stop_event.wait(timeout=seconds)


def _wait_until(
    driver: AdbDriver,
    stop_event: threading.Event,
    predicate: Callable[[np.ndarray], bool],
    timeout_sec: float,
    poll_sec: float = 0.35,
) -> Optional[np.ndarray]:
    deadline = time.monotonic() + timeout_sec
    while not stop_event.is_set():
        frame = driver.capture()
        if predicate(frame):
            return frame
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return None
        _sleep_interruptible(stop_event, min(poll_sec, remaining))
    return None


def _ensure_on_outer_edit(
    driver: AdbDriver,
    stop_event: threading.Event,
    on_stage: Callable[[str], None],
    repo_root: str,
    server: str,
    language: str,
) -> None:
    frame = driver.capture()
    ticket_blk = detect_ticket_spend_popup(frame, repo_root=repo_root, server=server, language=language)
    if ticket_blk:
        driver.tap(*NOTICE_CANCEL_XY, sleep_after=0.35)
        raise RuntimeError(ticket_blk)

    if is_outer_formation_edit(frame):
        return

    reenter_xy = find_lobby_reenter_xy(frame)
    if reenter_xy is not None:
        on_stage("检测到进行中的模拟房间，正在点击「再次進入」…")
        driver.tap(*reenter_xy, sleep_after=0.55)
        popup = _wait_until(
            driver,
            stop_event,
            lambda f: is_room_info_reenter_popup(f) or is_room_info_practice_popup(f),
            timeout_sec=5.0,
        )
        if stop_event.is_set():
            return
        if popup is None:
            driver.tap(*reenter_xy, sleep_after=0.55)
            popup = _wait_until(
                driver,
                stop_event,
                lambda f: is_room_info_reenter_popup(f) or is_room_info_practice_popup(f),
                timeout_sec=4.0,
            )
        if stop_event.is_set():
            return
        if popup is None:
            raise RuntimeError("点击「再次進入」后未弹出房間資訊窗口，请检查模拟器界面")
        frame = popup

    if is_room_info_reenter_popup(frame):
        on_stage("正在确认「再次進入」返回编队界面…")
        driver.tap(*ROOM_INFO_REENTER_XY, sleep_after=0.8)
        landed = _wait_until(driver, stop_event, is_outer_formation_edit, timeout_sec=14.0)
        if stop_event.is_set():
            return
        if landed is None:
            raise RuntimeError("确认「再次進入」后未能进入编队界面")
        return

    if is_room_info_practice_popup(frame):
        practice_xy = ROOM_INFO_PRACTICE_XY_CN if (server or "").strip().upper() == "CN" else ROOM_INFO_PRACTICE_XY_GLOBAL
        on_stage("检测到当期总力战房间信息，正在点击「模擬戰」（0 票）…")
        driver.tap(*practice_xy, sleep_after=0.8)
        landed = _wait_until(driver, stop_event, is_outer_formation_edit, timeout_sec=14.0)
        if stop_event.is_set():
            return
        if landed is None:
            raise RuntimeError("点击「模擬戰」后未能进入编队界面")
        return

    raise RuntimeError(
        f"当前画面（{classify_screen(frame)}）无法启动自动连录，请先进入编队页、房間資訊（含模擬戰）或带「再次進入」的总力战/模拟总力战大厅"
    )


def _enter_combat_and_enable_auto(
    driver: AdbDriver,
    stop_event: threading.Event,
    on_stage: Callable[[str], None],
    repo_root: str,
    server: str,
    language: str,
    enter_timeout_sec: float = 45.0,
) -> None:
    frame = driver.capture()
    if not is_outer_formation_edit(frame):
        raise RuntimeError(f"点击出击前未处于编队界面（当前：{classify_screen(frame)}）")

    on_stage("点击「出擊」进入战斗…")
    driver.tap(*OUTER_LAUNCH_XY, sleep_after=0.6)
    launch_t = time.monotonic()
    retried_launch = False
    last_skip_tap_t = 0.0
    combat_frame: Optional[np.ndarray] = None

    while not stop_event.is_set():
        elapsed = time.monotonic() - launch_t
        if elapsed > enter_timeout_sec:
            break
        cur = driver.capture()
        if is_combat_hud(cur):
            combat_frame = cur
            break

        # STRICT TICKET-SPEND GUARD: never confirm a real Total Assault ticket dialog!
        ticket_blk = detect_ticket_spend_popup(cur, repo_root=repo_root, server=server, language=language)
        if ticket_blk:
            driver.tap(*NOTICE_CANCEL_XY, sleep_after=0.35)
            raise RuntimeError(ticket_blk)

        # Even if templates are unavailable, ANY Notice popup appearing BEFORE we tapped cutscene-skip
        # is a pre-battle warning (real TA ticket confirmation or incomplete squad) -> CANCEL & ABORT!
        if last_skip_tap_t == 0.0 and is_notice_confirm_popup(cur):
            driver.tap(*NOTICE_CANCEL_XY, sleep_after=0.35)
            raise RuntimeError(
                "安全中止：点击「出擊」后弹出出击前确认窗（疑似正式总力战扣票弹窗或未满编提示），"
                "已自动点「取消」避免扣票；请确认处于「模擬戰 / 模擬總力戰」后重试"
            )

        # If still sitting on outer edit after 3.5s, retry 出擊 once
        if elapsed >= 3.5 and not retried_launch and is_outer_formation_edit(cur):
            retried_launch = True
            on_stage("重试点击「出擊」…")
            driver.tap(*OUTER_LAUNCH_XY, sleep_after=0.6)
            continue

        # Only confirm a Notice popup if we ourselves tapped the screen to skip Boss intro
        if last_skip_tap_t > 0 and (time.monotonic() - last_skip_tap_t) <= 3.0 and is_notice_confirm_popup(cur):
            on_stage("自动跳过 Boss 开场动画…")
            driver.tap(*NOTICE_CONFIRM_XY, sleep_after=0.6)
            last_skip_tap_t = 0.0
            continue

        if elapsed >= 5.5 and (time.monotonic() - last_skip_tap_t) >= 3.2 and not is_outer_formation_edit(cur):
            on_stage("等待进入纯战斗画面（尝试跳过开场动画）…")
            driver.tap(*CUTSCENE_SKIP_TAP_XY, sleep_after=0.45)
            last_skip_tap_t = time.monotonic()
            continue

        _sleep_interruptible(stop_event, 0.35)

    if stop_event.is_set():
        return
    if combat_frame is None:
        raise RuntimeError("等待进入纯战斗画面超时（45s），自动连录已停止")

    # Ensure AUTO is toggled ON
    if not is_auto_enabled(combat_frame):
        on_stage("检测到 AUTO 未开启，正在自动打开 AUTO…")
        for _ in range(3):
            if stop_event.is_set():
                return
            driver.tap(*COMBAT_AUTO_XY, sleep_after=0.45)
            chk = driver.capture()
            if is_auto_enabled(chk):
                break
        else:
            on_stage("未能确认 AUTO 已亮起，仍继续录制…")
    else:
        on_stage("已进入纯战斗画面且 AUTO 已开启，准备开录…")

    # Brief settle so tap ripple / fade clears before frame 0
    _sleep_interruptible(stop_event, 0.5)


def _try_pause_and_exit_to_lobby(
    driver: AdbDriver,
    stop_event: threading.Event,
    on_stage: Callable[[str], None],
) -> bool:
    """From live combat HUD, open Pause -> click 前往大廳 -> confirm Notice. Returns True if confirmed."""
    pause_frame: Optional[np.ndarray] = None
    for _ in range(3):
        if stop_event.is_set():
            return False
        driver.tap(*COMBAT_PAUSE_XY, sleep_after=0.55)
        pause_frame = _wait_until(driver, stop_event, is_pause_modal, timeout_sec=3.0)
        if pause_frame is not None:
            break
        cur_chk = driver.capture()
        if not is_combat_hud(cur_chk):
            return False
    if stop_event.is_set() or pause_frame is None:
        return False

    on_stage("点击「前往大廳」保持 Boss 满血与学生未出战…")
    driver.tap(*PAUSE_LOBBY_XY, sleep_after=0.55)
    confirm = _wait_until(driver, stop_event, is_notice_confirm_popup, timeout_sec=4.0)
    if stop_event.is_set():
        return False
    if confirm is None:
        driver.tap(*PAUSE_LOBBY_XY, sleep_after=0.55)
        confirm = _wait_until(driver, stop_event, is_notice_confirm_popup, timeout_sec=3.5)
    if stop_event.is_set():
        return False
    if confirm is None:
        raise RuntimeError("点击「前往大廳」后未弹出确认框，请检查模拟器")
    driver.tap(*NOTICE_CONFIRM_XY, sleep_after=0.9)
    return True


def _exit_combat_to_lobby_and_reenter(
    driver: AdbDriver,
    stop_event: threading.Event,
    on_stage: Callable[[str], None],
    reenter_edit: bool,
    repo_root: str,
    server: str,
    language: str,
) -> None:
    on_stage("录屏完成，正在通过「前往大廳」重置部队进度…")
    _sleep_interruptible(stop_event, 0.4)
    if stop_event.is_set():
        return

    exited_via_pause = False
    cur = driver.capture()
    if is_combat_hud(cur):
        exited_via_pause = _try_pause_and_exit_to_lobby(driver, stop_event, on_stage)
        if stop_event.is_set():
            return

    # Wait for Mock Lobby with `再次進入` (also catches combat resuming after a P2/EX cutscene!)
    on_stage("等待返回模擬總力戰大厅…")
    deadline = time.monotonic() + 30.0
    landed_lobby: Optional[np.ndarray] = None
    last_fallback_tap = 0.0
    fallback_step = 0
    while not stop_event.is_set() and time.monotonic() < deadline:
        cur = driver.capture()
        if is_mock_lobby_reenter(cur):
            landed_lobby = cur
            break
        if is_outer_formation_edit(cur):
            return
        # If recording ended mid-cutscene (e.g. Boss P2 transition or EX animation),
        # combat HUD reappears a few seconds later -> pause & exit cleanly instead of looping!
        if (not exited_via_pause) and is_combat_hud(cur):
            on_stage("动画结束已回到战斗，正在点击暂停「前往大廳」…")
            exited_via_pause = _try_pause_and_exit_to_lobby(driver, stop_event, on_stage)
            if exited_via_pause:
                deadline = max(deadline, time.monotonic() + 20.0)
                on_stage("等待返回模擬總力戰大厅…")
            continue
        # If stuck on post-battle Defeat/Victory/Battle Complete screen, alternate bottom-right 確認 & neutral confirm
        if (time.monotonic() - last_fallback_tap) >= 3.0 and (not is_combat_hud(cur)) and (not is_pause_modal(cur)) and (not is_notice_confirm_popup(cur)):
            if (deadline - time.monotonic()) < 24.0:
                tap_xy = BATTLE_COMPLETE_CONFIRM_XY if (fallback_step % 2 == 0) else FALLBACK_CONFIRM_XY
                fallback_step += 1
                driver.tap(*tap_xy, sleep_after=0.4)
                last_fallback_tap = time.monotonic()
                continue
        _sleep_interruptible(stop_event, 0.45)

    if stop_event.is_set():
        return
    if landed_lobby is None:
        raise RuntimeError("退出战斗后未能在 30s 内返回模擬總力戰大厅")

    if reenter_edit:
        _ensure_on_outer_edit(
            driver=driver,
            stop_event=stop_event,
            on_stage=on_stage,
            repo_root=repo_root,
            server=server,
            language=language,
        )


def run_autorun_queue(
    *,
    driver: AdbDriver,
    items: List[Dict[str, Any]],
    stop_event: threading.Event,
    assemble_fn: Callable[[Dict[str, Any], Callable[[str], None]], None],
    record_fn: Callable[[Dict[str, Any]], Dict[str, Any]],
    on_progress: Callable[[Dict[str, Any]], None],
    repo_root: str = "",
    server: str = "Global",
    language: str = "zh-tw",
    reenter_after_last: bool = True,
) -> Dict[str, Any]:
    """Execute the full unattended queue across `items`."""
    total = len(items)
    if total == 0:
        raise ValueError("没有待录制的队列项")

    completed = 0
    results: List[Dict[str, Any]] = []

    def _emit(item_id: Optional[str], title: str, idx: int, stage: str) -> None:
        on_progress({
            "itemId": item_id,
            "itemTitle": title,
            "currentIndex": idx,
            "totalCount": total,
            "completedCount": completed,
            "stage": stage,
        })

    _emit(items[0]["id"], str(items[0].get("title") or items[0]["id"]), 1, "检查模擬總力戰安全入口…")
    _ensure_on_outer_edit(
        driver=driver,
        stop_event=stop_event,
        on_stage=lambda s: _emit(items[0]["id"], str(items[0].get("title") or items[0]["id"]), 1, s),
        repo_root=repo_root,
        server=server,
        language=language,
    )
    if stop_event.is_set():
        return {"cancelled": True, "completedCount": completed, "totalCount": total, "results": results}

    for idx, item in enumerate(items, start=1):
        if stop_event.is_set():
            return {"cancelled": True, "completedCount": completed, "totalCount": total, "results": results}

        item_id = str(item["id"])
        title = str(item.get("title") or item_id)

        def _stage(msg: str, _id=item_id, _t=title, _i=idx) -> None:
            _emit(_id, _t, _i, msg)

        # 1. Auto-formation (skipped only if formation list is empty)
        if item.get("formation"):
            _stage("正在自动编队…")
            assemble_fn(item, _stage)
            if stop_event.is_set():
                return {"cancelled": True, "completedCount": completed, "totalCount": total, "results": results}

        # 2. Launch -> skip Boss intro -> enable AUTO
        _enter_combat_and_enable_auto(
            driver=driver,
            stop_event=stop_event,
            on_stage=_stage,
            repo_root=repo_root,
            server=server,
            language=language,
        )
        if stop_event.is_set():
            return {"cancelled": True, "completedCount": completed, "totalCount": total, "results": results}

        # 3. Record lossless MCAP
        fps = float(item.get("fps") or 30.0)
        dur = float(item.get("duration") or 50.0)
        if dur <= 0:
            dur = 50.0
        _stage(f"正在无损录制 {int(round(fps))} FPS / {int(round(dur))}s…")
        rec = record_fn(item)
        if stop_event.is_set():
            return {"cancelled": True, "completedCount": completed, "totalCount": total, "results": results}
        completed += 1
        results.append(rec)

        # 4. Exit via `前往大廳` (preserves Boss 100% HP & all 6 students) -> Re-enter for next battle
        need_reenter = (idx < total) or reenter_after_last
        _exit_combat_to_lobby_and_reenter(
            driver=driver,
            stop_event=stop_event,
            on_stage=_stage,
            reenter_edit=need_reenter,
            repo_root=repo_root,
            server=server,
            language=language,
        )

    return {
        "cancelled": False,
        "completedCount": completed,
        "totalCount": total,
        "results": results,
    }
