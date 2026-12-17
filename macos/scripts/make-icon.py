#!/usr/bin/env python3
"""Generate crisp macOS AppIcon.icns for BAAS Capture (Precision Darkroom Studio emblem)."""

import math
import os
import shutil
import subprocess
import tempfile

import cv2
import numpy as np


def render_icon_2048():
    size = 2048
    img = np.zeros((size, size, 4), dtype=np.uint8)

    # Rounded squircle mask inside standard macOS 10% icon margin
    pad = 180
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
    top_bgr = np.array([48, 36, 28], dtype=np.float32)      # #1C2430
    bot_bgr = np.array([28, 21, 17], dtype=np.float32)      # #11151C
    grad = (top_bgr * (1.0 - yy[..., None]) + bot_bgr * yy[..., None]).astype(np.uint8)
    img[:, :, :3] = np.broadcast_to(grad, (size, size, 3))
    img[:, :, 3] = mask

    # Subtle inner border ring
    cx, cy = size // 2, size // 2
    cyan = (250, 185, 18, 255)       # #12B9FA in BGRA
    cyan_soft = (248, 215, 95, 255)
    white = (242, 245, 248, 255)

    # Corner viewfinder brackets (representing lossless 1280x720 ROI crop)
    bx1, by1, bx2, by2 = 470, 560, size - 470, size - 560
    arm = 170
    thick = 46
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
    cv2.circle(img, (cx, cy), 275, cyan, 46, cv2.LINE_AA)
    cv2.circle(img, (cx, cy), 120, cyan_soft, -1, cv2.LINE_AA)
    cv2.circle(img, (cx, cy), 56, (28, 22, 18, 255), -1, cv2.LINE_AA)

    # Subtle aperture ticks at 60-degree intervals
    for deg in range(0, 360, 60):
        rad = math.radians(deg)
        x1 = int(cx + math.cos(rad) * 185)
        y1 = int(cy + math.sin(rad) * 185)
        x2 = int(cx + math.cos(rad) * 245)
        y2 = int(cy + math.sin(rad) * 245)
        cv2.line(img, (x1, y1), (x2, y2), cyan_soft, 22, cv2.LINE_AA)

    return cv2.resize(img, (1024, 1024), interpolation=cv2.INTER_AREA)


def main():
    script_dir = os.path.dirname(os.path.abspath(__file__))
    out_icns = os.path.abspath(os.path.join(script_dir, "..", "Resources", "AppIcon.icns"))
    os.makedirs(os.path.dirname(out_icns), exist_ok=True)

    base = render_icon_2048()
    tmp = tempfile.mkdtemp(prefix="baas_icon_")
    try:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.makedirs(iconset)
        sizes = [
            (16, "icon_16x16.png"),
            (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"),
            (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"),
            (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"),
            (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"),
            (1024, "icon_512x512@2x.png"),
        ]
        for px, name in sizes:
            resized = cv2.resize(base, (px, px), interpolation=cv2.INTER_AREA)
            cv2.imwrite(os.path.join(iconset, name), resized)
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out_icns], check=True)
        print("Generated:", out_icns)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
