#!/usr/bin/env python3
"""Bridge between BAAS Capture and BAAS `core.student_status` full Box & build scanner.

Uses Apple Silicon native macOS Vision (`vision_ocr_helper`) as a zero-dependency,
~25ms/crop multi-worker OCR engine so BAAS's `core/student_status/scanner.py` can
run headlessly over ADB on macOS and export canonical `baas_student_status_report_v1` JSON.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import queue
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

import cv2
import numpy as np

BACKEND_DIR = os.path.dirname(os.path.abspath(__file__))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

import adb_manager  # noqa: E402

VISION_OCR_BIN = os.path.join(BACKEND_DIR, "vision_ocr_helper")
VISION_OCR_SWIFT = os.path.join(BACKEND_DIR, "vision_ocr_helper.swift")

# Top-right Home icon (1280x720) present across Total Assault, Roster, Detail, etc.
TOP_RIGHT_HOME_XY = (1235, 25)

_SUBPROCESS_KWARGS: Dict[str, Any] = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def _has_student_status_module(repo_dir: str) -> bool:
    if not repo_dir:
        return False
    return (
        os.path.isfile(os.path.join(repo_dir, "core", "student_status", "scanner.py"))
        and os.path.isdir(os.path.join(repo_dir, "src", "assets", "icon_matcher"))
    )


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
        out: List[str] = []
        for line in res.stdout.decode("utf-8", errors="replace").splitlines():
            if line.startswith("worktree "):
                wt = line[len("worktree "):].strip()
                if wt:
                    out.append(wt)
        return out
    except Exception:
        return []


def discover_student_status_repo(repo_root: str = "") -> Optional[str]:
    candidates: List[str] = []
    env_repo = os.environ.get("BAAS_STUDENT_STATUS_REPO", "").strip()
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
    for cand in candidates:
        if not cand or cand in seen:
            continue
        seen.add(cand)
        if _has_student_status_module(cand):
            return cand
    return None


def ensure_vision_ocr_binary() -> str:
    if os.path.isfile(VISION_OCR_BIN) and os.access(VISION_OCR_BIN, os.X_OK):
        return VISION_OCR_BIN
    if sys.platform == "darwin" and os.path.isfile(VISION_OCR_SWIFT):
        subprocess.run(
            [
                "swiftc", "-O", VISION_OCR_SWIFT, "-o", VISION_OCR_BIN,
                "-framework", "Vision", "-framework", "ImageIO", "-framework", "Foundation",
            ],
            check=True,
            timeout=60.0,
        )
        return VISION_OCR_BIN
    raise RuntimeError(f"未找到 macOS Vision OCR 引擎: {VISION_OCR_BIN}")


def _prep_crop_for_vision(crop_bgr: np.ndarray) -> np.ndarray:
    """Upscale tiny single-line badges and add edge-matched quiet border for Apple Vision."""
    img = np.ascontiguousarray(crop_bgr, dtype=np.uint8)
    if img.ndim == 2:
        img = cv2.cvtColor(img, cv2.COLOR_GRAY2BGR)
    h, w = img.shape[:2]
    if h <= 0 or w <= 0:
        return img
    if h < 64:
        scale = min(4.0, max(2.0, 72.0 / float(h)))
        img = cv2.resize(img, (max(1, int(round(w * scale))), max(1, int(round(h * scale)))), interpolation=cv2.INTER_CUBIC)
    # Sample perimeter median color so dark-on-light and light-on-dark crops both get clean quiet padding
    border_px = np.concatenate([img[0, :, :], img[-1, :, :], img[:, 0, :], img[:, -1, :]], axis=0)
    pad_color = [int(np.median(border_px[:, c])) for c in range(3)]
    return cv2.copyMakeBorder(img, 10, 10, 14, 14, cv2.BORDER_CONSTANT, value=pad_color)


class _VisionWorkerProc:
    def __init__(self, bin_path: str):
        self.proc = subprocess.Popen(
            [bin_path],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )

    def recognize(self, png_bytes: bytes, language: str, candidates: str, filter_score: float) -> str:
        if self.proc.poll() is not None or self.proc.stdin is None or self.proc.stdout is None:
            raise RuntimeError("vision_ocr_helper exited unexpectedly")
        payload = {
            "png_b64": base64.b64encode(png_bytes).decode("ascii"),
            "lang": language,
            "candidates": candidates or "",
            "filter_score": float(filter_score),
        }
        self.proc.stdin.write(json.dumps(payload) + "\n")
        self.proc.stdin.flush()
        line = self.proc.stdout.readline()
        if not line:
            return ""
        try:
            resp = json.loads(line)
            return str(resp.get("text") or "")
        except Exception:
            return ""

    def close(self) -> None:
        try:
            if self.proc.stdin:
                self.proc.stdin.close()
        except Exception:
            pass
        try:
            self.proc.wait(timeout=1.5)
        except Exception:
            try:
                self.proc.kill()
            except Exception:
                pass


class VisionOcrAdapter:
    """Thread-safe persistent pool of native macOS Vision OCR workers compatible with Baas_thread.ocr."""

    def __init__(self, pool_size: int = 2):
        self.bin_path = ensure_vision_ocr_binary()
        self.pool_size = max(1, int(pool_size))
        self._pool: "queue.Queue[_VisionWorkerProc]" = queue.Queue()
        self._workers: List[_VisionWorkerProc] = []
        for _ in range(self.pool_size):
            w = _VisionWorkerProc(self.bin_path)
            self._workers.append(w)
            self._pool.put(w)

    def init_model(self, langs: List[str], _logger: Any = None) -> None:
        # Warm up Vision Neural Engine on the first worker with a tiny blank image
        dummy = np.full((64, 160, 3), 240, dtype=np.uint8)
        cv2.putText(dummy, "Lv.90", (18, 44), cv2.FONT_HERSHEY_SIMPLEX, 1.0, (30, 30, 30), 2)
        for lang in langs[:1]:
            self.ocr_for_single_line(language=lang, origin_image=dummy)

    def ocr_for_single_line(
        self,
        language: str = "en-us",
        log_info: str = "",
        origin_image: Optional[np.ndarray] = None,
        candidates: str = "",
        pass_method: int = 1,
        local_path: str = "",
        shared_memory_name: str = "",
        _logger: Any = None,
        filter_score: float = 0.0,
        **_kw: Any,
    ) -> str:
        if origin_image is None or not isinstance(origin_image, np.ndarray) or origin_image.size == 0:
            return ""
        prepped = _prep_crop_for_vision(origin_image)
        ok, enc = cv2.imencode(".png", prepped, [cv2.IMWRITE_PNG_COMPRESSION, 1])
        if not ok:
            return ""
        worker = self._pool.get()
        try:
            return worker.recognize(enc.tobytes(), language=language, candidates=candidates, filter_score=filter_score)
        finally:
            self._pool.put(worker)

    def close(self) -> None:
        for w in self._workers:
            w.close()
        self._workers.clear()


class HybridOcrAdapter:
    """Fast PP-OCRv4 (`rapidocr_onnxruntime`) primary single-line recognizer + native macOS Vision fallback.

    PP-OCRv4 matches BAAS's own `baas_ocr_server` single-line rec model (~120 ms/student,
    zero 180-degree flips on outlined `MAX` or `Lv.70` badges). If `detector.py` enters its
    `student_name_raw` fallback for a rare Traditional Chinese / Japanese / Korean character,
    a lazy macOS Apple Vision worker provides a native `zh-Hant`/`ja-JP`/`ko-KR` second pass.
    """

    def __init__(self, pool_size: int = 2):
        self.pool_size = max(1, int(pool_size))
        self._rapid_pool: Optional["queue.Queue[Any]"] = None
        self._vision: Optional[VisionOcrAdapter] = None
        self._vision_lock = threading.Lock()
        try:
            from rapidocr_onnxruntime import RapidOCR

            q: "queue.Queue[Any]" = queue.Queue()
            for _ in range(self.pool_size):
                q.put(RapidOCR())
            self._rapid_pool = q
        except Exception:
            self._vision = VisionOcrAdapter(pool_size=self.pool_size)

    def _get_vision(self) -> Optional[VisionOcrAdapter]:
        if self._vision is not None:
            return self._vision
        with self._vision_lock:
            if self._vision is None:
                try:
                    self._vision = VisionOcrAdapter(pool_size=1)
                except Exception:
                    return None
        return self._vision

    def init_model(self, langs: List[str], _logger: Any = None) -> None:
        if self._rapid_pool is not None:
            return
        if self._vision is not None:
            self._vision.init_model(langs, _logger=_logger)

    def ocr_for_single_line(
        self,
        language: str = "en-us",
        log_info: str = "",
        origin_image: Optional[np.ndarray] = None,
        candidates: str = "",
        pass_method: int = 1,
        local_path: str = "",
        shared_memory_name: str = "",
        _logger: Any = None,
        filter_score: float = 0.0,
        **_kw: Any,
    ) -> str:
        if origin_image is None or not isinstance(origin_image, np.ndarray) or origin_image.size == 0:
            return ""
        # On fallback name retries for zh-tw / ja-jp / ko-kr, prefer native Apple Vision for exact CJK glyphs
        if (
            log_info == "student_name_raw"
            and (language or "").lower() in ("zh-tw", "ja-jp", "ko-kr")
            and self._rapid_pool is not None
        ):
            vis = self._get_vision()
            if vis is not None:
                txt = vis.ocr_for_single_line(
                    language=language,
                    log_info=log_info,
                    origin_image=origin_image,
                    candidates=candidates,
                    filter_score=filter_score,
                )
                if txt:
                    return txt

        if self._rapid_pool is not None:
            eng = self._rapid_pool.get()
            try:
                res, _ = eng(origin_image, use_det=False, use_cls=False, use_rec=True)
            finally:
                self._rapid_pool.put(eng)
            if not res:
                return ""
            txt = str(res[0][0] or "")
            score = float(res[0][1] or 0.0)
            if score < float(filter_score or 0.0):
                return ""
            if candidates:
                allowed = set(candidates)
                txt = "".join(ch for ch in txt if ch in allowed)
            return txt

        if self._vision is not None:
            return self._vision.ocr_for_single_line(
                language=language,
                log_info=log_info,
                origin_image=origin_image,
                candidates=candidates,
                filter_score=filter_score,
            )
        return ""

    def close(self) -> None:
        if self._vision is not None:
            self._vision.close()
            self._vision = None


class _BridgeLogger:
    def __init__(self, on_stage: Optional[Callable[[str], None]] = None):
        self._on_stage = on_stage

    def section(self, msg: str) -> None:
        if self._on_stage:
            self._on_stage(str(msg))

    def kv(self, key: str, val: Any) -> None:
        if self._on_stage:
            self._on_stage(f"{key}: {val}")

    def info(self, msg: str) -> None:
        if self._on_stage:
            self._on_stage(str(msg))

    def warning(self, msg: str) -> None:
        if self._on_stage:
            self._on_stage(f"[WARN] {msg}")

    def error(self, msg: str) -> None:
        if self._on_stage:
            self._on_stage(f"[ERR] {msg}")


class _FastScreenshotSlot:
    def __init__(self, serial: str):
        self.method = "nemu"
        self.last_screenshot_time = 0.0
        self.screenshot_instance = self
        self._serial = serial

    def screenshot(self) -> np.ndarray:
        return adb_manager.capture_lossless_bgr(self._serial)


def _match_template_roi(frame: np.ndarray, tpl: np.ndarray, box: tuple[int, int, int, int]) -> float:
    x1, y1, x2, y2 = box
    if frame is None or tpl is None or frame.shape[:2] != (720, 1280):
        return 0.0
    roi = frame[y1:y2, x1:x2]
    if roi.shape != tpl.shape:
        return 0.0
    res = cv2.matchTemplate(roi, tpl, cv2.TM_CCOEFF_NORMED)
    return float(res[0, 0]) if res.size else 0.0


class _AdbStudentScanAdapter:
    """Minimal headless Baas_thread adapter driving `core.student_status.scan_all_students` via ADB."""

    def __init__(
        self,
        *,
        serial: str,
        adb_path: str,
        server: str,
        language: str,
        status_repo: str,
        ocr: Any,
        on_stage: Optional[Callable[[str], None]] = None,
    ):
        self.serial = serial
        self.adb = adb_path or adb_manager.find_adb_binary()
        self.server = server
        self.identifier = f"Global_{language}" if server.lower() == "global" else server
        self.ocr_language = language if language else ("zh-tw" if server.lower() == "global" else "zh-cn")
        self.status_repo = status_repo
        self.flag_run = True
        self.ratio = 1.0
        self.is_android_device = True
        self.ocr_img_pass_method = 1
        self.shared_memory_name = ""
        self.config_path = os.path.expanduser("~/Library/Application Support/BAASCapture")
        self.rgb_feature: Dict[str, Any] = {}
        self.package_name = ""
        self.connection = None
        self.screenshot_interval = 0.2
        self.last_click_time = 0.0
        self.last_click_position = (0, 0)
        self.last_click_name = ""
        self.latest_img_array: Optional[np.ndarray] = None
        self._canonical_720p_frame: Optional[np.ndarray] = None
        self._canonical_720p_source_id: int = -1
        self.screenshot = _FastScreenshotSlot(serial)
        self.ocr = ocr
        self.logger = _BridgeLogger(on_stage=on_stage)
        self._on_stage = on_stage
        self._load_baas_student_templates()
        self._lobby_student_tpl, self._lobby_student_box = self._load_main_page_student_tpl()

    def set_screenshot_interval(self, interval: float) -> float:
        old = self.screenshot_interval
        self.screenshot_interval = float(interval)
        return old

    def _load_baas_student_templates(self) -> None:
        """Populate core.position.image_dic/image_x_y_range for student/main_page/event_recap."""
        import importlib.util
        from core import position

        ident = self.identifier
        position.image_dic.setdefault(ident, {})
        position.image_x_y_range.setdefault(ident, {})
        for mod_name in ("student", "main_page", "event_recap"):
            xy_path = os.path.join(self.status_repo, "src", "images", ident, "x_y_range", f"{mod_name}.py")
            if not os.path.isfile(xy_path):
                continue
            try:
                spec = importlib.util.spec_from_file_location(f"_xy_{ident}_{mod_name}", xy_path)
                mod = importlib.util.module_from_spec(spec)
                assert spec and spec.loader
                spec.loader.exec_module(mod)
                x_y_range = getattr(mod, "x_y_range", {}) or {}
                rel_path = getattr(mod, "path", mod_name)
                prefix = getattr(mod, "prefix", mod_name)
                position.image_x_y_range[ident].setdefault(prefix, {}).update(x_y_range)
                for key in x_y_range:
                    img_path = os.path.join(self.status_repo, "src", "images", ident, rel_path, f"{key}.png")
                    if os.path.isfile(img_path):
                        img = cv2.imread(img_path, cv2.IMREAD_COLOR)
                        if img is not None:
                            position.image_dic[ident][f"{prefix}_{key}"] = img
            except Exception:
                continue

    def _load_main_page_student_tpl(self):
        try:
            import importlib.util
            xy_path = os.path.join(self.status_repo, "src", "images", self.identifier, "x_y_range", "main_page.py")
            tpl_path = os.path.join(self.status_repo, "src", "images", self.identifier, "main_page", "student.png")
            if not (os.path.isfile(xy_path) and os.path.isfile(tpl_path)):
                return None, None
            spec = importlib.util.spec_from_file_location("_mp_xy", xy_path)
            mod = importlib.util.module_from_spec(spec)
            assert spec and spec.loader
            spec.loader.exec_module(mod)
            box = mod.x_y_range.get("student")
            tpl = cv2.imread(tpl_path, cv2.IMREAD_COLOR)
            if box and tpl is not None:
                return tpl, tuple(box)
        except Exception:
            pass
        return None, None

    def is_on_main_page(self, frame: Optional[np.ndarray] = None) -> bool:
        img = frame if frame is not None else self.get_canonical_frame()
        if self._lobby_student_tpl is not None and self._lobby_student_box is not None:
            return _match_template_roi(img, self._lobby_student_tpl, self._lobby_student_box) >= 0.80
        # Fallback: bottom-bar white nav strip [620:700, 120:1150]
        if img is None or img.shape[:2] != (720, 1280):
            return False
        bar = img[635:705, 160:1120]
        w_ratio = float(((bar[:, :, 0] > 215) & (bar[:, :, 1] > 215) & (bar[:, :, 2] > 215)).mean())
        return w_ratio >= 0.45

    def normalize_screenshot(self, raw: np.ndarray) -> np.ndarray:
        return raw

    def update_screenshot_array(self) -> np.ndarray:
        img = adb_manager.capture_lossless_bgr(self.serial)
        self.latest_img_array = img
        self._canonical_720p_frame = img
        self._canonical_720p_source_id = id(img)
        return img

    def get_canonical_frame(self) -> np.ndarray:
        if self.latest_img_array is None:
            return self.update_screenshot_array()
        return self.latest_img_array

    def click(self, x: int, y: int, wait_over: bool = True, duration: float = 0.08, **_kw: Any) -> None:
        subprocess.run(
            [self.adb, "-s", self.serial, "shell", "input", "tap", str(int(x)), str(int(y))],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
            timeout=5.0,
            **_SUBPROCESS_KWARGS,
        )
        # Keep next-arrow '>' stepping fast (0.10s), while Lobby/Roster/Filter navigation waits 0.45s for fade
        is_next_arrow = (abs(int(x) - 1245) <= 20 and abs(int(y) - 360) <= 30)
        min_wait = 0.10 if is_next_arrow else 0.45
        time.sleep(max(min_wait, float(duration or min_wait)))

    def to_main_page(self) -> None:
        if self._on_stage:
            self._on_stage("正在返回游戏主大厅…")
        for attempt in range(12):
            frame = self.update_screenshot_array()
            if self.is_on_main_page(frame):
                return
            # Tap top-right Home icon (1235, 25) to jump straight back to lobby from sub-pages
            if attempt in (0, 2, 4, 6, 8, 10):
                self.click(*TOP_RIGHT_HOME_XY, duration=0.85)
            else:
                # Dismiss any transient notice/banner at neutral top-left blank area
                self.click(640, 100, duration=0.55)
        frame = self.update_screenshot_array()
        if not self.is_on_main_page(frame):
            raise RuntimeError("未能自动返回游戏主大厅，请手动切回大厅或学生界面后重试")


def run_student_roster_scan(
    *,
    serial: str,
    adb_path: str = "",
    server: str = "Global",
    language: str = "zh-tw",
    repo_root: str = "",
    output_path: str = "",
    max_students: int = 400,
    ocr_workers: int = 2,
    return_to_main_page: bool = False,
    on_stage: Optional[Callable[[str], None]] = None,
    on_student: Optional[Callable[[Dict[str, Any]], None]] = None,
) -> Dict[str, Any]:
    status_repo = discover_student_status_repo(repo_root)
    if not status_repo:
        raise RuntimeError("未找到包含 core/student_status/scanner.py 的 BAAS 仓库或 worktree")

    norm = os.path.abspath(status_repo)
    if norm not in sys.path:
        sys.path.insert(0, norm)

    import module  # noqa: F401  # breaks core.picture <-> module.main_story import cycle
    from core.student_status import ScanOptions, scan_all_students

    if on_stage:
        on_stage("启动 PP-OCRv4 + macOS Vision 混合 OCR 引擎…")
    ocr = HybridOcrAdapter(pool_size=ocr_workers)
    try:
        baas = _AdbStudentScanAdapter(
            serial=serial,
            adb_path=adb_path,
            server=server,
            language=language,
            status_repo=norm,
            ocr=ocr,
            on_stage=on_stage,
        )
        out_dir = str(Path(output_path).parent) if output_path else os.path.expanduser("~/Library/Application Support/BAASCapture/roster_reports")
        opts = ScanOptions(
            include_talent=True,
            reset_dirty_filter=True,
            return_to_main_page=return_to_main_page,
            max_students=max_students,
            retry_on_warning=True,
            save_report=True,
            output_dir=out_dir,
            ocr_workers=ocr_workers,
            fast_capture=True,
        )

        def _on_rec(rec: Any) -> None:
            if on_student:
                on_student(rec.to_dict())

        report = scan_all_students(baas, opts, progress_callback=_on_rec)
        payload = report.to_dict()
        if output_path:
            out_p = Path(output_path).expanduser().resolve()
            out_p.parent.mkdir(parents=True, exist_ok=True)
            tmp = out_p.with_suffix(out_p.suffix + ".tmp")
            tmp.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
            os.replace(tmp, out_p)
            payload["savedPath"] = str(out_p)
        return payload
    finally:
        ocr.close()


def _emit(payload: Dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main() -> int:
    p = argparse.ArgumentParser(description="Headless BAAS student Box & progression scanner")
    p.add_argument("--serial", required=True)
    p.add_argument("--adb-path", default="")
    p.add_argument("--server", default="Global")
    p.add_argument("--language", default="zh-tw")
    p.add_argument("--repo-root", default="")
    p.add_argument("--output", default=os.path.expanduser("~/Library/Application Support/BAASCapture/student_roster.json"))
    p.add_argument("--max-students", type=int, default=400)
    p.add_argument("--ocr-workers", type=int, default=2)
    p.add_argument("--return-to-main-page", action="store_true")
    args = p.parse_args()
    try:
        res = run_student_roster_scan(
            serial=args.serial,
            adb_path=args.adb_path,
            server=args.server,
            language=args.language,
            repo_root=args.repo_root,
            output_path=args.output,
            max_students=args.max_students,
            ocr_workers=args.ocr_workers,
            return_to_main_page=args.return_to_main_page,
            on_stage=lambda s: _emit({"event": "stage", "stage": s}),
            on_student=lambda d: _emit({
                "event": "student",
                "index": d.get("scan_index", 0) + 1,
                "name": d.get("display_name") or d.get("raw_name"),
                "uid": d.get("student_uid"),
                "level": d.get("level"),
                "stars": d.get("star_grade"),
                "skills": (d.get("skills") or {}).get("compact"),
                "uw": (d.get("unique_weapon") or {}).get("stars"),
                "warnings": d.get("warnings") or [],
            }),
        )
        summary = res.get("summary") or {}
        _emit({
            "event": "done",
            "savedPath": res.get("savedPath") or args.output,
            "complete": res.get("complete"),
            "stopReason": res.get("stop_reason"),
            "durationSec": round(float(res.get("duration_seconds") or 0.0), 1),
            "summary": summary,
        })
        return 0
    except Exception as exc:
        _emit({"event": "error", "message": str(exc)})
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
