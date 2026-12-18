#!/usr/bin/env python3
"""Generate crisp multi-resolution Windows AppIcon.ico for BAAS Capture (Precision Darkroom Studio emblem)."""

import os
import struct
import sys

import cv2
import numpy as np


def render_icon_2048() -> np.ndarray:
    size = 2048
    img = np.zeros((size, size, 4), dtype=np.uint8)

    # Rounded squircle mask
    pad = 120
    r = 380
    mask = np.zeros((size, size), dtype=np.uint8)
    cv2.rectangle(mask, (pad + r, pad), (size - pad - r, size - pad), 255, -1)
    cv2.rectangle(mask, (pad, pad + r), (size - pad, size - pad - r), 255, -1)
    for cx, cy in [
        (pad + r, pad + r),
        (size - pad - r, pad + r),
        (pad + r, size - pad - r),
        (size - pad - r, size - pad - r),
    ]:
        cv2.circle(mask, (cx, cy), r, 255, -1)

    # Subtle vertical slate gradient background (BGR)
    yy = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None]
    top_bgr = np.array([48, 36, 28], dtype=np.float32)  # #1C2430
    bot_bgr = np.array([28, 21, 17], dtype=np.float32)  # #11151C
    grad = (top_bgr * (1.0 - yy[..., None]) + bot_bgr * yy[..., None]).astype(np.uint8)
    img[:, :, :3] = np.broadcast_to(grad, (size, size, 3))
    img[:, :, 3] = mask

    cx, cy = size // 2, size // 2
    cyan = (250, 185, 18, 255)       # #12B9FA in BGRA
    cyan_soft = (248, 215, 95, 255)
    white = (242, 245, 248, 255)

    # Corner viewfinder brackets
    bx1, by1, bx2, by2 = 430, 520, size - 430, size - 520
    arm = 185
    thick = 52
    corners = [
        ((bx1, by1), (bx1 + arm, by1), (bx1, by1 + arm)),
        ((bx2, by1), (bx2 - arm, by1), (bx2, by1 + arm)),
        ((bx1, by2), (bx1 + arm, by2), (bx1, by2 - arm)),
        ((bx2, by2), (bx2 - arm, by2), (bx2, by2 - arm)),
    ]
    for p0, p1, p2 in corners:
        cv2.line(img, p0, p1, white, thick, cv2.LINE_AA)
        cv2.line(img, p0, p2, white, thick, cv2.LINE_AA)

    # Halo Cyan shutter ring + center dot
    cv2.circle(img, (cx, cy), 295, cyan, 52, cv2.LINE_AA)
    cv2.circle(img, (cx, cy), 128, cyan_soft, -1, cv2.LINE_AA)
    cv2.circle(img, (cx, cy), 60, (28, 22, 18, 255), -1, cv2.LINE_AA)

    # Subtle aperture ticks at 60-degree intervals
    import math
    for deg in range(0, 360, 60):
        rad = math.radians(deg)
        x1 = int(cx + math.cos(rad) * 195)
        y1 = int(cy + math.sin(rad) * 195)
        x2 = int(cx + math.cos(rad) * 260)
        y2 = int(cy + math.sin(rad) * 260)
        cv2.line(img, (x1, y1), (x2, y2), cyan_soft, 26, cv2.LINE_AA)

    return cv2.resize(img, (1024, 1024), interpolation=cv2.INTER_AREA)


def write_ico(base_bgra: np.ndarray, out_path: str, sizes=(16, 24, 32, 48, 64, 128, 256)) -> None:
    """Write standard Windows ICO container embedding PNG-encoded frames (Vista+/Win10/Win11 native)."""
    frames = []
    for px in sizes:
        resized = cv2.resize(base_bgra, (px, px), interpolation=cv2.INTER_AREA)
        ok, buf = cv2.imencode(".png", resized, [cv2.IMWRITE_PNG_COMPRESSION, 9])
        if not ok:
            raise RuntimeError(f"Failed to encode {px}px PNG")
        frames.append((px, buf.tobytes()))

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    header = struct.pack("<HHH", 0, 1, len(frames))
    offset = 6 + 16 * len(frames)
    entries = []
    for px, data in frames:
        w_byte = 0 if px >= 256 else px
        h_byte = 0 if px >= 256 else px
        entries.append(struct.pack("<BBBBHHII", w_byte, h_byte, 0, 0, 1, 32, len(data), offset))
        offset += len(data)

    with open(out_path, "wb") as f:
        f.write(header)
        for e in entries:
            f.write(e)
        for _, data in frames:
            f.write(data)


def main() -> None:
    script_dir = os.path.dirname(os.path.abspath(__file__))
    out_ico = os.path.abspath(
        os.path.join(script_dir, "..", "src", "BAASCapture", "Resources", "AppIcon.ico")
    )
    if len(sys.argv) > 1:
        out_ico = os.path.abspath(sys.argv[1])
    base = render_icon_2048()
    write_ico(base, out_ico)
    print("Generated:", out_ico)


if __name__ == "__main__":
    main()
