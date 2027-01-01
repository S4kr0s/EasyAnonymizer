#!/usr/bin/env python3
"""Looks for eyes that are still visible in the copy of a real film. The faces are found by another detector than the app's (YuNet, from OpenCV's model zoo), in every frame.

Usage: uv run --python 3.12 --with numpy --with pillow --with opencv-python-headless python Tests/Film/check_faces.py <face_detection_yunet.onnx> <film> <copy> [smallest face width in pixels]
Counts a view as open if an eye isn't black in the copy, and writes the worst places as a picture next to it."""
import sys
from pathlib import Path
import cv2, numpy as np
from PIL import Image, ImageDraw

model, film, copy = sys.argv[1:4]; least = float(sys.argv[4]) if len(sys.argv) > 4 else 24
A, B = cv2.VideoCapture(film), cv2.VideoCapture(copy); fps = A.get(cv2.CAP_PROP_FPS); det = None; n = seen = 0; out = []; sizes = {24: [0, 0], 40: [0, 0], 80: [0, 0]}
while True:
    a, f = A.read(); b, g = B.read()
    if not a or not b: break
    h, w = f.shape[:2]
    if det is None: det = cv2.FaceDetectorYN.create(model, "", (w, h), 0.8, 0.3, 500)
    _, faces = det.detect(f)
    for r in faces if faces is not None else []:
        x, y, fw, fh = r[:4]
        if fw < least: continue
        seen += 1; e = max(1, int(fw * .04)); dark = []
        for ex, ey in (r[4:6], r[6:8]):
            x0, y0 = int(max(0, ex - e)), int(max(0, ey - e)); p = g[y0:y0 + 2 * e + 1, x0:x0 + 2 * e + 1]; dark.append(1.0 if p.size == 0 else float((p.max(axis=2) < 40).mean()))
        size = max(k for k in sizes if k <= max(fw, 24)); sizes[size][0] += 1
        if min(dark) < .8:
            sizes[size][1] += 1; c = [int(max(0, v)) for v in (y - fh * .5, y + fh * 1.5, x - fw * .5, x + fw * 1.5)]; out.append((fw, n / fps, r[14], min(dark), *(cv2.cvtColor(i[c[0]:c[1], c[2]:c[3]], cv2.COLOR_BGR2RGB) for i in (f, g))))
    n += 1
print(f"{n} frames, {seen} views of a face at least {least:.0f} pixels wide, {len(out)} with an eye not covered;", ", ".join(f"from {k} px: {v[1]} of {v[0]}" for k, v in sizes.items()))
out.sort(key=lambda o: -o[0])
if out:
    some = out[::max(1, len(out) // 60)][:60]; sheet = Image.new("RGB", (10 * 200, -(-len(some) // 10) * 125)); d = ImageDraw.Draw(sheet)
    for k, o in enumerate(some):
        for j, c in enumerate(o[4:6]): sheet.paste(Image.fromarray(c).resize((98, 105)), (k % 10 * 200 + j * 99, k // 10 * 125))
        d.text((k % 10 * 200 + 2, k // 10 * 125 + 108), f"{o[1]:.2f} s  {o[0]:.0f} px  {o[2]:.2f}", fill="white")
    p = Path(copy).with_suffix(".eyes.png"); sheet.save(p); print("  picture:", p)
sys.exit(1 if out else 0)
