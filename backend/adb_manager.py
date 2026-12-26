"""Device-agnostic ADB discovery, health checks, and lossless screenshot capture."""

import glob
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
from typing import Any, Dict, List, Optional, Tuple

# Common local Android emulator ADB TCP ports across macOS / Windows / Linux.
# Probed on demand (only when the user clicks Discover or no device is attached);
# never hardcoded to a single vendor.
COMMON_LOCAL_ADB_PORTS = [
    (16384, "MuMu Player (16384)"),
    (16385, "MuMu Player (16385)"),
    (16386, "MuMu Player (16386)"),
    (16387, "MuMu Player (16387)"),
    (16416, "MuMu Player Instance 2 (16416)"),
    (16448, "MuMu Player Instance 3 (16448)"),
    (7555, "MuMu Player Legacy (7555)"),
    (5555, "Standard ADB / LDPlayer / BlueStacks (5555)"),
    (5557, "Emulator Instance 2 (5557)"),
    (5565, "BlueStacks (5565)"),
    (62001, "NoxPlayer (62001)"),
    (21503, "MEmu (21503)"),
]


_CUSTOM_ADB_PATH: str = ""
_ACTIVE_REPO_ROOT: str = ""


def set_custom_adb_path(path: Optional[str]) -> None:
    global _CUSTOM_ADB_PATH
    _CUSTOM_ADB_PATH = (path or "").strip()


def get_custom_adb_path() -> str:
    return _CUSTOM_ADB_PATH


def set_active_repo_root(repo_root: Optional[str]) -> None:
    global _ACTIVE_REPO_ROOT
    _ACTIVE_REPO_ROOT = (repo_root or "").strip()


def _is_executable(path: str) -> bool:
    if not path:
        return False
    expanded = os.path.expanduser(path)
    if not os.path.isfile(expanded):
        return False
    if sys.platform == "win32":
        return expanded.lower().endswith((".exe", ".bat", ".cmd"))
    return os.access(expanded, os.X_OK)


def find_adb_binary(
    custom_adb: Optional[str] = None,
    repo_root: Optional[str] = None,
    platform_name: Optional[str] = None,
) -> str:
    """Locate adb across custom override, env var, PATH, Android SDK, and major emulators."""
    plat = platform_name or sys.platform
    exe_name = "adb.exe" if plat == "win32" else "adb"

    # 1. Explicit override (parameter -> runtime config -> env var)
    for explicit in (
        custom_adb,
        _CUSTOM_ADB_PATH,
        os.environ.get("BAAS_CAPTURE_ADB", ""),
    ):
        val = (explicit or "").strip()
        if val and _is_executable(val):
            return os.path.abspath(os.path.expanduser(val))

    # 2. PATH lookup
    found = shutil.which("adb")
    if found:
        return found

    candidates: List[str] = []

    # 3. Android SDK env vars
    for sdk_env in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        sdk_root = os.environ.get(sdk_env, "").strip()
        if sdk_root:
            candidates.append(os.path.join(sdk_root, "platform-tools", exe_name))

    # 4. Bundled inside active BAAS repo / adjacent env if present
    active_repo = (repo_root or _ACTIVE_REPO_ROOT).strip()
    if active_repo:
        candidates.extend(
            [
                os.path.join(active_repo, "env", "platform-tools", exe_name),
                os.path.join(active_repo, "platform-tools", exe_name),
            ]
        )

    # 5. OS & major emulator bundled ADB locations (bounded shallow checks, zero deep crawl)
    if plat == "darwin":
        candidates.extend(
            [
                "/opt/homebrew/bin/adb",
                "/usr/local/bin/adb",
                os.path.expanduser("~/Library/Android/sdk/platform-tools/adb"),
                "/Applications/BAAS/platform-tools/adb",
            ]
        )
        for pattern in (
            "/Applications/MuMuPlayer*.app/Contents/MacOS/tools/adb",
            "/Applications/MuMuPlayer*.app/Contents/MacOS/MuMuEmulator.app/Contents/MacOS/tools/adb",
            "/Applications/Netease/MuMuPlayer*.app/Contents/MacOS/tools/adb",
        ):
            candidates.extend(sorted(glob.glob(pattern)))
    elif plat == "win32":
        local_app = os.environ.get("LOCALAPPDATA", "")
        prog_files = os.environ.get("ProgramFiles", r"C:\Program Files")
        prog_x86 = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
        if local_app:
            candidates.append(os.path.join(local_app, "Android", "Sdk", "platform-tools", "adb.exe"))
        for base_dir in (prog_files, r"D:\Program Files", r"D:"):
            candidates.extend(
                [
                    os.path.join(base_dir, "Netease", "MuMuPlayerGlobal-12.0", "shell", "adb.exe"),
                    os.path.join(base_dir, "Netease", "MuMuPlayer-12.0", "shell", "adb.exe"),
                    os.path.join(base_dir, "Netease", "MuMu Player 12", "shell", "adb.exe"),
                    os.path.join(base_dir, "BlueStacks_nxt", "HD-Adb.exe"),
                ]
            )
        candidates.extend(
            [
                r"C:\LDPlayer\LDPlayer9\adb.exe",
                r"D:\LDPlayer\LDPlayer9\adb.exe",
                r"C:\LDPlayer\LDPlayer4.0\adb.exe",
                r"D:\LDPlayer\LDPlayer4.0\adb.exe",
                os.path.join(prog_x86, "Nox", "bin", "nox_adb.exe"),
            ]
        )
    else:
        candidates.extend(
            [
                "/usr/bin/adb",
                "/usr/local/bin/adb",
                os.path.expanduser("~/Android/Sdk/platform-tools/adb"),
            ]
        )

    for path in candidates:
        if _is_executable(path):
            return os.path.abspath(os.path.expanduser(path))

    return exe_name


_SUBPROCESS_KWARGS: Dict[str, Any] = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def _run(cmd: List[str], timeout: float = 10.0, binary: bool = False):
    res = subprocess.run(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=timeout,
        **_SUBPROCESS_KWARGS,
    )
    if binary:
        return res.returncode, res.stdout, res.stderr.decode("utf-8", errors="replace").strip()
    return (
        res.returncode,
        res.stdout.decode("utf-8", errors="replace").strip(),
        res.stderr.decode("utf-8", errors="replace").strip(),
    )


def _port_open(host: str, port: int, timeout: float = 0.12) -> bool:
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.settimeout(timeout)
    try:
        return sock.connect_ex((host, port)) == 0
    except OSError:
        return False
    finally:
        sock.close()


def _parse_adb_devices(output: str) -> List[Dict[str, str]]:
    devices: List[Dict[str, str]] = []
    for line in output.splitlines():
        line = line.strip()
        if not line or line.startswith("List of devices") or line.startswith("*"):
            continue
        parts = line.split()
        if len(parts) < 2:
            continue
        serial = parts[0]
        state = parts[1]
        meta: Dict[str, str] = {}
        for token in parts[2:]:
            if ":" in token:
                k, v = token.split(":", 1)
                meta[k] = v
        model = meta.get("model", "").replace("_", " ")
        transport = "tcp" if ":" in serial else "usb"
        label = "%s (%s)" % (model, serial) if model else serial
        devices.append(
            {
                "serial": serial,
                "state": state,
                "model": model,
                "transport": transport,
                "label": label,
            }
        )
    return devices


def list_devices(probe_local: bool = False) -> Dict[str, object]:
    """List connected ADB devices, optionally probing open local emulator ports."""
    adb = find_adb_binary()
    probed: List[str] = []

    if probe_local:
        for port, _hint in COMMON_LOCAL_ADB_PORTS:
            if _port_open("127.0.0.1", port):
                addr = "127.0.0.1:%d" % port
                try:
                    _run([adb, "connect", addr], timeout=2.5)
                    probed.append(addr)
                except Exception:
                    pass

    try:
        rc, out, err = _run([adb, "devices", "-l"], timeout=5.0)
    except FileNotFoundError:
        return {
            "adbPath": adb,
            "adbAvailable": False,
            "devices": [],
            "probed": probed,
            "error": "ADB binary not found on PATH.",
        }
    except Exception as exc:
        return {
            "adbPath": adb,
            "adbAvailable": False,
            "devices": [],
            "probed": probed,
            "error": str(exc),
        }

    if rc != 0:
        return {
            "adbPath": adb,
            "adbAvailable": False,
            "devices": [],
            "probed": probed,
            "error": err or "adb devices failed",
        }

    return {
        "adbPath": adb,
        "adbAvailable": True,
        "devices": _parse_adb_devices(out),
        "probed": probed,
        "error": None,
    }


def connect_device(address: str) -> Dict[str, object]:
    """Connect to a user-provided TCP ADB address (e.g. 127.0.0.1:5555)."""
    addr = address.strip()
    if not addr:
        return {"ok": False, "message": "Address is empty."}
    adb = find_adb_binary()
    try:
        rc, out, err = _run([adb, "connect", addr], timeout=5.0)
    except Exception as exc:
        return {"ok": False, "message": str(exc)}
    combined = (out + " " + err).strip()
    ok = rc == 0 and ("connected" in combined.lower() or "already connected" in combined.lower())
    return {"ok": ok, "message": combined or ("Connected" if ok else "Connection failed")}


def parse_wm_size(raw: str) -> Optional[Tuple[int, int]]:
    """Parse override or physical size from `wm size` output."""
    override = re.search(r"Override size:\s*(\d+)x(\d+)", raw)
    if override:
        return int(override.group(1)), int(override.group(2))
    physical = re.search(r"Physical size:\s*(\d+)x(\d+)", raw)
    if physical:
        return int(physical.group(1)), int(physical.group(2))
    return None


def get_device_health(serial: str, include_focus: bool = False) -> Dict[str, object]:
    """Inspect ADB readiness, 1280x720 geometry, and pointer_location with minimal emulator wakeups."""
    adb = find_adb_binary()
    if not serial:
        return {
            "connected": False,
            "serial": "",
            "resolutionOk": False,
            "width": 0,
            "height": 0,
            "wmSizeRaw": "",
            "pointerLocationOff": False,
            "pointerLocationRaw": "",
            "focus": "",
            "error": "No device selected.",
        }

    try:
        # Single lightweight shell call instead of 3-4 separate ADB round-trips + heavy dumpsys window
        shell_cmd = (
            "wm size; echo __PTR__; settings get system pointer_location"
        )
        rc, out, err = _run([adb, "-s", serial, "shell", shell_cmd], timeout=3.5)
        if rc != 0:
            return {
                "connected": False,
                "serial": serial,
                "resolutionOk": False,
                "width": 0,
                "height": 0,
                "wmSizeRaw": "",
                "pointerLocationOff": False,
                "pointerLocationRaw": "",
                "focus": "",
                "error": err or "Device unavailable",
            }
        parts = out.split("__PTR__", 1)
        wm_raw = parts[0].strip()
        ptr_raw = parts[1].strip() if len(parts) > 1 else ""

        focus = ""
        if include_focus:
            _, win_raw, _ = _run([adb, "-s", serial, "shell", "dumpsys", "window"], timeout=4.0)
            for line in win_raw.splitlines():
                if "mCurrentFocus" in line or "mFocusedApp" in line:
                    focus = line.strip()
                    break
    except Exception as exc:
        return {
            "connected": False,
            "serial": serial,
            "resolutionOk": False,
            "width": 0,
            "height": 0,
            "wmSizeRaw": "",
            "pointerLocationOff": False,
            "pointerLocationRaw": "",
            "focus": "",
            "error": str(exc),
        }

    parsed = parse_wm_size(wm_raw)
    w, h = parsed if parsed else (0, 0)
    # Android `wm size` often reports 720x1280 in portrait-native config even when
    # a landscape game outputs 1280x720; both orientations match 1280x720 target.
    res_ok = sorted((w, h)) == [720, 1280]
    ptr_clean = ptr_raw.strip()
    ptr_off = ptr_clean != "1"

    return {
        "connected": True,
        "serial": serial,
        "resolutionOk": res_ok,
        "width": w,
        "height": h,
        "wmSizeRaw": wm_raw.replace("\n", " | "),
        "pointerLocationOff": ptr_off,
        "pointerLocationRaw": ptr_clean or "null",
        "focus": focus,
        "error": None,
    }


def disable_pointer_location(serial: str) -> Dict[str, object]:
    """Turn off Android pointer_location overlay on the selected device."""
    adb = find_adb_binary()
    rc, out, err = _run(
        [adb, "-s", serial, "shell", "settings", "put", "system", "pointer_location", "0"],
        timeout=4.0,
    )
    return {"ok": rc == 0, "message": err or out or "pointer_location set to 0"}


def decode_raw_screencap(raw_bytes: bytes) -> Optional[Any]:
    """Decode uncompressed `adb exec-out screencap` RGBA framebuffer (API <26 12B or >=26 16B header)."""
    if len(raw_bytes) < 16:
        return None
    w, h, fmt = struct.unpack("<III", raw_bytes[:12])
    if w <= 0 or h <= 0 or w > 8192 or h > 8192:
        return None
    # Format 1 = PIXEL_FORMAT_RGBA_8888 (4 bytes/pixel)
    expected = w * h * 4
    header_len = len(raw_bytes) - expected
    if fmt != 1 or header_len not in (12, 16):
        return None
    import cv2
    import numpy as np
    rgba = np.frombuffer(raw_bytes, dtype=np.uint8, offset=header_len, count=expected).reshape((h, w, 4))
    return cv2.cvtColor(rgba, cv2.COLOR_RGBA2BGR)


_ADB_SMART_SOCKET_HOST = "127.0.0.1"
_ADB_SMART_SOCKET_PORT = 5037
_MAX_RAW_SCREENSHOT_BYTES = 64 * 1024 * 1024


def _local_adb_socket_allowed(serial: str) -> bool:
    """Use the smart socket only for the default local ADB server configuration."""
    if not serial or ":" not in serial:
        return False
    host, _port = serial.rsplit(":", 1)
    if host not in ("127.0.0.1", "localhost"):
        return False
    # Explicit ADB routing must continue through the user's configured adb CLI.
    if get_custom_adb_path() or os.environ.get("BAAS_CAPTURE_ADB", "").strip():
        return False
    for name in (
        "ADB_SERVER_SOCKET",
        "ANDROID_ADB_SERVER_ADDRESS",
        "ANDROID_ADB_SERVER_PORT",
        "ADB_SERVER_PORT",
    ):
        if os.environ.get(name, "").strip():
            return False
    return True


def _adb_smart_request(sock: socket.socket, service: str) -> None:
    payload = service.encode("utf-8")
    sock.sendall(("%04x" % len(payload)).encode("ascii") + payload)


def _adb_smart_status(sock: socket.socket) -> None:
    status = bytearray()
    while len(status) < 4:
        part = sock.recv(4 - len(status))
        if not part:
            raise RuntimeError("ADB server closed before status")
        status.extend(part)
    if bytes(status) == b"OKAY":
        return
    if bytes(status) != b"FAIL":
        raise RuntimeError("Unexpected ADB server status")
    length = bytearray()
    while len(length) < 4:
        part = sock.recv(4 - len(length))
        if not part:
            raise RuntimeError("ADB server closed while reading failure")
        length.extend(part)
    try:
        size = int(bytes(length), 16)
    except ValueError as exc:
        raise RuntimeError("Invalid ADB failure length") from exc
    message = bytearray()
    while len(message) < size:
        part = sock.recv(min(65536, size - len(message)))
        if not part:
            break
        message.extend(part)
    raise RuntimeError(bytes(message).decode("utf-8", errors="replace") or "ADB request failed")


def _capture_raw_via_local_adb_server(serial: str, timeout: float = 6.0) -> Optional[bytes]:
    """Request raw screencap through the local ADB server smart socket.

    A fresh connection is intentional. It avoids keeping an emulator shell alive
    and leaves the existing CLI path available for USB and custom ADB setups.
    """
    if not _local_adb_socket_allowed(serial):
        return None
    try:
        with socket.create_connection(
            (_ADB_SMART_SOCKET_HOST, _ADB_SMART_SOCKET_PORT), timeout=timeout
        ) as sock:
            sock.settimeout(timeout)
            _adb_smart_request(sock, "host:transport:%s" % serial)
            _adb_smart_status(sock)
            _adb_smart_request(sock, "exec:screencap")
            _adb_smart_status(sock)
            chunks = []
            total = 0
            while True:
                chunk = sock.recv(1024 * 1024)
                if not chunk:
                    break
                total += len(chunk)
                if total > _MAX_RAW_SCREENSHOT_BYTES:
                    raise RuntimeError("ADB screenshot exceeds size limit")
                chunks.append(chunk)
            return b"".join(chunks)
    except (OSError, RuntimeError):
        return None


def capture_lossless_bgr(serial: str) -> Any:
    """Capture a lossless 3-channel BGR frame (fast raw framebuffer first, PNG fallback)."""
    adb = find_adb_binary()

    # Fast path: uncompressed raw framebuffer skips slow Android-side PNG zlib compression (~3-4x faster)
    raw_bytes = _capture_raw_via_local_adb_server(serial)
    if raw_bytes is not None:
        decoded = decode_raw_screencap(raw_bytes)
        if decoded is not None:
            return decoded

    rc, raw_bytes, _ = _run([adb, "-s", serial, "exec-out", "screencap"], timeout=6.0, binary=True)
    if rc == 0 and raw_bytes:
        decoded = decode_raw_screencap(raw_bytes)
        if decoded is not None:
            return decoded

    # Fallback path: lossless PNG stream via `screencap -p`
    rc, png_bytes, err = _run(
        [adb, "-s", serial, "exec-out", "screencap", "-p"],
        timeout=8.0,
        binary=True,
    )
    if rc != 0 or not png_bytes:
        raise RuntimeError("ADB screencap failed: %s" % (err or "empty output"))

    import cv2
    import numpy as np
    arr = np.frombuffer(png_bytes, dtype=np.uint8)
    img = cv2.imdecode(arr, cv2.IMREAD_UNCHANGED)
    if img is None:
        raise RuntimeError("Failed to decode lossless PNG from ADB screencap.")

    if img.ndim == 3 and img.shape[2] == 4:
        img = cv2.cvtColor(img, cv2.COLOR_BGRA2BGR)
    elif img.ndim != 3 or img.shape[2] != 3:
        raise RuntimeError("Unexpected screenshot channels: %s" % (img.shape,))

    return img
