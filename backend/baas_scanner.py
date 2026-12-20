"""AST-safe BAAS repository scanner, live 5-server audit, and x_y_range updater."""

import ast
import json
import os
import re
import struct
from typing import Dict, List, Optional, Tuple

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
# PNG IHDR color_type -> channel count (2=RGB, 6=RGBA, 0=Gray, 4=Gray+Alpha, 3=Palette)
PNG_COLOR_CHANNELS = {2: 3, 6: 4, 0: 1, 4: 2, 3: 1}

LOCALES_ORDER = [
    "Global_zh-tw",
    "Global_ko-kr",
    "Global_en-us",
    "CN",
    "JP",
]

REFERENCE_PRIORITY = {
    "Global_zh-tw": ["CN", "Global_en-us", "JP"],
    "Global_ko-kr": ["Global_en-us", "CN", "JP"],
    "Global_en-us": ["CN", "JP", "Global_zh-tw"],
    "CN": ["Global_zh-tw", "Global_en-us", "JP"],
    "JP": ["CN", "Global_en-us", "Global_zh-tw"],
}


def _merge_guide_dicts(base: Dict[str, dict], overlay: Dict[str, dict]) -> Dict[str, dict]:
    merged: Dict[str, dict] = {}
    for mod_id, mod_val in base.items():
        if isinstance(mod_val, dict):
            entry = dict(mod_val)
            if isinstance(mod_val.get("items"), dict):
                entry["items"] = {
                    k: dict(v) if isinstance(v, dict) else v for k, v in mod_val["items"].items()
                }
            merged[mod_id] = entry
    for mod_id, mod_val in overlay.items():
        if not isinstance(mod_val, dict):
            continue
        existing = merged.get(mod_id, {})
        combined = dict(existing)
        for field in ("displayName", "priority"):
            if field in mod_val and mod_val[field]:
                combined[field] = mod_val[field]
        items = dict(existing.get("items", {})) if isinstance(existing.get("items"), dict) else {}
        if isinstance(mod_val.get("items"), dict):
            for k, item_val in mod_val["items"].items():
                if isinstance(item_val, dict):
                    prev_item = dict(items.get(k, {})) if isinstance(items.get(k), dict) else {}
                    prev_item.update(item_val)
                    items[k] = prev_item
        combined["items"] = items
        merged[mod_id] = combined
    return merged


def load_guides(repo_root: Optional[str] = None) -> Dict[str, dict]:
    """Load bundled guides.json and optionally merge repo-local .baas-capture-guides.json."""
    guides: Dict[str, dict] = {}
    guides_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "guides.json")
    if os.path.isfile(guides_path):
        try:
            with open(guides_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                guides = data
        except Exception:
            guides = {}

    if repo_root:
        repo_guides = os.path.join(repo_root, ".baas-capture-guides.json")
        if os.path.isfile(repo_guides):
            try:
                with open(repo_guides, "r", encoding="utf-8") as f:
                    overlay = json.load(f)
                if isinstance(overlay, dict):
                    guides = _merge_guide_dicts(guides, overlay)
            except Exception:
                pass
    return guides


def validate_baas_repo(repo_root: str) -> Dict[str, object]:
    """Verify whether a directory is a valid blue_archive_auto_script checkout."""
    cleaned = (repo_root or "").strip()
    if not cleaned:
        return {"valid": False, "repoRoot": "", "locales": [], "error": "仓库路径为空"}
    abs_root = os.path.abspath(os.path.expanduser(cleaned))
    if not os.path.isdir(abs_root):
        return {"valid": False, "repoRoot": abs_root, "locales": [], "error": "目录不存在"}
    locales = list_locales(abs_root)
    if not locales:
        return {
            "valid": False,
            "repoRoot": abs_root,
            "locales": [],
            "error": "未找到 src/images/<locale>/x_y_range/ 目录",
        }
    return {"valid": True, "repoRoot": abs_root, "locales": locales, "error": None}


def parse_xy_range_file(py_path: str) -> Optional[Dict[str, object]]:
    """Safely parse prefix, path, and x_y_range dict via AST (no code execution)."""
    try:
        with open(py_path, "r", encoding="utf-8") as f:
            source = f.read()
        tree = ast.parse(source, filename=py_path)
    except Exception:
        return None

    prefix = None
    rel_path = None
    xy_range = None

    for node in tree.body:
        if not isinstance(node, ast.Assign) or len(node.targets) != 1:
            continue
        target = node.targets[0]
        if not isinstance(target, ast.Name):
            continue
        try:
            value = ast.literal_eval(node.value)
        except Exception:
            continue
        if target.id == "prefix" and isinstance(value, str):
            prefix = value
        elif target.id == "path" and isinstance(value, str):
            rel_path = value
        elif target.id == "x_y_range" and isinstance(value, dict):
            parsed: Dict[str, Tuple[int, int, int, int]] = {}
            for k, v in value.items():
                if (
                    isinstance(k, str)
                    and isinstance(v, (tuple, list))
                    and len(v) == 4
                    and all(isinstance(n, int) for n in v)
                ):
                    parsed[k] = (int(v[0]), int(v[1]), int(v[2]), int(v[3]))
            xy_range = parsed

    if prefix is None or rel_path is None or xy_range is None:
        return None
    return {
        "prefix": prefix,
        "path": rel_path,
        "x_y_range": xy_range,
        "file": py_path,
    }


def list_locales(repo_root: str) -> List[str]:
    images_root = os.path.join(repo_root, "src", "images")
    if not os.path.isdir(images_root):
        return []
    existing = [
        d for d in os.listdir(images_root) if os.path.isdir(os.path.join(images_root, d, "x_y_range"))
    ]
    ordered = [loc for loc in LOCALES_ORDER if loc in existing]
    for loc in sorted(existing):
        if loc not in ordered:
            ordered.append(loc)
    return ordered


def iter_xy_range_modules(repo_root: str, locale: str) -> List[Tuple[str, str]]:
    """Return sorted list of (module_id, py_path) under src/images/<locale>/x_y_range/."""
    base = os.path.join(repo_root, "src", "images", locale, "x_y_range")
    if not os.path.isdir(base):
        return []
    results: List[Tuple[str, str]] = []
    for root, dirs, files in os.walk(base):
        dirs[:] = sorted(d for d in dirs if d != "__pycache__")
        for fname in sorted(files):
            if not fname.endswith(".py") or fname == "__init__.py":
                continue
            full = os.path.join(root, fname)
            rel = os.path.relpath(full, base)[:-3].replace(os.sep, "/")
            results.append((rel, full))
    return results


def _inspect_png_header(path: str) -> Optional[Tuple[int, int, int]]:
    """Fast 26-byte PNG IHDR reader (~20x faster than cv2.imread for repo audits)."""
    try:
        with open(path, "rb") as f:
            head = f.read(26)
        if len(head) == 26 and head[:8] == PNG_SIGNATURE and head[12:16] == b"IHDR":
            w, h, _depth, color_type = struct.unpack(">IIBB", head[16:26])
            channels = PNG_COLOR_CHANNELS.get(color_type)
            if w > 0 and h > 0 and channels is not None:
                return w, h, channels
    except OSError:
        return None
    # Fallback to OpenCV decode for non-standard/corrupt images
    try:
        import cv2
        import numpy as np
        buf = np.fromfile(path, dtype=np.uint8)
        im = cv2.imdecode(buf, cv2.IMREAD_UNCHANGED) if buf.size > 0 else None
        if im is None:
            return None
        if im.ndim == 3:
            return int(im.shape[1]), int(im.shape[0]), int(im.shape[2])
        if im.ndim == 2:
            return int(im.shape[1]), int(im.shape[0]), 1
    except Exception:
        pass
    return None


def _audit_item(
    tpl_dir: str, key: str, box: Tuple[int, int, int, int]
) -> Dict[str, object]:
    """Audit a single template key against AGENTS.md section 5 rules."""
    expected_w = box[2] - box[0]
    expected_h = box[3] - box[1]
    exact_path = os.path.join(tpl_dir, key + ".png")
    underscore_alt = os.path.join(tpl_dir, key.replace("-", "_") + ".png")

    issues: List[str] = []
    actual_path: Optional[str] = None
    actual_w = 0
    actual_h = 0
    channels = 0

    if "_" in key:
        issues.append("underscore_key")

    if os.path.isfile(exact_path):
        actual_path = exact_path
    elif "-" in key and os.path.isfile(underscore_alt):
        actual_path = underscore_alt
        issues.append("underscore_filename")
    else:
        issues.append("missing")

    if actual_path is not None:
        info = _inspect_png_header(actual_path)
        if info is None:
            issues.append("unreadable")
        else:
            actual_w, actual_h, channels = info
            if channels != 3:
                issues.append("not_3ch_bgr")
            if (actual_w, actual_h) != (expected_w, expected_h):
                issues.append("size_mismatch")

    return {
        "exists": os.path.isfile(exact_path),
        "path": exact_path,
        "actualPath": actual_path,
        "expectedSize": [expected_w, expected_h],
        "actualSize": [actual_w, actual_h],
        "channels": channels,
        "issues": issues,
    }


def _module_path(repo_root: str, locale: str, module_id: str) -> str:
    return os.path.join(
        repo_root, "src", "images", locale, "x_y_range", *module_id.split("/")
    ) + ".py"


def load_module(repo_root: str, locale: str, module_id: str) -> Dict[str, object]:
    """Read only coordinates. Keep guides, image audits and sorting off the shutter path."""
    path = _module_path(repo_root, locale, module_id)
    parsed = parse_xy_range_file(path)
    if not parsed:
        raise FileNotFoundError("x_y_range file not found or invalid: %s" % path)
    return parsed


def find_reference_template(
    repo_root: str, locale: str, module_id: str, key: str,
    parsed_by_locale: Optional[Dict[str, Optional[dict]]] = None,
) -> Optional[Dict[str, object]]:
    """Find the cleanest existing template PNG from another locale for visual reference."""
    candidates = REFERENCE_PRIORITY.get(locale, ["CN", "Global_en-us", "JP"]) + [locale]
    # Request-local only. A crop, branch switch or external edit is visible on the next request.
    if parsed_by_locale is None:
        parsed_by_locale = {}
    for ref_locale in dict.fromkeys(candidates):
        if ref_locale not in parsed_by_locale:
            parsed_by_locale[ref_locale] = parse_xy_range_file(_module_path(repo_root, ref_locale, module_id))
        parsed = parsed_by_locale[ref_locale]
        if not parsed:
            continue
        xy = parsed["x_y_range"]
        if key not in xy:
            continue
        tpl_dir = os.path.join(repo_root, "src", "images", ref_locale, parsed["path"])
        p = os.path.join(tpl_dir, key + ".png")
        if not os.path.isfile(p) and "-" in key:
            alt = os.path.join(tpl_dir, key.replace("-", "_") + ".png")
            if os.path.isfile(alt):
                p = alt
        if os.path.isfile(p):
            return {
                "locale": ref_locale,
                "path": p,
                "box": list(xy[key]),
            }
    return None


def list_modules_with_audit(repo_root: str, locale: str) -> List[Dict[str, object]]:
    """List all modules for a locale with live AGENTS.md gap counts."""
    guides = load_guides(repo_root)
    modules: List[Dict[str, object]] = []
    for mod_id, py_path in iter_xy_range_modules(repo_root, locale):
        parsed = parse_xy_range_file(py_path)
        if not parsed:
            continue
        tpl_dir = os.path.join(repo_root, "src", "images", locale, parsed["path"])
        xy_map: Dict[str, Tuple[int, int, int, int]] = parsed["x_y_range"]
        total = len(xy_map)
        missing = 0
        mismatched = 0
        underscore = 0
        for key, box in xy_map.items():
            audit = _audit_item(tpl_dir, key, box)
            issues = audit["issues"]
            if "missing" in issues:
                missing += 1
            if "size_mismatch" in issues or "not_3ch_bgr" in issues:
                mismatched += 1
            if "underscore_filename" in issues or "underscore_key" in issues:
                underscore += 1

        guide_meta = guides.get(mod_id, {})
        modules.append(
            {
                "id": mod_id,
                "displayName": guide_meta.get("displayName", mod_id),
                "priority": guide_meta.get("priority", ""),
                "prefix": parsed["prefix"],
                "imageRelPath": parsed["path"],
                "total": total,
                "missing": missing,
                "mismatched": mismatched,
                "underscore": underscore,
                "gapCount": missing + mismatched + underscore,
            }
        )

    # Sort: P0/P1 with gaps first, then remaining gaps, then alphabetical
    priority_rank = {"P0": 0, "P1": 1, "P2": 2, "": 3}
    modules.sort(
        key=lambda m: (
            0 if m["gapCount"] > 0 else 1,
            priority_rank.get(m["priority"], 3),
            -m["missing"],
            m["id"],
        )
    )
    return modules


def build_repo_audit_summary(repo_root: str) -> Dict[str, object]:
    """Compute a concise 5-server audit summary for quick-jump gap navigation."""
    locales = list_locales(repo_root)
    hotspots: List[Dict[str, object]] = []
    per_locale: Dict[str, Dict[str, int]] = {}

    for loc in locales:
        mods = list_modules_with_audit(repo_root, loc)
        tot_missing = sum(m["missing"] for m in mods)
        tot_mismatch = sum(m["mismatched"] for m in mods)
        tot_underscore = sum(m["underscore"] for m in mods)
        per_locale[loc] = {
            "modules": len(mods),
            "missing": tot_missing,
            "mismatched": tot_mismatch,
            "underscore": tot_underscore,
        }
        for m in mods:
            if m["gapCount"] > 0 and m["id"] != "create":
                hotspots.append(
                    {
                        "locale": loc,
                        "module": m["id"],
                        "displayName": m["displayName"],
                        "priority": m["priority"] or ("P0" if m["id"] == "total_assault" else "P2"),
                        "missing": m["missing"],
                        "mismatched": m["mismatched"],
                        "underscore": m["underscore"],
                        "total": m["total"],
                    }
                )

    priority_rank = {"P0": 0, "P1": 1, "P2": 2}
    hotspots.sort(
        key=lambda h: (
            priority_rank.get(h["priority"], 3),
            -h["missing"],
            -h["underscore"],
            h["locale"],
            h["module"],
        )
    )
    return {
        "repoRoot": repo_root,
        "valid": len(locales) > 0,
        "locales": locales,
        "perLocale": per_locale,
        "hotspots": hotspots[:20],
    }


def get_module_tasks(repo_root: str, locale: str, module_id: str) -> Dict[str, object]:
    """Return ordered capture tasks for (locale, module_id) with reference images & guides."""
    parsed = load_module(repo_root, locale, module_id)
    parsed_by_locale = {locale: parsed}

    guides = load_guides(repo_root)
    mod_guide = guides.get(module_id, {})
    items_guide = mod_guide.get("items", {})
    tpl_dir = os.path.join(repo_root, "src", "images", locale, parsed["path"])
    xy_map: Dict[str, Tuple[int, int, int, int]] = parsed["x_y_range"]

    tasks: List[Dict[str, object]] = []
    fallback_order = 100
    for key, box in xy_map.items():
        fallback_order += 1
        g = items_guide.get(key, {})
        audit = _audit_item(tpl_dir, key, box)
        ref = find_reference_template(repo_root, locale, module_id, key, parsed_by_locale)
        tasks.append(
            {
                "key": key,
                "order": int(g.get("order", fallback_order)),
                "group": g.get("group", "模板列表"),
                "cost": g.get("cost", "free"),
                "title": g.get("title", key),
                "instruction": g.get(
                    "instruction",
                    "切换到「%s」静态界面，确认位置与参考图对齐后拍摄" % key,
                ),
                "caution": g.get("caution", ""),
                "box": list(box),
                "audit": audit,
                "reference": ref,
            }
        )

    tasks.sort(key=lambda t: (t["order"], t["key"]))
    for idx, t in enumerate(tasks, start=1):
        t["index"] = idx

    return {
        "locale": locale,
        "module": module_id,
        "displayName": mod_guide.get("displayName", module_id),
        "priority": mod_guide.get("priority", ""),
        "prefix": parsed["prefix"],
        "imageRelPath": parsed["path"],
        "xyRangeFile": parsed["file"],
        "templateDir": tpl_dir,
        "tasks": tasks,
    }


def update_xy_range_box(py_path: str, key: str, box: Tuple[int, int, int, int]) -> None:
    """Update a single key's (x1, y1, x2, y2) tuple in x_y_range/*.py preserving line endings."""
    with open(py_path, "r", encoding="utf-8", newline="") as f:
        text = f.read()

    newline = "\r\n" if "\r\n" in text else "\n"
    pattern = re.compile(
        r"""(['"]""" + re.escape(key) + r"""['"]\s*:\s*)\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*\d+\s*\)"""
    )
    repl = r"\g<1>(%d, %d, %d, %d)" % box
    new_text, count = pattern.subn(repl, text, count=1)
    if count != 1:
        raise ValueError("Could not uniquely match key %r in %s (matches=%d)" % (key, py_path, count))

    tmp_path = py_path + ".tmp"
    with open(tmp_path, "w", encoding="utf-8", newline=newline) as f:
        f.write(new_text)
    os.replace(tmp_path, py_path)
