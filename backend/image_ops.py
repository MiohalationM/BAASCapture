"""Lossless preview rendering, capture quality inspection, and real BAAS compare_image verification."""

import os
import sys
import tempfile
from typing import Dict, List, Optional, Tuple

import cv2
import numpy as np


def imread_unicode(path: str, flags: int = cv2.IMREAD_COLOR) -> Optional[np.ndarray]:
    """Read an image safely even when Windows paths contain non-ASCII characters."""
    if not path or not os.path.isfile(path):
        return None
    try:
        buf = np.fromfile(path, dtype=np.uint8)
        if buf.size == 0:
            return None
        return cv2.imdecode(buf, flags)
    except Exception:
        return None


def imwrite_unicode(path: str, img: np.ndarray, params: Optional[List[int]] = None) -> bool:
    """Write a PNG image safely even when Windows paths contain non-ASCII characters."""
    ext = os.path.splitext(path)[1] or ".png"
    ok, encoded = cv2.imencode(ext, img, params or [])
    if not ok:
        raise OSError("Failed to encode image: %s" % path)
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    # Readers should see either the previous frame or the complete new one on retake.
    tmp = tempfile.NamedTemporaryFile(dir=parent, delete=False)
    try:
        with tmp as f:
            f.write(encoded)
        os.replace(tmp.name, path)
    except BaseException:
        os.unlink(tmp.name)
        raise
    return True


def evaluate_capture_quality(
    img: np.ndarray,
    box: Tuple[int, int, int, int],
    ref_luma: Optional[float] = None,
    prev_small: Optional[np.ndarray] = None,
    ref_path: Optional[str] = None,
    prev_img: Optional[np.ndarray] = None,
    small_cur: Optional[np.ndarray] = None,
) -> Dict[str, object]:
    """Run fast deterministic quality checks on a freshly captured 1280x720 BGR frame."""
    warnings: List[Dict[str, str]] = []
    h, w = img.shape[:2]

    if (h, w) != (720, 1280):
        warnings.append(
            {
                "code": "wrong_resolution",
                "severity": "error",
                "message": "分辨率 %dx%d，需横屏 1280×720" % (w, h),
            }
        )
        return {
            "status": "error",
            "roiMeanLuma": 0.0,
            "duplicateScore": 0.0,
            "warnings": warnings,
        }

    x1, y1, x2, y2 = box
    x1 = max(0, min(w - 1, x1))
    y1 = max(0, min(h - 1, y1))
    x2 = max(x1 + 1, min(w, x2))
    y2 = max(y1 + 1, min(h, y2))
    roi = img[y1:y2, x1:x2]
    roi_gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY)
    roi_luma = float(np.mean(roi_gray))
    roi_std = float(np.std(roi_gray))

    if roi_luma < 38.0:
        warnings.append(
            {
                "code": "too_dark",
                "severity": "warning",
                "message": "目标区偏暗 (Y=%.0f)，疑似过渡暗幕" % roi_luma,
            }
        )
    elif roi_std < 6.0:
        warnings.append(
            {
                "code": "low_contrast",
                "severity": "warning",
                "message": "目标区方差过低 (%.1f)，可能拍错页面" % roi_std,
            }
        )

    if ref_luma is None and ref_path and os.path.isfile(ref_path):
        ref_im = imread_unicode(ref_path, cv2.IMREAD_COLOR)
        if ref_im is not None and ref_im.size > 0:
            ref_luma = float(np.mean(cv2.cvtColor(ref_im, cv2.COLOR_BGR2GRAY)))
    if ref_luma is not None and ref_luma > 90.0 and roi_luma < ref_luma * 0.62:
        warnings.append(
            {
                "code": "dim_overlay",
                "severity": "warning",
                "message": "亮度低于参考 (%.0f vs %.0f)，疑似弹窗遮罩" % (roi_luma, ref_luma),
            }
        )

    dup_score = 0.0
    if small_cur is None:
        small_cur = cv2.resize(img, (160, 90), interpolation=cv2.INTER_AREA)
    if prev_small is None and prev_img is not None and prev_img.shape == img.shape:
        prev_small = cv2.resize(prev_img, (160, 90), interpolation=cv2.INTER_AREA)
    if prev_small is not None and prev_small.shape == small_cur.shape:
        mad = float(np.mean(cv2.absdiff(small_cur, prev_small)))
        dup_score = max(0.0, 1.0 - mad / 255.0)
        if mad < 1.2:
            warnings.append(
                {
                    "code": "duplicate_frame",
                    "severity": "warning",
                    "message": "与上一帧几乎相同",
                }
            )

    status = "ok"
    if any(w_item["severity"] == "error" for w_item in warnings):
        status = "error"
    elif warnings:
        status = "warning"

    return {
        "status": status,
        "roiMeanLuma": round(roi_luma, 1),
        "roiContrast": round(roi_std, 1),
        "duplicateScore": round(dup_score, 4),
        "warnings": warnings,
    }


def preview_paths(preview_dir: str, key: str) -> Dict[str, str]:
    return {
        "focusPath": os.path.join(preview_dir, key + "_focus.png"),
        "thumbPath": os.path.join(preview_dir, key + "_thumb.png"),
        "loupePath": os.path.join(preview_dir, key + "_loupe.png"),
    }


def render_preview_artifacts(
    img: np.ndarray,
    box: Tuple[int, int, int, int],
    preview_dir: str,
    key: str,
    render_loupe: bool = False,
) -> Dict[str, str]:
    """Generate lossless thumbnails synchronously. Use the PNG encoder's fast defaults."""
    os.makedirs(preview_dir, exist_ok=True)
    h, w = img.shape[:2]
    x1, y1, x2, y2 = box
    x1 = max(0, min(w - 1, x1))
    y1 = max(0, min(h - 1, y1))
    x2 = max(x1 + 1, min(w, x2))
    y2 = max(y1 + 1, min(h, y2))

    # 1. Focus crop: 1:1 original pixels around target box (+28/+18px context)
    pad_x, pad_y = 28, 18
    fx1 = max(0, x1 - pad_x)
    fy1 = max(0, y1 - pad_y)
    fx2 = min(w, x2 + pad_x)
    fy2 = min(h, y2 + pad_y)
    focus = img[fy1:fy2, fx1:fx2].copy()
    cv2.rectangle(focus, (x1 - fx1, y1 - fy1), (x2 - fx1 - 1, y2 - fy1 - 1), (250, 185, 18), 1)
    paths = preview_paths(preview_dir, key)
    imwrite_unicode(paths["focusPath"], focus)

    # 2. Full thumbnail (320x180 for Retina display) — draw rectangle AFTER downscale to avoid copying full 1280x720!
    thumb = cv2.resize(img, (320, 180), interpolation=cv2.INTER_AREA)
    cv2.rectangle(thumb, (x1 // 4, y1 // 4), (x2 // 4, y2 // 4), (94, 214, 52), 2)
    imwrite_unicode(paths["thumbPath"], thumb)
    if render_loupe:
        render_loupe_from_array(img, box, paths["loupePath"], key)
    return paths


def render_loupe_from_array(
    img: np.ndarray,
    box: Tuple[int, int, int, int],
    loupe_path: str,
    key: str,
) -> str:
    h, w = img.shape[:2]
    x1, y1, x2, y2 = box
    loupe = img.copy()
    cv2.rectangle(loupe, (x1, y1), (x2, y2), (94, 214, 52), 2)
    label = "%s (%d, %d, %d, %d)" % (key, x1, y1, x2, y2)
    label_y = y1 - 8 if y1 > 28 else min(h - 10, y2 + 22)
    cv2.putText(loupe, label, (max(8, x1), label_y), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (0, 0, 0), 3, cv2.LINE_AA)
    cv2.putText(loupe, label, (max(8, x1), label_y), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (94, 214, 52), 1, cv2.LINE_AA)
    imwrite_unicode(loupe_path, loupe, [cv2.IMWRITE_PNG_COMPRESSION, 1])
    return loupe_path


def ensure_loupe_artifact(raw_path: str, loupe_path: str, box: Tuple[int, int, int, int], key: str) -> str:
    """Lazily build the annotated loupe PNG only when the user actually opens Loupe."""
    if os.path.isfile(loupe_path) and os.path.isfile(raw_path):
        if os.path.getmtime(loupe_path) >= os.path.getmtime(raw_path):
            return loupe_path
    img = imread_unicode(raw_path, cv2.IMREAD_COLOR)
    if img is None:
        raise FileNotFoundError("Raw capture missing: %s" % raw_path)
    return render_loupe_from_array(img, box, loupe_path, key)


def render_session_contact_sheet(
    captures: Dict[str, dict],
    out_path: str,
) -> Dict[str, object]:
    """Render a compact visual audit sheet of all captured frames in a session."""
    keys = sorted(k for k, v in captures.items() if v and os.path.isfile(v.get("rawPath", "")))
    if not keys:
        raise ValueError("No captured frames available in this session.")

    row_h = 112
    canvas_w = 1180
    canvas = np.full((len(keys) * row_h + 24, canvas_w, 3), 24, dtype=np.uint8)
    for i, k in enumerate(keys):
        cap = captures[k]
        y = 12 + i * row_h
        cv2.line(canvas, (0, y), (canvas_w, y), (58, 58, 58), 1)
        cv2.putText(canvas, k[:32], (10, y + 28), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (235, 235, 235), 1, cv2.LINE_AA)
        if len(k) > 32:
            cv2.putText(canvas, k[32:], (10, y + 48), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (180, 180, 180), 1, cv2.LINE_AA)
        q = cap.get("quality", {})
        status = q.get("status", "ok")
        luma = q.get("roiMeanLuma", 0)
        color = (90, 225, 130) if status == "ok" else (70, 185, 250)
        cv2.putText(
            canvas,
            "%s  Y=%d  %dx%d" % (status, int(luma), cap.get("width", 0), cap.get("height", 0)),
            (10, y + 76),
            cv2.FONT_HERSHEY_SIMPLEX,
            0.44,
            color,
            1,
            cv2.LINE_AA,
        )

        fp = cap.get("focusPath", "")
        if fp and os.path.isfile(fp):
            fim = imread_unicode(fp, cv2.IMREAD_COLOR)
            if fim is not None:
                fh, fw = fim.shape[:2]
                sc = min(1.0, 620.0 / fw, (row_h - 16.0) / fh)
                nw, nh = max(1, int(fw * sc)), max(1, int(fh * sc))
                fr = cv2.resize(fim, (nw, nh), interpolation=cv2.INTER_AREA if sc < 1 else cv2.INTER_NEAREST)
                canvas[y + 8 : y + 8 + nh, 330 : 330 + nw] = fr

        tp = cap.get("thumbPath", "")
        if tp and os.path.isfile(tp):
            tim = imread_unicode(tp, cv2.IMREAD_COLOR)
            if tim is not None:
                tr = cv2.resize(tim, (168, 94), interpolation=cv2.INTER_AREA)
                canvas[y + 9 : y + 9 + 94, 996 : 996 + 168] = tr

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    imwrite_unicode(out_path, canvas, [cv2.IMWRITE_PNG_COMPRESSION, 3])
    return {"path": out_path, "count": len(keys), "keys": keys}


def suggest_tight_box(
    raw_path: str,
    seed_box: Tuple[int, int, int, int],
    margin: int = 2,
    search_pad_x: int = 24,
    search_pad_y: int = 28,
) -> Dict[str, object]:
    """Compute a pixel-tight (x1, y1, x2, y2) crop box around text/icon foreground near seed_box."""
    img = imread_unicode(raw_path, cv2.IMREAD_COLOR)
    if img is None or img.shape != (720, 1280, 3):
        raise ValueError("Raw image must be (720, 1280, 3)")

    h, w = img.shape[:2]
    sx1, sy1, sx2, sy2 = seed_box
    rx1 = max(0, sx1 - search_pad_x)
    ry1 = max(0, sy1 - search_pad_y)
    rx2 = min(w, sx2 + search_pad_x)
    ry2 = min(h, sy2 + search_pad_y)

    # Estimate uniform background color from the border pixels of the seed box
    seed_roi = img[max(0, sy1):min(h, sy2), max(0, sx1):min(w, sx2)]
    if seed_roi.size == 0:
        return {"box": list(seed_box), "changed": False, "confidence": 0.0}

    border_pixels = np.concatenate(
        [seed_roi[0, :], seed_roi[-1, :], seed_roi[:, 0], seed_roi[:, -1]], axis=0
    )
    bg_bgr = np.median(border_pixels, axis=0).astype(np.float32)

    region = img[ry1:ry2, rx1:rx2].astype(np.float32)
    diff = np.max(np.abs(region - bg_bgr[None, None, :]), axis=2)

    # Foreground mask: pixels distinct from uniform panel/button background
    fg = (diff > 32.0).astype(np.uint8)
    # Remove single-pixel speckles
    fg = cv2.morphologyEx(fg, cv2.MORPH_OPEN, np.ones((2, 2), np.uint8))

    # Keep only connected components that intersect or sit close to the seed box
    num_labels, labels, stats, _ = cv2.connectedComponentsWithStats(fg, connectivity=8)
    seed_rel_x1 = sx1 - rx1
    seed_rel_y1 = sy1 - ry1
    seed_rel_x2 = sx2 - rx1
    seed_rel_y2 = sy2 - ry1

    kept_boxes = []
    rh, rw = fg.shape
    for lbl in range(1, num_labels):
        cx, cy, cw, ch, area = stats[lbl]
        if area < 6:
            continue
        # Skip full-width structural frame lines that span the entire search window
        if cw >= rw - 4 or ch >= rh - 4:
            continue
        # Must sit near the seed box (allowing vertical shift up to search_pad_y)
        cx2 = cx + cw
        cy2 = cy + ch
        if cx2 < seed_rel_x1 - 12 or cx > seed_rel_x2 + 12:
            continue
        if cy2 < 2 or cy > rh - 2:
            continue
        kept_boxes.append((cx, cy, cx2, cy2))

    if not kept_boxes:
        return {"box": list(seed_box), "changed": False, "confidence": 0.0}

    min_x = min(b[0] for b in kept_boxes)
    min_y = min(b[1] for b in kept_boxes)
    max_x = max(b[2] for b in kept_boxes)
    max_y = max(b[3] for b in kept_boxes)

    nx1 = max(0, rx1 + min_x - margin)
    ny1 = max(0, ry1 + min_y - margin)
    nx2 = min(w, rx1 + max_x + margin)
    ny2 = min(h, ry1 + max_y + margin)

    if nx2 <= nx1 + 4 or ny2 <= ny1 + 4:
        return {"box": list(seed_box), "changed": False, "confidence": 0.0}

    return {
        "box": [int(nx1), int(ny1), int(nx2), int(ny2)],
        "size": [int(nx2 - nx1), int(ny2 - ny1)],
        "seedBox": list(seed_box),
        "changed": [int(nx1), int(ny1), int(nx2), int(ny2)] != list(seed_box),
        "componentCount": len(kept_boxes),
    }


def apply_crop_to_repo(
    raw_path: str,
    tpl_dir: str,
    xy_range_file: str,
    key: str,
    box: Tuple[int, int, int, int],
) -> Dict[str, object]:
    """Crop lossless 3-channel BGR PNG from raw frame into BAAS repo and sync x_y_range."""
    from baas_scanner import update_xy_range_box

    if "_" in key:
        raise ValueError("Template key must not contain underscores (AGENTS.md 5.4): %s" % key)
    img = imread_unicode(raw_path, cv2.IMREAD_UNCHANGED)
    if img is None or img.shape != (720, 1280, 3):
        raise ValueError("Raw capture must be (720, 1280, 3), got %s" % (None if img is None else img.shape))

    x1, y1, x2, y2 = box
    if not (0 <= x1 < x2 <= 1280 and 0 <= y1 < y2 <= 720):
        raise ValueError("Invalid crop box: %s" % (box,))

    crop = img[y1:y2, x1:x2]
    os.makedirs(tpl_dir, exist_ok=True)
    out_path = os.path.join(tpl_dir, key + ".png")
    imwrite_unicode(out_path, crop, [cv2.IMWRITE_PNG_COMPRESSION, 6])
    update_xy_range_box(xy_range_file, key, (x1, y1, x2, y2))

    return {
        "key": key,
        "templatePath": out_path,
        "box": [x1, y1, x2, y2],
        "size": [int(crop.shape[1]), int(crop.shape[0])],
    }


def verify_module_with_baas(
    repo_root: str,
    locale: str,
    module_id: str,
    raw_dir: Optional[str] = None,
) -> Dict[str, object]:
    """Run real BAAS core.position + core.image.compare_image positive/negative checks."""
    import importlib
    from baas_scanner import get_module_tasks

    meta = get_module_tasks(repo_root, locale, module_id)
    tpl_dir = meta["templateDir"]
    prefix = meta["prefix"]

    if repo_root not in sys.path:
        sys.path.insert(0, repo_root)

    from core import image as baas_image
    from core import position as baas_position

    class _SilentLogger:
        def __init__(self):
            self.last_error = ""

        def info(self, *_a, **_kw):
            pass

        def warning(self, *_a, **_kw):
            pass

        def error(self, msg="", *_a, **_kw):
            self.last_error = str(msg)

        def debug(self, *_a, **_kw):
            pass

        def kv(self, *_a, **_kw):
            pass

    class _DummyThread:
        def __init__(self, ident: str):
            self.identifier = ident
            self.ratio = 1.0
            self.latest_img_array = None
            self.current_game_activity = None
            self.dailyGameActivity = None
            self.logger = _SilentLogger()

    dummy = _DummyThread(locale)

    # Clear cached x_y_range modules and BAAS image tables so edits are loaded fresh
    mod_prefix = "src.images.%s.x_y_range" % locale
    for mod_name in list(sys.modules.keys()):
        if mod_name == mod_prefix or mod_name.startswith(mod_prefix + "."):
            sys.modules.pop(mod_name, None)
    importlib.invalidate_caches()
    baas_position.initialized_image[locale] = False
    baas_position.image_dic.pop(locale, None)
    baas_position.image_x_y_range.pop(locale, None)

    prev_cwd = os.getcwd()
    try:
        os.chdir(repo_root)
        ok_init = baas_position.init_image_data(dummy)
        if not ok_init:
            raise RuntimeError(
                "BAAS init_image_data failed for %s: %s" % (locale, dummy.logger.last_error or "unknown")
            )
    finally:
        os.chdir(prev_cwd)

    raw_frames: Dict[str, np.ndarray] = {}
    if raw_dir and os.path.isdir(raw_dir):
        for fname in sorted(os.listdir(raw_dir)):
            if fname.endswith(".png"):
                im = imread_unicode(os.path.join(raw_dir, fname), cv2.IMREAD_COLOR)
                if im is not None and im.shape == (720, 1280, 3):
                    raw_frames[fname[:-4]] = im

    rows: List[Dict[str, object]] = []
    errors: List[str] = []

    for t in meta["tasks"]:
        key = t["key"]
        box = tuple(t["box"])
        full_name = prefix + "_" + key
        tpl_path = os.path.join(tpl_dir, key + ".png")

        row: Dict[str, object] = {
            "key": key,
            "box": list(box),
            "exists": os.path.isfile(tpl_path),
            "dimOk": False,
            "loaded": full_name in baas_position.image_dic.get(locale, {}),
            "posScore": None,
            "posMatch": None,
            "maxNegKey": None,
            "maxNegScore": None,
            "negFalsePositives": [],
            "ok": False,
        }

        if not row["exists"]:
            errors.append("Missing PNG: %s" % key)
            rows.append(row)
            continue

        im = imread_unicode(tpl_path, cv2.IMREAD_UNCHANGED)
        exp_w, exp_h = box[2] - box[0], box[3] - box[1]
        if im is not None and im.ndim == 3 and im.shape[2] == 3 and (im.shape[1], im.shape[0]) == (exp_w, exp_h):
            row["dimOk"] = True
        else:
            errors.append("Dimension/channel mismatch for %s" % key)

        if not row["loaded"]:
            errors.append("init_image_data did not load %s" % full_name)
            rows.append(row)
            continue

        tpl = baas_position.image_dic[locale][full_name]
        area = baas_position.get_area(locale, full_name)

        if key in raw_frames:
            dummy.latest_img_array = raw_frames[key]
            ss_img = baas_image.screenshot_cut(dummy, area)
            sim = float(cv2.matchTemplate(ss_img, tpl, cv2.TM_CCOEFF_NORMED)[0][0])
            matched = bool(baas_image.compare_image(dummy, full_name, threshold=0.8, rgb_diff=20))
            row["posScore"] = round(sim, 4)
            row["posMatch"] = matched
            if not matched or sim < 0.99:
                errors.append("Positive compare_image failed for %s (%.4f)" % (key, sim))

        max_neg_sim = -1.0
        max_neg_key = None
        neg_fps: List[str] = []
        for rk, rimg in raw_frames.items():
            if rk == key:
                continue
            dummy.latest_img_array = rimg
            ss_img = baas_image.screenshot_cut(dummy, area)
            if ss_img.shape[:2] != tpl.shape[:2]:
                ss_r = cv2.resize(ss_img, (tpl.shape[1], tpl.shape[0]), interpolation=cv2.INTER_AREA)
            else:
                ss_r = ss_img
            sim = float(cv2.matchTemplate(ss_r, tpl, cv2.TM_CCOEFF_NORMED)[0][0])
            if sim > max_neg_sim:
                max_neg_sim = sim
                max_neg_key = rk
            if baas_image.compare_image(dummy, full_name, threshold=0.8, rgb_diff=20):
                neg_fps.append("%s(%.3f)" % (rk, sim))

        if max_neg_key is not None:
            row["maxNegKey"] = max_neg_key
            row["maxNegScore"] = round(max_neg_sim, 4)
        row["negFalsePositives"] = neg_fps
        if neg_fps:
            errors.append("False positive for %s on %s" % (key, ", ".join(neg_fps)))

        row["ok"] = (
            row["exists"]
            and row["dimOk"]
            and row["loaded"]
            and (row["posMatch"] in (None, True))
            and len(neg_fps) == 0
        )
        rows.append(row)

    # Build PR-ready Markdown table (per AGENTS.md section 7)
    md_lines = [
        "### `%s/%s` Template Verification (`compare_image`, threshold=0.8, rgb_diff=20)" % (locale, module_id),
        "",
        "| Key | Box `(x1, y1, x2, y2)` | Size | Pos Score | Max Neg | Status |",
        "| --- | --- | --- | ---: | --- | --- |",
    ]
    for r in rows:
        b = r["box"]
        size_s = "%dx%d" % (b[2] - b[0], b[3] - b[1])
        pos_s = ("%.4f" % r["posScore"]) if r["posScore"] is not None else "—"
        neg_s = (
            "`%s`: %.3f" % (r["maxNegKey"], r["maxNegScore"])
            if r["maxNegKey"] is not None
            else "—"
        )
        st = "PASS" if r["ok"] else "FAIL"
        md_lines.append("| `%s` | `%s` | %s | %s | %s | %s |" % (r["key"], tuple(b), size_s, pos_s, neg_s, st))

    return {
        "passed": len(errors) == 0,
        "errorCount": len(errors),
        "errors": errors,
        "rows": rows,
        "markdownReport": "\n".join(md_lines),
    }
