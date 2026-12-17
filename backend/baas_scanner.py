"""AST-safe BAAS repository scanner, live 5-server audit, and x_y_range updater."""

import ast
import json
import os
import re
from typing import Dict, List, Optional, Tuple

import cv2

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


def load_guides() -> Dict[str, dict]:
    guides_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "guides.json")
    if not os.path.isfile(guides_path):
        return {}
    with open(guides_path, "r", encoding="utf-8") as f:
        return json.load(f)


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
        im = cv2.imread(actual_path, cv2.IMREAD_UNCHANGED)
        if im is None:
            issues.append("unreadable")
        else:
            if im.ndim == 3:
                actual_h, actual_w, channels = im.shape
            elif im.ndim == 2:
                actual_h, actual_w = im.shape
                channels = 1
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


def find_reference_template(
    repo_root: str, locale: str, module_id: str, key: str
) -> Optional[Dict[str, object]]:
    """Find the cleanest existing template PNG from another locale for visual reference."""
    candidates = REFERENCE_PRIORITY.get(locale, ["CN", "Global_en-us", "JP"]) + [locale]
    seen = set()
    for ref_locale in candidates:
        if ref_locale in seen:
            continue
        seen.add(ref_locale)
        py_path = os.path.join(
            repo_root, "src", "images", ref_locale, "x_y_range", *module_id.split("/")
        ) + ".py"
        parsed = parse_xy_range_file(py_path)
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
    guides = load_guides()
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
    py_path = os.path.join(
        repo_root, "src", "images", locale, "x_y_range", *module_id.split("/")
    ) + ".py"
    parsed = parse_xy_range_file(py_path)
    if not parsed:
        raise FileNotFoundError("x_y_range file not found or invalid: %s" % py_path)

    guides = load_guides()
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
        ref = find_reference_template(repo_root, locale, module_id, key)
        tasks.append(
            {
                "key": key,
                "order": int(g.get("order", fallback_order)),
                "group": g.get("group", "模板列表"),
                "cost": g.get("cost", "free"),
                "title": g.get("title", key),
                "instruction": g.get(
                    "instruction",
                    "切换到包含「%s」的稳定画面（1280×720 正常亮度无暗幕），确认位置与参考图一致后按快捷键拍摄。" % key,
                ),
                "caution": g.get("caution", "避开淡入过渡动画与半透明遮罩。"),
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
        "xyRangeFile": py_path,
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
