"""Pure-Python ROS 2 MCAP v0 + Protobuf3 writer 100% compatible with BAAS_Cpp.

Outputs the exact on-disk layout expected by `BAAS_Cpp/apps/tools/battle_recorder/python`:
  <dataset_root>/
    dataset_index.pb
    samples/<sample_id>/
      <sample_id>_0.mcap    (uncompressed 8 MiB chunks, CDR1 CompressedImage + Protobuf attachments)
      metadata.yaml         (ROS 2 rosbag2 v5 metadata + baas.* custom_data)

Every entity's exact raw PNG byte offset inside the `.mcap` is recorded into
`TimelineIndex.entity_mcap_png_offset` / `entity_mcap_png_length` for O(1) mmap reads.
"""

from __future__ import annotations

import os
import struct
import sys
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Tuple

_THIS_DIR = Path(__file__).resolve().parent
if str(_THIS_DIR) not in sys.path:
    sys.path.insert(0, str(_THIS_DIR))

import baas_battle_recording_pb2 as pb  # noqa: E402

MCAP_MAGIC = b"\x89MCAP0\r\n"

OP_HEADER = 0x01
OP_FOOTER = 0x02
OP_SCHEMA = 0x03
OP_CHANNEL = 0x04
OP_MESSAGE = 0x05
OP_CHUNK = 0x06
OP_MESSAGE_INDEX = 0x07
OP_CHUNK_INDEX = 0x08
OP_ATTACHMENT = 0x09
OP_ATTACHMENT_INDEX = 0x0A
OP_STATISTICS = 0x0B
OP_DATA_END = 0x0F
OP_SUMMARY_OFFSET = 0x0E

IMAGE_TOPIC = "/baas/frame/compressed"
ROS2_COMPRESSED_IMAGE_SCHEMA = (
    "std_msgs/Header header\n"
    "string format\n"
    "uint8[] data\n"
    "================================================================================\n"
    "MSG: std_msgs/Header\n"
    "builtin_interfaces/Time stamp\n"
    "string frame_id\n"
    "================================================================================\n"
    "MSG: builtin_interfaces/Time\n"
    "int32 sec\n"
    "uint32 nanosec\n"
)


def _pack_str(s: str) -> bytes:
    b = s.encode("utf-8")
    return struct.pack("<I", len(b)) + b


def _pack_bytes(b: bytes) -> bytes:
    return struct.pack("<I", len(b)) + b


def _pack_map(m: Dict[str, str]) -> bytes:
    body = b"".join(_pack_str(k) + _pack_str(v) for k, v in m.items())
    return struct.pack("<I", len(body)) + body


def _pack_record(opcode: int, body: bytes) -> bytes:
    return struct.pack("<BQ", opcode, len(body)) + body


def encode_ros2_cdr_compressed_image(
    stamp_sec: int,
    stamp_nanosec: int,
    frame_id: str,
    fmt: str,
    png_bytes: bytes,
) -> Tuple[bytes, int]:
    """Encode sensor_msgs/msg/CompressedImage in OMG CDR1 Little-Endian (matching Ros2CdrEncoder.cpp)."""
    out = bytearray(b"\x00\x01\x00\x00")

    def align4() -> None:
        rem = (len(out) - 4) & 3
        if rem:
            out.extend(b"\x00" * (4 - rem))

    def append_cdr_str(val: str) -> None:
        align4()
        b = val.encode("utf-8")
        out.extend(struct.pack("<I", len(b) + 1))
        out.extend(b)
        out.append(0)

    out.extend(struct.pack("<iI", int(stamp_sec), int(stamp_nanosec)))
    append_cdr_str(frame_id)
    append_cdr_str(fmt)
    align4()
    out.extend(struct.pack("<I", len(png_bytes)))
    png_offset_in_cdr = len(out)
    out.extend(png_bytes)
    return bytes(out), png_offset_in_cdr


@dataclass
class EntityLocation:
    entity_id: int
    png_offset: int
    png_length: int
    log_time_ns: int
    width: int
    height: int


@dataclass
class _ChunkIndexEntry:
    message_start_time: int
    message_end_time: int
    chunk_start_offset: int
    chunk_length: int
    message_index_offsets: Dict[int, int]
    message_index_length: int
    compression: str
    compressed_size: int
    uncompressed_size: int


@dataclass
class _AttachmentIndexEntry:
    offset: int
    length: int
    log_time: int
    create_time: int
    data_size: int
    name: str
    media_type: str


class BaasMcapRos2Writer:
    """Standard MCAP v0 writer with uncompressed 8 MiB chunks and exact PNG byte offsets."""

    def __init__(
        self,
        mcap_path: Path,
        metadata_yaml_path: Optional[Path] = None,
        chunk_size_bytes: int = 8 * 1024 * 1024,
        frame_id: str = "baas_screen",
        library: str = "baas_mac_recorder",
    ) -> None:
        self.mcap_path = Path(mcap_path)
        self.metadata_yaml_path = Path(metadata_yaml_path) if metadata_yaml_path else None
        self.chunk_size_bytes = max(512 * 1024, int(chunk_size_bytes))
        self.frame_id = frame_id
        self.library = library

        self.mcap_path.parent.mkdir(parents=True, exist_ok=True)
        self._fp = self.mcap_path.open("wb")
        self._pos = 0
        self._data_crc = 0

        self._schema_id = 1
        self._channel_id = 1
        self._schema_rec = _pack_record(
            OP_SCHEMA,
            struct.pack("<H", self._schema_id)
            + _pack_str("sensor_msgs/msg/CompressedImage")
            + _pack_str("ros2msg")
            + _pack_bytes(ROS2_COMPRESSED_IMAGE_SCHEMA.encode("utf-8")),
        )
        self._channel_rec = _pack_record(
            OP_CHANNEL,
            struct.pack("<HH", self._channel_id, self._schema_id)
            + _pack_str(IMAGE_TOPIC)
            + _pack_str("cdr")
            + _pack_map({"offered_qos_profiles": ""}),
        )

        # Write magic + Header
        self._write_data(MCAP_MAGIC)
        self._write_data(_pack_record(OP_HEADER, _pack_str("ros2") + _pack_str(self.library)))

        self._chunk_buf = bytearray()
        self._chunk_msgs: List[Tuple[int, int, int, int, int, int, int]] = []
        # (entity_id, msg_rel_offset_in_chunk, png_offset_in_cdr, png_length, log_time_ns, width, height)
        self._chunk_indices: List[_ChunkIndexEntry] = []
        self._attachment_indices: List[_AttachmentIndexEntry] = []
        self.entity_locations: Dict[int, EntityLocation] = {}

        self._msg_count = 0
        self._msg_start_ns = 0
        self._msg_end_ns = 0
        self._chunk_has_schema = False
        self._closed = False

    def _write_raw(self, data: bytes) -> int:
        off = self._pos
        self._fp.write(data)
        self._pos += len(data)
        return off

    def _write_data(self, data: bytes) -> int:
        self._data_crc = zlib.crc32(data, self._data_crc) & 0xFFFFFFFF
        return self._write_raw(data)

    def write_entity_png(
        self,
        entity_id: int,
        log_time_ns: int,
        width: int,
        height: int,
        png_bytes: bytes,
    ) -> None:
        if self._closed:
            raise RuntimeError("Writer already sealed/closed.")
        stamp_sec = int(log_time_ns // 1_000_000_000)
        stamp_nsec = int(log_time_ns % 1_000_000_000)
        cdr, png_off_in_cdr = encode_ros2_cdr_compressed_image(
            stamp_sec, stamp_nsec, self.frame_id, "png", png_bytes
        )

        if not self._chunk_has_schema:
            self._chunk_buf.extend(self._schema_rec)
            self._chunk_buf.extend(self._channel_rec)
            self._chunk_has_schema = True

        # Message record: op(1) + len(8) + channel_id(2) + seq(4) + log_time(8) + publish_time(8) + data
        # Total header before `data` = 1 + 8 + 22 = 31 bytes.
        msg_body = struct.pack("<HIQQ", self._channel_id, entity_id, log_time_ns, log_time_ns) + cdr
        msg_rec = _pack_record(OP_MESSAGE, msg_body)

        if self._chunk_msgs and (len(self._chunk_buf) + len(msg_rec) > self.chunk_size_bytes):
            self._flush_chunk()
            self._chunk_buf.extend(self._schema_rec)
            self._chunk_buf.extend(self._channel_rec)
            self._chunk_has_schema = True

        msg_rel_off = len(self._chunk_buf)
        self._chunk_buf.extend(msg_rec)
        self._chunk_msgs.append(
            (entity_id, msg_rel_off, png_off_in_cdr, len(png_bytes), log_time_ns, width, height)
        )

        self._msg_count += 1
        if self._msg_count == 1 or log_time_ns < self._msg_start_ns:
            self._msg_start_ns = log_time_ns
        if log_time_ns > self._msg_end_ns:
            self._msg_end_ns = log_time_ns

    def _flush_chunk(self) -> None:
        if not self._chunk_msgs:
            return
        records_bytes = bytes(self._chunk_buf)
        uncompressed_size = len(records_bytes)
        uncompressed_crc = zlib.crc32(records_bytes) & 0xFFFFFFFF
        start_time = min(m[4] for m in self._chunk_msgs)
        end_time = max(m[4] for m in self._chunk_msgs)

        comp_str = _pack_str("")  # Compression::None
        chunk_prefix = (
            struct.pack("<QQQI", start_time, end_time, uncompressed_size, uncompressed_crc)
            + comp_str
            + struct.pack("<Q", uncompressed_size)
        )
        chunk_body_len = len(chunk_prefix) + uncompressed_size
        chunk_start_offset = self._pos
        chunk_header = struct.pack("<BQ", OP_CHUNK, chunk_body_len) + chunk_prefix
        self._write_data(chunk_header)
        records_file_offset = self._pos
        self._write_data(records_bytes)
        chunk_length = self._pos - chunk_start_offset

        # Record exact PNG offsets inside uncompressed chunk!
        msg_index_pairs = bytearray()
        for eid, msg_rel_off, png_off_in_cdr, png_len, log_ns, w, h in self._chunk_msgs:
            # 31 = 9B record header + 22B Message fixed fields before CDR data
            png_abs_offset = records_file_offset + msg_rel_off + 31 + png_off_in_cdr
            self.entity_locations[eid] = EntityLocation(
                entity_id=eid,
                png_offset=png_abs_offset,
                png_length=png_len,
                log_time_ns=log_ns,
                width=w,
                height=h,
            )
            msg_index_pairs.extend(struct.pack("<QQ", log_ns, msg_rel_off))

        # Write MessageIndex for image channel right after Chunk
        msg_index_offset = self._pos
        mi_body = struct.pack("<HI", self._channel_id, len(msg_index_pairs)) + bytes(msg_index_pairs)
        mi_rec = _pack_record(OP_MESSAGE_INDEX, mi_body)
        self._write_data(mi_rec)

        self._chunk_indices.append(
            _ChunkIndexEntry(
                message_start_time=start_time,
                message_end_time=end_time,
                chunk_start_offset=chunk_start_offset,
                chunk_length=chunk_length,
                message_index_offsets={self._channel_id: msg_index_offset},
                message_index_length=len(mi_rec),
                compression="",
                compressed_size=uncompressed_size,
                uncompressed_size=uncompressed_size,
            )
        )

        self._chunk_buf.clear()
        self._chunk_msgs.clear()
        self._chunk_has_schema = False

    def _write_attachment(self, name: str, media_type: str, data: bytes, log_time_ns: int) -> None:
        # Attachment body: log_time(8) + create_time(8) + name + media_type + data_size(8) + data + crc(4)
        body_no_crc = (
            struct.pack("<QQ", log_time_ns, log_time_ns)
            + _pack_str(name)
            + _pack_str(media_type)
            + struct.pack("<Q", len(data))
            + data
        )
        att_crc = zlib.crc32(body_no_crc) & 0xFFFFFFFF
        rec = _pack_record(OP_ATTACHMENT, body_no_crc + struct.pack("<I", att_crc))
        off = self._write_data(rec)
        self._attachment_indices.append(
            _AttachmentIndexEntry(
                offset=off,
                length=len(rec),
                log_time=log_time_ns,
                create_time=log_time_ns,
                data_size=len(data),
                name=name,
                media_type=media_type,
            )
        )

    def seal(self, sample_meta: pb.SampleMetadata, timeline_index: pb.TimelineIndex) -> None:
        if self._closed:
            return
        self._flush_chunk()

        # Populate TimelineIndex O(1) entity lookup columns
        entity_count = len(self.entity_locations)
        timeline_index.entity_count = entity_count
        del timeline_index.entity_mcap_png_offset[:]
        del timeline_index.entity_mcap_png_length[:]
        del timeline_index.entity_log_time_ns[:]
        del timeline_index.entity_width[:]
        del timeline_index.entity_height[:]
        for eid in range(entity_count):
            loc = self.entity_locations[eid]
            timeline_index.entity_mcap_png_offset.append(loc.png_offset)
            timeline_index.entity_mcap_png_length.append(loc.png_length)
            timeline_index.entity_log_time_ns.append(loc.log_time_ns)
            timeline_index.entity_width.append(loc.width)
            timeline_index.entity_height.append(loc.height)

        att_time = max(0, int(sample_meta.start_epoch_ns))
        self._write_attachment("baas/sample_meta.pb", "application/x-protobuf", sample_meta.SerializeToString(), att_time)
        self._write_attachment("baas/timeline_index.pb", "application/x-protobuf", timeline_index.SerializeToString(), att_time)

        # DataEnd (CRC covers all bytes from file start up to DataEnd record start)
        data_crc = self._data_crc
        self._write_raw(_pack_record(OP_DATA_END, struct.pack("<I", data_crc)))

        # Summary section
        summary_start = self._pos
        summary_buf = bytearray()
        summary_groups: List[Tuple[int, int, int]] = []

        def emit_group(opcode: int, records: List[bytes]) -> None:
            if not records:
                return
            g_start = summary_start + len(summary_buf)
            for r in records:
                summary_buf.extend(r)
            g_len = (summary_start + len(summary_buf)) - g_start
            summary_groups.append((opcode, g_start, g_len))

        emit_group(OP_SCHEMA, [self._schema_rec])
        emit_group(OP_CHANNEL, [self._channel_rec])

        # ChunkIndex records
        ci_recs: List[bytes] = []
        for ci in self._chunk_indices:
            mio = b"".join(struct.pack("<HQ", cid, off) for cid, off in ci.message_index_offsets.items())
            body = (
                struct.pack("<QQQQ", ci.message_start_time, ci.message_end_time, ci.chunk_start_offset, ci.chunk_length)
                + struct.pack("<I", len(mio))
                + mio
                + struct.pack("<Q", ci.message_index_length)
                + _pack_str(ci.compression)
                + struct.pack("<QQ", ci.compressed_size, ci.uncompressed_size)
            )
            ci_recs.append(_pack_record(OP_CHUNK_INDEX, body))
        emit_group(OP_CHUNK_INDEX, ci_recs)

        # AttachmentIndex records
        ai_recs: List[bytes] = []
        for ai in self._attachment_indices:
            body = (
                struct.pack("<QQQQQ", ai.offset, ai.length, ai.log_time, ai.create_time, ai.data_size)
                + _pack_str(ai.name)
                + _pack_str(ai.media_type)
            )
            ai_recs.append(_pack_record(OP_ATTACHMENT_INDEX, body))
        emit_group(OP_ATTACHMENT_INDEX, ai_recs)

        # Statistics record
        chan_counts = struct.pack("<HQ", self._channel_id, self._msg_count)
        stats_body = (
            struct.pack(
                "<QHHIIIQQI",
                self._msg_count,
                1,  # schema_count
                1,  # channel_count
                len(self._attachment_indices),
                0,  # metadata_count
                len(self._chunk_indices),
                self._msg_start_ns,
                self._msg_end_ns,
                len(chan_counts),
            )
            + chan_counts
        )
        emit_group(OP_STATISTICS, [_pack_record(OP_STATISTICS, stats_body)])

        # SummaryOffset section
        summary_offset_start = summary_start + len(summary_buf)
        for g_op, g_start, g_len in summary_groups:
            summary_buf.extend(_pack_record(OP_SUMMARY_OFFSET, struct.pack("<BQQ", g_op, g_start, g_len)))

        # Write Summary + SummaryOffsets
        self._write_raw(bytes(summary_buf))

        # Footer CRC covers Summary + SummaryOffsets + Footer prefix (op + len + summary_start + summary_offset_start)
        footer_prefix = struct.pack("<BQQQ", OP_FOOTER, 20, summary_start, summary_offset_start)
        summary_crc = zlib.crc32(footer_prefix, zlib.crc32(summary_buf)) & 0xFFFFFFFF
        self._write_raw(footer_prefix + struct.pack("<I", summary_crc))
        self._write_raw(MCAP_MAGIC)

        self._fp.flush()
        self._fp.close()
        self._closed = True

        # Write ROS 2 metadata.yaml matching McapDatasetTools.cpp
        if self.metadata_yaml_path is not None:
            start_ns = self._msg_start_ns if self._msg_count > 0 else int(sample_meta.start_epoch_ns)
            dur_ns = (self._msg_end_ns - self._msg_start_ns) if (self._msg_count > 0 and self._msg_end_ns >= self._msg_start_ns) else int(sample_meta.duration_ns)
            write_ros2_metadata_yaml_atomic(
                self.metadata_yaml_path,
                sample_meta,
                self.mcap_path.name,
                self._msg_count,
                start_ns,
                dur_ns,
            )


def _yaml_quote(raw: str) -> str:
    esc = raw.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t")
    return f'"{esc}"'


def _write_atomic(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(str(path) + ".tmp")
    with tmp.open("wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)


def write_ros2_metadata_yaml_atomic(
    yaml_path: Path,
    sample_meta: pb.SampleMetadata,
    mcap_filename: str,
    message_count: int,
    start_time_ns: int,
    duration_ns: int,
) -> None:
    safe_start = max(0, int(start_time_ns))
    safe_dur = max(0, int(duration_ns))
    text = (
        "rosbag2_bagfile_information:\n"
        "  version: 5\n"
        "  storage_identifier: mcap\n"
        "  duration:\n"
        f"    nanoseconds: {safe_dur}\n"
        "  starting_time:\n"
        f"    nanoseconds_since_epoch: {safe_start}\n"
        f"  message_count: {message_count}\n"
        "  topics_with_message_count:\n"
        "    - topic_metadata:\n"
        f"        name: {IMAGE_TOPIC}\n"
        "        type: sensor_msgs/msg/CompressedImage\n"
        "        serialization_format: cdr\n"
        '        offered_qos_profiles: ""\n'
        f"      message_count: {message_count}\n"
        '  compression_format: ""\n'
        '  compression_mode: ""\n'
        "  relative_file_paths:\n"
        f"    - {_yaml_quote(mcap_filename)}\n"
        "  files:\n"
        f"    - path: {_yaml_quote(mcap_filename)}\n"
        "      starting_time:\n"
        f"        nanoseconds_since_epoch: {safe_start}\n"
        "      duration:\n"
        f"        nanoseconds: {safe_dur}\n"
        f"      message_count: {message_count}\n"
        "  custom_data:\n"
        f"    baas.schema_version: {_yaml_quote(str(sample_meta.schema_version))}\n"
        f"    baas.sample_id: {_yaml_quote(sample_meta.sample_id)}\n"
        f"    baas.capture_mode: {_yaml_quote(sample_meta.capture_mode)}\n"
        f"    baas.server: {_yaml_quote(sample_meta.server)}\n"
        f"    baas.language: {_yaml_quote(sample_meta.language)}\n"
        f"    baas.screenshot_method: {_yaml_quote(sample_meta.screenshot_method)}\n"
        f"    baas.resolution: {_yaml_quote(f'{sample_meta.width}x{sample_meta.height}')}\n"
        f"    baas.boss: {_yaml_quote(sample_meta.boss)}\n"
        f"    baas.battle_type: {_yaml_quote(sample_meta.battle_type)}\n"
        f"    baas.slot_count: {_yaml_quote(str(sample_meta.slot_count))}\n"
        f"    baas.target_fps: {_yaml_quote(f'{sample_meta.target_fps:.2f}')}\n"
        f"    baas.actual_fps: {_yaml_quote(f'{sample_meta.actual_fps:.3f}')}\n"
        f"    baas.frame_count: {_yaml_quote(str(sample_meta.frame_count))}\n"
        f"    baas.unique_png_count: {_yaml_quote(str(sample_meta.unique_png_count))}\n"
        f"    baas.capture_p50_ms: {_yaml_quote(f'{sample_meta.capture_latency_p50_ms:.3f}')}\n"
        f"    baas.capture_p95_ms: {_yaml_quote(f'{sample_meta.capture_latency_p95_ms:.3f}')}\n"
        f"    baas.jitter_p95_ms: {_yaml_quote(f'{sample_meta.jitter_p95_ms:.3f}')}\n"
        f"    baas.formation: {_yaml_quote(','.join(sample_meta.formation))}\n"
        f"    baas.scene_tags: {_yaml_quote(','.join(sample_meta.scene_tags))}\n"
        f"    baas.created_at: {_yaml_quote(sample_meta.created_at)}\n"
    )
    _write_atomic(yaml_path, text.encode("utf-8"))


def upsert_dataset_index_pb_atomic(dataset_root: Path, entry: pb.DatasetSampleEntry) -> None:
    index_path = dataset_root / "dataset_index.pb"
    entries: Dict[str, pb.DatasetSampleEntry] = {}
    if index_path.is_file():
        existing = pb.DatasetIndex()
        existing.ParseFromString(index_path.read_bytes())
        for item in existing.samples:
            if item.sample_id:
                entries[item.sample_id] = item
    if entry.sample_id:
        entries[entry.sample_id] = entry

    updated = pb.DatasetIndex()
    updated.schema_version = 2
    total_frames = 0
    for sid in sorted(entries.keys()):
        item = entries[sid]
        updated.samples.add().CopyFrom(item)
        total_frames += int(item.frame_count)
    updated.total_samples = len(entries)
    updated.total_frames = total_frames
    _write_atomic(index_path, updated.SerializeToString())


def remove_dataset_index_entry_atomic(dataset_root: Path, sample_id: str) -> bool:
    index_path = dataset_root / "dataset_index.pb"
    if not index_path.is_file() or not sample_id:
        return False
    existing = pb.DatasetIndex()
    existing.ParseFromString(index_path.read_bytes())
    kept = [item for item in existing.samples if item.sample_id and item.sample_id != sample_id]
    if len(kept) == len(existing.samples):
        return False
    updated = pb.DatasetIndex()
    updated.schema_version = 2
    total_frames = 0
    for item in sorted(kept, key=lambda x: x.sample_id):
        updated.samples.add().CopyFrom(item)
        total_frames += int(item.frame_count)
    updated.total_samples = len(kept)
    updated.total_frames = total_frames
    _write_atomic(index_path, updated.SerializeToString())
    return True
