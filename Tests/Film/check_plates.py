#!/usr/bin/env python3
"""Looks for number plates that are still readable in the copy of a real film: a plate found in a frame of the original must be black in the same frame of the copy.

Usage: uv run --python 3.12 --with numpy --with pillow --with coremltools python Tests/Film/check_plates.py <film> <copy> [first second] [seconds] [smallest width in pixels]
Writes the worst places as a picture next to the copy. The plates are found by the app's own detector, in smaller parts and in every frame, so look at some frames yourself as well."""
import json, subprocess, sys
from pathlib import Path
import coremltools as ct, numpy as np
from PIL import Image, ImageDraw

film, copy = sys.argv[1:3]; first, seconds, least = (float(x) for x in (sys.argv[3:6] + ["0", "9999", "24"][len(sys.argv) - 3:]))
model = ct.models.CompiledMLModel(str(Path(__file__).resolve().parents[2] / "Resources/PlateDetector.mlmodelc"))
v = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "stream=width,height,avg_frame_rate", "-of", "json", film], capture_output=True).stdout)["streams"][0]
W, H = v["width"], v["height"]; a, b = v["avg_frame_rate"].split("/"); fps = int(a) / int(b)
def reader(p): return subprocess.Popen(["ffmpeg", "-v", "error", "-ss", str(first), "-t", str(seconds), "-i", p, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], stdout=subprocess.PIPE, bufsize=W * H * 3)
def grid(size):
    nx, ny = max(1, -(-W // int(size * .85))), max(1, -(-H // int(size * .85))); w, h = min(size, W), min(size, H)
    return [((W - w) * x // max(1, nx - 1), (H - h) * y // max(1, ny - 1), w, h) for y in range(ny) for x in range(nx)]
parts = [(0, 0, W, H)] + grid(640)
def plates(im):
    out = []
    for x0, y0, w, h in parts:
        s = 640 / max(w, h); dw, dh = round(w * s), round(h * s); ox, oy = (640 - dw) // 2, (640 - dh) // 2; c = Image.new("RGB", (640, 640), (114,) * 3); c.paste(im.crop((x0, y0, x0 + w, y0 + h)).resize((dw, dh), Image.BICUBIC), (ox, oy))
        r = np.asarray(model.predict({"image": c})["boxes"]).reshape(5, -1)
        for cx, cy, bw, bh, p in r[:, r[4] > .5].T:
            q = ((cx - bw / 2 - ox) / s + x0, (cy - bh / 2 - oy) / s + y0, bw / s, bh / s, p)
            if all(min(q[0] + q[2], o[0] + o[2]) - max(q[0], o[0]) < .5 * min(q[2], o[2]) or min(q[1] + q[3], o[1] + o[3]) - max(q[1], o[1]) < .5 * min(q[3], o[3]) for o in out): out.append(q)
    return out
A, B = reader(film), reader(copy); n = seen = 0; open_ = []
while True:
    f, g = A.stdout.read(W * H * 3), B.stdout.read(W * H * 3)
    if len(f) < W * H * 3 or len(g) < W * H * 3: break
    f, g = (np.frombuffer(x, np.uint8).reshape(H, W, 3) for x in (f, g)); im = Image.fromarray(f)
    for x, y, w, h, p in plates(im):
        if w < least or not 1.2 < w / h < 8: continue
        seen += 1; x1, y1, x2, y2 = (int(max(0, k)) for k in (x + w * .1, y + h * .15, x + w * .9, y + h * .85)); there = g[y1:y2 + 1, x1:x2 + 1].max(axis=2)
        black = (there < 40).mean() if (f[y1:y2 + 1, x1:x2 + 1].max(axis=2) >= 40).mean() > .5 else 1
        if black < .9: open_.append((w, n / fps + first, x, y, h, p, black, im.crop((int(x - w), int(y - w * .7), int(x + 2 * w), int(y + h + w * .7))), Image.fromarray(g).crop((int(x - w), int(y - w * .7), int(x + 2 * w), int(y + h + w * .7)))))
    n += 1
print(f"{n} frames, {seen} views of a plate at least {least:.0f} pixels wide, {len(open_)} of them not covered")
open_.sort(key=lambda o: -o[0])
for w, t, x, y, h, p, c, *_ in open_[:40]: print(f"  {t:6.2f} s  {w:4.0f} px wide at {x:.0f},{y:.0f}  sure {p:.2f}  covered {100 * c:.0f} %")
if open_:
    sheet = Image.new("RGB", (6 * 330, -(-min(len(open_), 48) // 6) * 130)); d = ImageDraw.Draw(sheet)
    for k, o in enumerate(open_[::max(1, len(open_) // 48)][:48]):
        px, py = k % 6 * 330, k // 6 * 130
        for j, c in enumerate(o[7:9]): sheet.paste(c.resize((160, 105)), (px + j * 162, py))
        d.text((px + 2, py + 108), f"{o[1]:.2f} s  {o[0]:.0f} px  {o[5]:.2f}", fill="white")
    out = Path(copy).with_suffix(".open.png"); sheet.save(out); print("  picture:", out)
sys.exit(1 if open_ else 0)
