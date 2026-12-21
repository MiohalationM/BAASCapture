"""Guarded device-input and capture workflow runner.

This is the first, declarative layer for a PTC-shaped BAAS workflow. Programs
compose typed actions instead of receiving an unrestricted adb shell. Input is
dry-run by default and requires an explicit confirmation flag to execute.
"""

import time
from typing import Any, Dict, List

import adb_manager
import baas_scanner
import server as capture_server


MAX_STEPS = 64
MAX_RUN_SECONDS = 120.0
MAX_WAIT_MS = 30_000
CAPTURE_WIDTH = 1280
CAPTURE_HEIGHT = 720


class AutomationError(ValueError):
    pass


def _integer(value: Any, name: str) -> int:
    if isinstance(value, bool):
        raise AutomationError("%s must be an integer" % name)
    try:
        return int(value)
    except (TypeError, ValueError) as exc:
        raise AutomationError("%s must be an integer" % name) from exc


def _point(step: Dict[str, Any], x_name: str, y_name: str) -> List[int]:
    x = _integer(step.get(x_name), x_name)
    y = _integer(step.get(y_name), y_name)
    if not (0 <= x < CAPTURE_WIDTH and 0 <= y < CAPTURE_HEIGHT):
        raise AutomationError(
            "%s/%s must be inside capture coordinates 0..%d × 0..%d"
            % (x_name, y_name, CAPTURE_WIDTH - 1, CAPTURE_HEIGHT - 1)
        )
    return [x, y]


class CaptureProgramRunner:
    """Run a bounded device workflow with explicit input arming."""

    def __init__(
        self,
        repo: str,
        sessions_root: str,
        serial: str,
        locale: str,
        module_id: str,
        *,
        dry_run: bool = True,
        confirm_input: bool = False,
        max_steps: int = MAX_STEPS,
    ):
        self.repo = repo
        self.sessions_root = sessions_root
        self.serial = serial.strip()
        self.locale = locale.strip()
        self.module_id = module_id.strip()
        self.dry_run = bool(dry_run)
        self.confirm_input = bool(confirm_input)
        self.max_steps = max(1, min(_integer(max_steps, "maxSteps"), MAX_STEPS))
        self.ctx = capture_server.AppContext(repo, sessions_root)
        self.module = baas_scanner.load_module(repo, locale, module_id)
        if not self.serial:
            raise AutomationError("serial is required")
        if not self.dry_run and not self.confirm_input:
            raise AutomationError("confirmInput=true is required for device input")

    def _input(self, args: List[str]) -> Dict[str, Any]:
        if self.dry_run:
            return {"executed": False, "command": args}
        adb = adb_manager.find_adb_binary()
        rc, out, err = adb_manager._run(
            [adb, "-s", self.serial, "shell", "input"] + args,
            timeout=5.0,
        )
        if rc != 0:
            raise AutomationError("ADB input failed: %s" % (err or out or "unknown error"))
        return {"executed": True}

    def _capture(self, key: str) -> Dict[str, Any]:
        key = str(key).strip()
        if key not in self.module["x_y_range"]:
            raise AutomationError("Unknown template key: %s" % key)
        if self.dry_run:
            return {"executed": False, "key": key}
        img = adb_manager.capture_lossless_bgr(self.serial)
        record = self.ctx.save_frame(
            self.repo,
            self.locale,
            self.module_id,
            self.module,
            key,
            self.serial,
            img,
        )
        quality = record.get("quality") or {}
        return {
            "executed": True,
            "key": key,
            "capturedAt": record.get("capturedAt"),
            "width": record.get("width"),
            "height": record.get("height"),
            "quality": {
                "status": quality.get("status"),
                "warnings": quality.get("warnings", []),
            },
        }

    def run(self, steps: Any) -> Dict[str, Any]:
        if not isinstance(steps, list) or not steps:
            raise AutomationError("steps must be a non-empty array")
        if len(steps) > self.max_steps:
            raise AutomationError("program exceeds maxSteps=%d" % self.max_steps)
        started = time.monotonic()
        results: List[Dict[str, Any]] = []
        for index, raw_step in enumerate(steps):
            if time.monotonic() - started > MAX_RUN_SECONDS:
                raise AutomationError("program exceeded the 120 second time limit")
            if not isinstance(raw_step, dict):
                raise AutomationError("step %d must be an object" % index)
            action = str(raw_step.get("action", "")).strip().lower()
            if action == "tap":
                x, y = _point(raw_step, "x", "y")
                result = self._input(["tap", str(x), str(y)])
                results.append({"index": index, "action": action, "x": x, "y": y, **result})
            elif action == "swipe":
                x1, y1 = _point(raw_step, "x1", "y1")
                x2, y2 = _point(raw_step, "x2", "y2")
                duration = _integer(raw_step.get("durationMs", 300), "durationMs")
                if not 1 <= duration <= MAX_WAIT_MS:
                    raise AutomationError("durationMs must be between 1 and %d" % MAX_WAIT_MS)
                result = self._input(
                    ["swipe", str(x1), str(y1), str(x2), str(y2), str(duration)]
                )
                results.append({"index": index, "action": action, "durationMs": duration, **result})
            elif action == "wait":
                wait_ms = _integer(raw_step.get("ms", 0), "ms")
                if not 0 <= wait_ms <= MAX_WAIT_MS:
                    raise AutomationError("ms must be between 0 and %d" % MAX_WAIT_MS)
                if not self.dry_run:
                    time.sleep(wait_ms / 1000.0)
                results.append({"index": index, "action": action, "ms": wait_ms, "executed": not self.dry_run})
            elif action == "capture":
                result = self._capture(raw_step.get("key", ""))
                results.append({"index": index, "action": action, **result})
            else:
                raise AutomationError(
                    "unsupported action %r, use tap, swipe, wait, or capture" % action
                )
        return {
            "ok": True,
            "dryRun": self.dry_run,
            "inputArmed": self.confirm_input and not self.dry_run,
            "serial": self.serial,
            "locale": self.locale,
            "module": self.module_id,
            "steps": results,
            "elapsedMs": int((time.monotonic() - started) * 1000),
        }


def run_capture_program(
    *,
    repo: str,
    sessions_root: str,
    serial: str,
    locale: str,
    module: str,
    steps: Any,
    dry_run: bool = True,
    confirm_input: bool = False,
    max_steps: int = MAX_STEPS,
) -> Dict[str, Any]:
    runner = CaptureProgramRunner(
        repo,
        sessions_root,
        serial,
        locale,
        module,
        dry_run=dry_run,
        confirm_input=confirm_input,
        max_steps=max_steps,
    )
    return runner.run(steps)
