"""Makes a film of a photo with a moving camera, and writes down where the covered places should be.

Usage: make_film.py <photo> <its anonymized copy> <film> <seconds> [height of the camera's path, 0 top to 1 bottom]"""
import math, subprocess, sys
import numpy as np
from PIL import Image, ImageChops
from scipy import ndimage

W, H, FPS = 1280, 720, 30

def main():
    photo, covered, film, seconds = *sys.argv[1:4], float(sys.argv[4]); height = float(sys.argv[5]) if len(sys.argv) > 5 else 0.5
    image, copy = Image.open(photo).convert("RGB"), Image.open(covered).convert("RGB")
    black = (np.asarray(ImageChops.difference(image, copy).convert("L")) > 60) & (np.asarray(copy.convert("L")) < 12)
    places, n = ndimage.label(ndimage.binary_closing(black, iterations=2)); inner = np.zeros(places.shape, np.uint8); count = 0
    for i, s in enumerate(ndimage.find_objects(places)):
        # Only the middle of each bar or box: covers in a film may sit a little differently.
        if (here := places[s] == i + 1).sum() < 150: continue
        depth = ndimage.distance_transform_edt(np.pad(ndimage.binary_fill_holes(here), 1))[1:-1, 1:-1]; count += 1; inner[s][depth > depth.max() * 0.4] = count
    if not count: sys.exit(f"Nothing is covered in {covered}: this photo tests nothing. Take one with faces or plates.")
    frames = int(seconds * FPS); base = max(W / image.width, H / image.height); camera = []
    p = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-", "-f", "lavfi", "-i", "sine=frequency=300", "-shortest", "-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", "-c:a", "aac", "-metadata", "title=Fahrt mit Henrike Obermoser", "-metadata", "location=+49.0069+008.4037/", film], stdin=subprocess.PIPE)
    for f in range(frames):
        t = f / FPS; k = t / seconds; zoom = base * (1.25 + 0.9 * (0.5 - 0.5 * math.cos(k * 2 * math.pi))); turn = math.radians(9 * math.sin(k * 5))
        x = image.width * (0.5 + 0.22 * math.sin(k * 2 * math.pi)) + 6 * math.sin(t * 17); y = image.height * (height + 0.10 * math.sin(k * 4 * math.pi)) + 5 * math.cos(t * 23)
        c, s = math.cos(turn) / zoom, math.sin(turn) / zoom; camera.append((c, s, x - c * W / 2 - s * H / 2, -s, c, y + s * W / 2 - c * H / 2))
        p.stdin.write(image.transform((W, H), Image.AFFINE, camera[-1], resample=Image.BILINEAR).tobytes())
    p.stdin.close(); p.wait(); np.savez_compressed(film + ".npz", places=inner, camera=np.array(camera)); print(film, frames, "frames,", count, "places")

main()
