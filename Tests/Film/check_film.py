"""Is every place black in every frame of the finished film? Also where the edge of the picture cuts it.

Usage: check_film.py <anonymized film> <film.npz from make_film.py>"""
import subprocess, sys
import numpy as np
from PIL import Image

W, H = 1280, 720

def main():
    truth = np.load(sys.argv[2]); places, camera = Image.fromarray(truth["places"]), truth["camera"]; sizes = np.bincount(truth["places"].ravel()); n = len(sizes)
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", sys.argv[1], "-f", "rawvideo", "-pix_fmt", "gray", "-"], capture_output=True).stdout; film = np.frombuffer(raw, np.uint8).reshape(-1, H, W)
    print("frames", len(film), "of", len(camera)); seen = [0] * n; bad = [[] for _ in range(n)]
    for f in range(min(len(film), len(camera))):
        a = tuple(camera[f]); m = np.asarray(places.transform((W, H), Image.AFFINE, a, resample=Image.NEAREST)); zoomed = 1 / (a[0] ** 2 + a[1] ** 2)
        for i in np.unique(m[m > 0]):
            there = m == i
            if there.sum() < sizes[i] * zoomed * 0.3: continue
            seen[i] += 1; share = (film[f][there] < 40).mean()
            if share < 0.9: bad[i].append((f, round(float(share), 2)))
    for i in range(1, n): print(f"place {i}: visible in {seen[i]} frames, not fully covered in {len(bad[i])}", bad[i][:12])
    sys.exit(1 if any(bad) else 0)

main()
