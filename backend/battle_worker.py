#!/usr/bin/env python3
"""Managed lossless 1280x720 ROS 2 MCAP recording worker for BAAS Capture HUD.

Streams bit-exact RGBA_8888 frames from Android SurfaceControl + ImageReader via
`rawframe.jar` over `adb forward`, encodes lossless PNGs in parallel, seals a
BAAS_Cpp-compatible `.mcap` + `metadata.yaml` + `dataset_index.pb`, and emits
JSON-line status updates on stdout while reading `stop` / `mark` commands from stdin.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import datetime
import json
import os
import shutil
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import cv2
import numpy as np

_THIS_DIR = Path(__file__).resolve().parent
if str(_THIS_DIR) not in sys.path:
    sys.path.insert(0, str(_THIS_DIR))

import baas_battle_recording_pb2 as pb  # noqa: E402
from mcap_ros2_writer import (  # noqa: E402
    BaasMcapRos2Writer,
    remove_dataset_index_entry_atomic,
    upsert_dataset_index_pb_atomic,
)

SOCKET_NAME = "baas_rawframe"
REMOTE_JAR = "/data/local/tmp/rawframe.jar"
LOCAL_JAR = _THIS_DIR / "rawframe.jar"

_SUBPROCESS_KWARGS: dict = (
    {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)}
    if sys.platform == "win32"
    else {}
)


def _emit(payload: dict) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def _find_adb(custom: str = "") -> str:
    if custom and os.path.isfile(custom):
        return custom
    try:
        import adb_manager as _adb_mgr

        resolved = _adb_mgr.find_adb_binary(custom_adb=custom)
        if resolved and os.path.isfile(resolved):
            return resolved
    except Exception:
        pass
    local_app = os.environ.get("LOCALAPPDATA", "")
    candidates = [
        shutil.which("adb"),
        "/opt/homebrew/bin/adb",
        "/usr/local/bin/adb",
        str(Path.home() / "Library/Android/sdk/platform-tools/adb"),
    ]
    if local_app:
        candidates.append(os.path.join(local_app, "Android", "Sdk", "platform-tools", "adb.exe"))
    for cand in candidates:
        if cand and os.path.isfile(cand):
            return cand
    raise FileNotFoundError("adb not found")


def _pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def _recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray(n)
    mv = memoryview(buf)
    got = 0
    while got < n:
        r = sock.recv_into(mv[got:])
        if r == 0:
            raise EOFError(f"Socket closed early ({got}/{n} bytes)")
        got += r
    return bytes(buf)


def _split_csv(raw: str) -> List[str]:
    return [x.strip() for x in raw.split(",") if x.strip()]


def _percentile(vals: List[float], p: float) -> float:
    if not vals:
        return 0.0
    s = sorted(vals)
    idx = min(len(s) - 1, max(0, int(round((p / 100.0) * (len(s) - 1)))))
    return float(s[idx])


def _encode_png_task(
    entity_id: int,
    log_time_ns: int,
    rgba_bytes: bytes,
    width: int,
    height: int,
    png_level: int,
) -> Tuple[int, int, int, int, bytes]:
    rgba = np.frombuffer(rgba_bytes, dtype=np.uint8).reshape((height, width, 4))
    bgr = cv2.cvtColor(rgba, cv2.COLOR_RGBA2BGR)
    ok, enc = cv2.imencode(".png", bgr, [cv2.IMWRITE_PNG_COMPRESSION, png_level])
    if not ok:
        raise RuntimeError(f"cv2.imencode failed for entity {entity_id}")
    return entity_id, log_time_ns, width, height, enc.tobytes()


def _save_preview_thumb(rgba_bytes: Optional[bytes], width: int, height: int, out_path: Path) -> str:
    if not rgba_bytes:
        return ""
    rgba = np.frombuffer(rgba_bytes, dtype=np.uint8).reshape((height, width, 4))
    bgr = cv2.cvtColor(rgba, cv2.COLOR_RGBA2BGR)
    thumb = cv2.resize(bgr, (320, 180), interpolation=cv2.INTER_AREA)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(str(out_path) + ".tmp.png")
    ok, enc = cv2.imencode(".png", thumb, [cv2.IMWRITE_PNG_COMPRESSION, 3])
    if not ok:
        return ""
    tmp.write_bytes(enc.tobytes())
    os.replace(tmp, out_path)
    return str(out_path)


def _run_delete_index(dataset_root: Path, sample_id: str) -> int:
    removed = remove_dataset_index_entry_atomic(dataset_root, sample_id)
    _emit({"event": "deleted_index", "sampleId": sample_id, "removed": removed})
    return 0


def main() -> int:
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            try:
                stream.reconfigure(encoding="utf-8", errors="replace")
            except Exception:
                pass

    default_emulator = "mumu_windows" if sys.platform == "win32" else "mumu_macos"
    recorder_source = (
        "baas_capture_win_recorder"
        if sys.platform == "win32"
        else ("baas_capture_mac_recorder" if sys.platform == "darwin" else "baas_capture_recorder")
    )

    p = argparse.ArgumentParser(description="BAAS Capture managed battle MCAP worker")
    p.add_argument("--delete-index-only", action="store_true")
    p.add_argument("--dataset-root", required=True)
    p.add_argument("--sample-id", required=True)
    p.add_argument("--serial", default="")
    p.add_argument("--adb-path", default="")
    p.add_argument("--preview-dir", default="")
    p.add_argument("--live-frame-path", default="", help="Optional path for atomic live RGBA_8888 snapshots")
    p.add_argument("--fps", type=float, default=30.0)
    p.add_argument("--duration", type=float, default=50.0, help="0 = manual stop")
    p.add_argument("--dedup-exact", type=int, default=1)
    p.add_argument("--png-compression", type=int, default=1)
    p.add_argument("--writer-threads", type=int, default=4)
    p.add_argument("--server", default="Global")
    p.add_argument("--language", default="zh-tw")
    p.add_argument("--emulator", default=default_emulator)
    p.add_argument("--battle-type", default="normal")
    p.add_argument("--boss", default="")
    p.add_argument("--slot-count", type=int, default=3)
    p.add_argument("--max-cost", type=float, default=10.0)
    p.add_argument("--quality", default="high")
    p.add_argument("--bloom", type=int, default=0)
    p.add_argument("--game-fps", type=int, default=60)
    p.add_argument("--formation", default="")
    p.add_argument("--tags", default="")
    args = p.parse_args()

    dataset_root = Path(args.dataset_root).expanduser().resolve()
    if args.delete_index_only:
        return _run_delete_index(dataset_root, args.sample_id)

    if not LOCAL_JAR.is_file():
        _emit({"event": "error", "message": f"缺少 rawframe.jar: {LOCAL_JAR}"})
        return 1
    if not args.serial:
        _emit({"event": "error", "message": "未指定 ADB 设备"})
        return 1

    adb = _find_adb(args.adb_path)
    serial = args.serial
    port = _pick_free_port()

    # Push rawframe.jar and start RawFrameServer cleanly
    subprocess.run(
        [adb, "-s", serial, "shell", "pkill -f RawFrameServer"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        **_SUBPROCESS_KWARGS,
    )
    push = subprocess.run(
        [adb, "-s", serial, "push", str(LOCAL_JAR), REMOTE_JAR],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        **_SUBPROCESS_KWARGS,
    )
    if push.returncode != 0:
        _emit({"event": "error", "message": f"推送 rawframe.jar 失败: {(push.stderr or push.stdout).strip()}"})
        return 1

    fwd = subprocess.run(
        [adb, "-s", serial, "forward", f"tcp:{port}", f"localabstract:{SOCKET_NAME}"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        **_SUBPROCESS_KWARGS,
    )
    if fwd.returncode != 0:
        _emit({"event": "error", "message": f"建立 adb forward 失败: {(fwd.stderr or fwd.stdout).strip()}"})
        return 1

    srv_cmd = [
        adb, "-s", serial, "shell",
        f"CLASSPATH={REMOTE_JAR} app_process /system/bin RawFrameServer {SOCKET_NAME} 1280 720",
    ]
    srv_proc = subprocess.Popen(
        srv_cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        **_SUBPROCESS_KWARGS,
    )

    stop_event = threading.Event()
    mark_lock = threading.Lock()
    mark_state = {"pending": False, "count": 0}

    def _handle_sig(_sig, _frame):
        stop_event.set()

    for _sig in (signal.SIGINT, signal.SIGTERM):
        try:
            signal.signal(_sig, _handle_sig)
        except Exception:
            pass

    def _stdin_loop():
        try:
            for line in sys.stdin:
                cmd = line.strip().lower()
                if cmd in ("stop", "q", "quit"):
                    stop_event.set()
                    break
                if cmd in ("mark", "m"):
                    with mark_lock:
                        mark_state["pending"] = True
                        mark_state["count"] += 1
        except Exception:
            pass

    threading.Thread(target=_stdin_loop, name="stdin-cmd", daemon=True).start()

    sock: Optional[socket.socket] = None
    try:
        ready = False
        boot_lines: List[str] = []
        t0 = time.monotonic()
        while time.monotonic() - t0 < 8.0:
            line = srv_proc.stdout.readline() if srv_proc.stdout else ""
            if line:
                s = line.strip()
                boot_lines.append(s)
                if "LISTENING" in s:
                    ready = True
                    break
            elif srv_proc.poll() is not None:
                break
            else:
                time.sleep(0.02)
        if not ready:
            _emit({"event": "error", "message": "RawFrameServer 启动失败: " + " | ".join(boot_lines[-4:])})
            return 1

        sock = socket.create_connection(("127.0.0.1", port), timeout=5.0)
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

        sample_id = args.sample_id
        sample_dir = dataset_root / "samples" / sample_id
        sample_dir.mkdir(parents=True, exist_ok=True)
        mcap_path = sample_dir / f"{sample_id}_0.mcap"
        yaml_path = sample_dir / "metadata.yaml"

        now_utc = datetime.datetime.now(datetime.timezone.utc)
        start_epoch_ns = time.time_ns()
        writer = BaasMcapRos2Writer(
            mcap_path=mcap_path,
            metadata_yaml_path=yaml_path,
            library=recorder_source,
        )
        timeline = pb.TimelineIndex()
        timeline.schema_version = 2

        fps_milli_hz = max(100, int(round(args.fps * 1000.0)))
        sock.sendall(b"P" + struct.pack(">iB", fps_milli_hz, 1 if args.dedup_exact else 0))

        _emit({
            "event": "ready",
            "sampleId": sample_id,
            "targetFps": float(args.fps),
            "durationSec": float(args.duration),
        })

        pool = concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.writer_threads))
        inflight: Dict[int, concurrent.futures.Future] = {}
        next_entity_id = 0
        next_commit_id = 0
        last_raw_bytes: Optional[bytes] = None
        last_entity_id = -1
        duplicate_count = 0
        pacing_dropped = 0
        writer_dropped = 0
        latencies_ms: List[float] = []
        jitters_ms: List[float] = []
        first_raw_bytes: Optional[bytes] = None
        latest_raw_bytes: Optional[bytes] = None
        max_inflight = max(8, args.writer_threads * 4)

        live_frame_path = Path(args.live_frame_path) if args.live_frame_path else None
        live_slot_lock = threading.Lock()
        live_slot_event = threading.Event()
        live_slot_stop = threading.Event()
        live_slot_buf: Dict[str, Optional[bytes]] = {"raw": None}
        live_writer_thread: Optional[threading.Thread] = None
        t_last_live_push = 0.0

        if live_frame_path is not None:
            live_frame_path.parent.mkdir(parents=True, exist_ok=True)
            live_tmp_path = Path(str(live_frame_path) + ".tmp")

            def _live_writer_loop() -> None:
                while not live_slot_stop.is_set():
                    live_slot_event.wait(timeout=0.2)
                    live_slot_event.clear()
                    with live_slot_lock:
                        buf = live_slot_buf["raw"]
                        live_slot_buf["raw"] = None
                    if not buf:
                        continue
                    try:
                        live_tmp_path.write_bytes(buf)
                        os.replace(live_tmp_path, live_frame_path)
                    except OSError:
                        pass

            live_writer_thread = threading.Thread(
                target=_live_writer_loop, name="live-frame-writer", daemon=True
            )
            live_writer_thread.start()

        def drain_ready(block_all: bool = False) -> None:
            nonlocal next_commit_id
            while next_commit_id in inflight:
                fut = inflight[next_commit_id]
                if not block_all and not fut.done():
                    break
                eid, log_time_ns, fw, fh, png_bytes = fut.result()
                del inflight[next_commit_id]
                writer.write_entity_png(eid, log_time_ns, fw, fh, png_bytes)
                next_commit_id += 1

        t_rec_start = time.monotonic()
        t_warmup_start = t_rec_start
        t_last_emit = 0.0
        sock.settimeout(0.5)

        while not stop_event.is_set():
            elapsed = time.monotonic() - t_rec_start
            if args.duration > 0 and elapsed >= args.duration:
                break

            try:
                tag = _recv_exact(sock, 1)
            except socket.timeout:
                continue
            except EOFError:
                break

            if tag == b"N":
                continue

            if tag == b"S":
                _seq, _ts, sched_us, start_us, done_us, drop_b = struct.unpack(">qqqqqi", _recv_exact(sock, 44))
                if last_entity_id < 0:
                    continue
                jitter_us = int(start_us - sched_us)
                with mark_lock:
                    do_mark = mark_state["pending"]
                    mark_state["pending"] = False
                    marked_count = mark_state["count"]
                timeline.scheduled_us.append(sched_us)
                timeline.capture_start_us.append(start_us)
                timeline.capture_done_us.append(done_us)
                timeline.jitter_us.append(jitter_us)
                timeline.ref_frame.append(last_entity_id)
                timeline.manual_flags.append(1 if do_mark else 0)
                timeline.dropped_before.append(drop_b)
                timeline.record_flags.append(1)
                duplicate_count += 1
                pacing_dropped += drop_b
                latencies_ms.append(max(0.0, (done_us - start_us) / 1000.0))
                jitters_ms.append(abs(jitter_us) / 1000.0)
                drain_ready(block_all=False)
            elif tag == b"D":
                w, h, _seq, _ts, sched_us, start_us, done_us, drop_b = struct.unpack(">IIqqqqqi", _recv_exact(sock, 52))
                if w != 1280 or h != 720:
                    raise RuntimeError(f"分辨率变为 {w}x{h}（必须固定 1280x720），已安全停止")
                t_rx0 = time.perf_counter()
                raw = _recv_exact(sock, w * h * 4)
                rx_ms = (time.perf_counter() - t_rx0) * 1000.0

                # Skip initial uninitialized black ImageReader warm-up frames (up to 1.5s) before frame 0
                if last_entity_id < 0 and (time.monotonic() - t_warmup_start) < 1.5:
                    sample_rgb = np.frombuffer(raw, dtype=np.uint8).reshape((h, w, 4))[::16, ::16, :3]
                    if int(sample_rgb.max()) < 8:
                        continue
                    t_rec_start = time.monotonic()

                if first_raw_bytes is None:
                    first_raw_bytes = raw
                latest_raw_bytes = raw
                if live_frame_path is not None:
                    now_live = time.monotonic()
                    if now_live - t_last_live_push >= 0.08:
                        t_last_live_push = now_live
                        with live_slot_lock:
                            live_slot_buf["raw"] = raw
                        live_slot_event.set()

                jitter_us = int(start_us - sched_us)
                lat_ms = max(0.0, (done_us - start_us) / 1000.0) + rx_ms
                latencies_ms.append(lat_ms)
                jitters_ms.append(abs(jitter_us) / 1000.0)
                pacing_dropped += drop_b

                is_dup = bool(args.dedup_exact and last_raw_bytes is not None and raw == last_raw_bytes and last_entity_id >= 0)
                if is_dup:
                    eid = last_entity_id
                    duplicate_count += 1
                    rec_flag = 1
                else:
                    if len(inflight) >= max_inflight:
                        drain_ready(block_all=False)
                    eid = next_entity_id
                    next_entity_id += 1
                    last_entity_id = eid
                    last_raw_bytes = raw
                    log_time_ns = start_epoch_ns + max(0, start_us) * 1000
                    inflight[eid] = pool.submit(
                        _encode_png_task, eid, log_time_ns, raw, w, h, max(0, min(9, args.png_compression))
                    )
                    rec_flag = 0

                with mark_lock:
                    do_mark = mark_state["pending"]
                    mark_state["pending"] = False
                    marked_count = mark_state["count"]

                timeline.scheduled_us.append(sched_us)
                timeline.capture_start_us.append(start_us)
                timeline.capture_done_us.append(done_us)
                timeline.jitter_us.append(jitter_us)
                timeline.ref_frame.append(eid)
                timeline.manual_flags.append(1 if do_mark else 0)
                timeline.dropped_before.append(drop_b)
                timeline.record_flags.append(rec_flag)
                drain_ready(block_all=False)
            else:
                raise RuntimeError(f"异常流标识: {tag!r}")

            now_m = time.monotonic()
            if now_m - t_last_emit >= 0.25:
                t_last_emit = now_m
                el = max(1e-6, now_m - t_rec_start)
                ticks = len(timeline.ref_frame)
                size_mb = (mcap_path.stat().st_size / (1024 * 1024)) if mcap_path.exists() else 0.0
                _emit({
                    "event": "status",
                    "sampleId": sample_id,
                    "elapsedSec": round(el, 2),
                    "durationSec": float(args.duration),
                    "ticks": ticks,
                    "uniquePng": next_entity_id,
                    "duplicateCount": duplicate_count,
                    "duplicateRate": round(duplicate_count / ticks, 4) if ticks else 0.0,
                    "actualFps": round(ticks / el, 2),
                    "targetFps": float(args.fps),
                    "droppedSlots": pacing_dropped,
                    "sizeMb": round(size_mb, 2),
                    "latP50Ms": round(_percentile(latencies_ms[-60:], 50.0), 2),
                    "markedCount": marked_count,
                })

        try:
            sock.close()
        except OSError:
            pass
        sock = None

        elapsed_s = max(1e-6, time.monotonic() - t_rec_start)
        drain_ready(block_all=True)
        pool.shutdown(wait=True)

        frame_count = len(timeline.ref_frame)
        if frame_count == 0:
            raise RuntimeError("未采集到任何帧")

        timeline.frame_count = frame_count
        duration_ns = int(round(elapsed_s * 1_000_000_000))
        actual_fps = frame_count / elapsed_s
        dup_rate = duplicate_count / frame_count
        total_slots = frame_count + pacing_dropped
        miss_rate = (pacing_dropped / total_slots) if total_slots > 0 else 0.0

        meta = pb.SampleMetadata()
        meta.schema_version = 2
        meta.sample_id = sample_id
        meta.source = recorder_source
        meta.capture_mode = "session"
        meta.server = args.server
        meta.language = args.language
        meta.emulator = args.emulator
        meta.screenshot_method = "android_surface_raw"
        meta.is_lossy = False
        meta.width = 1280
        meta.height = 720
        meta.target_fps = float(args.fps)
        meta.actual_fps = float(actual_fps)
        meta.frame_count = frame_count
        meta.unique_png_count = next_entity_id
        meta.duplicate_count = duplicate_count
        meta.duplicate_rate = float(dup_rate)
        meta.pacing_dropped_slots = pacing_dropped
        meta.deadline_miss_rate = float(miss_rate)
        meta.writer_dropped_count = writer_dropped
        meta.capture_latency_p50_ms = _percentile(latencies_ms, 50.0)
        meta.capture_latency_p95_ms = _percentile(latencies_ms, 95.0)
        meta.jitter_p95_ms = _percentile(jitters_ms, 95.0)
        meta.dedup_exact = bool(args.dedup_exact)
        meta.resolution_changed = False
        meta.recovered = False
        meta.battle_type = args.battle_type
        meta.slot_count = int(args.slot_count)
        meta.max_cost = float(args.max_cost)
        meta.boss = args.boss
        meta.graphics_quality = args.quality
        meta.graphics_bloom = bool(args.bloom)
        meta.game_fps = int(args.game_fps)
        for st in _split_csv(args.formation):
            meta.formation.append(st)
        for tg in _split_csv(args.tags):
            meta.scene_tags.append(tg)
        meta.created_at = now_utc.strftime("%Y-%m-%dT%H:%M:%SZ")
        meta.collector_commit = "baas_capture_v0.7"
        meta.mcap_filename = mcap_path.name
        meta.start_epoch_ns = start_epoch_ns
        meta.duration_ns = duration_ns

        writer.seal(meta, timeline)

        entry = pb.DatasetSampleEntry()
        entry.sample_id = sample_id
        entry.relative_path = f"samples/{sample_id}"
        entry.mcap_filename = mcap_path.name
        entry.storage_format = "mcap"
        entry.capture_mode = "session"
        entry.server = args.server
        entry.language = args.language
        entry.screenshot_method = "android_surface_raw"
        entry.width = 1280
        entry.height = 720
        entry.target_fps = float(args.fps)
        entry.frame_count = frame_count
        entry.unique_png_count = next_entity_id
        for tg in _split_csv(args.tags):
            entry.scene_tags.append(tg)
        entry.recovered = False
        entry.has_labels_pb = False
        upsert_dataset_index_pb_atomic(dataset_root, entry)

        first_preview = ""
        last_preview = ""
        if args.preview_dir:
            pdir = Path(args.preview_dir)
            first_preview = _save_preview_thumb(first_raw_bytes, 1280, 720, pdir / "first.png")
            last_preview = _save_preview_thumb(latest_raw_bytes, 1280, 720, pdir / "last.png")

        size_mb = mcap_path.stat().st_size / (1024 * 1024)
        with mark_lock:
            marked_count = mark_state["count"]

        _emit({
            "event": "done",
            "sampleId": sample_id,
            "mcapPath": str(mcap_path),
            "sampleDir": str(sample_dir),
            "elapsedSec": round(elapsed_s, 2),
            "ticks": frame_count,
            "uniquePng": next_entity_id,
            "duplicateCount": duplicate_count,
            "duplicateRate": round(dup_rate, 4),
            "actualFps": round(actual_fps, 2),
            "targetFps": float(args.fps),
            "droppedSlots": pacing_dropped,
            "sizeMb": round(size_mb, 2),
            "latP50Ms": round(meta.capture_latency_p50_ms, 2),
            "latP95Ms": round(meta.capture_latency_p95_ms, 2),
            "jitterP95Ms": round(meta.jitter_p95_ms, 3),
            "markedCount": marked_count,
            "firstPreviewPath": first_preview,
            "lastPreviewPath": last_preview,
            "recordedAt": meta.created_at,
        })
        return 0
    except Exception as exc:
        _emit({"event": "error", "message": str(exc)})
        return 1
    finally:
        if args.live_frame_path:
            try:
                live_slot_stop.set()
                live_slot_event.set()
                if live_writer_thread is not None and live_writer_thread.is_alive():
                    live_writer_thread.join(timeout=1.0)
            except Exception:
                pass
            for _p in (Path(args.live_frame_path), Path(str(args.live_frame_path) + ".tmp")):
                try:
                    if _p.exists():
                        _p.unlink()
                except OSError:
                    pass
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass
        try:
            srv_proc.terminate()
            srv_proc.wait(timeout=2)
        except Exception:
            try:
                srv_proc.kill()
            except Exception:
                pass
        subprocess.run(
            [adb, "-s", serial, "shell", "pkill -f RawFrameServer"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            **_SUBPROCESS_KWARGS,
        )
        subprocess.run(
            [adb, "-s", serial, "forward", "--remove", f"tcp:{port}"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            **_SUBPROCESS_KWARGS,
        )


if __name__ == "__main__":
    raise SystemExit(main())
