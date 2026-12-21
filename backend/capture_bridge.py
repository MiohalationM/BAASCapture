"""Script-oriented bridge for importing frames captured by BAAS navigation scripts."""

import os
from typing import Any, Dict, List

import baas_scanner
import image_ops
import server as capture_server


MAX_IMPORTS = 256


class CaptureBridgeError(ValueError):
    pass


def _inside(path: str, root: str) -> bool:
    candidate = os.path.realpath(os.path.expanduser(path))
    base = os.path.realpath(root)
    return candidate == base or candidate.startswith(base + os.sep)


def prepare_capture_script(
    *, repo: str, sessions_root: str, locale: str, module: str, include_captured: bool = False
) -> Dict[str, Any]:
    """Return a script brief and a staging directory for a target-repo capture script."""
    store = capture_server.SessionStore(sessions_root)
    session_dir = store.session_dir(locale, module)
    staging_dir = os.path.join(session_dir, "staging")
    os.makedirs(staging_dir, exist_ok=True)
    data = baas_scanner.get_module_tasks(repo, locale, module)
    captured = store.load_meta(locale, module).get("captures", {})
    tasks = []
    for task in data["tasks"]:
        if not include_captured and task["key"] in captured:
            continue
        tasks.append(
            {
                "key": task["key"],
                "title": task["title"],
                "instruction": task["instruction"],
                "caution": task["caution"],
                "box": task["box"],
                "cost": task["cost"],
                "output": os.path.join(staging_dir, capture_server.safe_segment(task["key"]) + ".png"),
            }
        )
    return {
        "ok": True,
        "repo": repo,
        "locale": locale,
        "module": module,
        "stagingDir": staging_dir,
        "tasks": tasks,
        "contract": [
            "Write and run a script in the target BAAS repository.",
            "Reuse Baas_thread.to_main_page() and core.picture.co_detect() for navigation and stable-screen checks.",
            "Save only lossless 1280x720 BGR PNG frames into stagingDir.",
            "Do not write src/images or x_y_range during collection.",
            "Call baas_import_capture_frames after the script finishes.",
        ],
    }


def import_capture_frames(
    *,
    repo: str,
    sessions_root: str,
    serial: str,
    locale: str,
    module: str,
    files: Any,
) -> Dict[str, Any]:
    """Import staged script output through the normal quality and session writer."""
    if not isinstance(files, dict) or not files:
        raise CaptureBridgeError("files must be a non-empty object keyed by template key")
    if len(files) > MAX_IMPORTS:
        raise CaptureBridgeError("too many files")
    store = capture_server.SessionStore(sessions_root)
    session_dir = store.session_dir(locale, module)
    staging_dir = os.path.join(session_dir, "staging")
    data = baas_scanner.get_module_tasks(repo, locale, module)
    module_data = baas_scanner.load_module(repo, locale, module)
    task_map = {task["key"]: task for task in data["tasks"]}
    prepared: List[tuple[str, Any]] = []
    for key_raw, path_raw in files.items():
        key = str(key_raw).strip()
        path = os.path.abspath(os.path.expanduser(str(path_raw)))
        if key not in task_map:
            raise CaptureBridgeError("Unknown template key: %s" % key)
        if not _inside(path, staging_dir):
            raise CaptureBridgeError("capture files must stay inside the session staging directory")
        if not os.path.isfile(path):
            raise FileNotFoundError("Staged frame not found: %s" % path)
        img = image_ops.imread_unicode(path)
        if img is None or img.ndim != 3 or img.shape != (720, 1280, 3):
            raise CaptureBridgeError("%s must be a 1280x720 3-channel PNG" % key)
        prepared.append((key, img))

    ctx = capture_server.AppContext(repo, sessions_root)
    imported = []
    for key, img in prepared:
        record = ctx.save_frame(repo, locale, module, module_data, key, serial, img)
        imported.append(
            {
                "key": key,
                "capturedAt": record.get("capturedAt"),
                "quality": record.get("quality"),
                "rawPath": record.get("rawPath"),
            }
        )
    return {"ok": True, "imported": imported, "count": len(imported), "stagingDir": staging_dir}
