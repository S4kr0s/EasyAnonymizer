#!/usr/bin/env python3
"""Says what a change of the rules finds more or less than before, document by document.

Usage: python3 -I Tests/Everyday/compare.py <old anonymize> <new anonymize> [files or folders]

Without files it reads private/ (made-up people in letters, lists, logs, chats) and harmless/ (texts where little should be found).
Point it at any folder of real documents as well: nothing is written. Build the old tool from the commit before (swift build, then copy .build/debug/anonymize)."""
import json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

def finds(tool, path):
    try:
        r = subprocess.run([tool, "--no-model", "--list", "--json", path], capture_output=True, timeout=120)
        return {(f["category"], f["value"]) for f in json.loads(r.stdout)["findings"]} if r.returncode == 0 else {("refused", r.stderr.decode(errors="replace").strip()[:100])}
    except subprocess.TimeoutExpired: return {("too slow", "")}

def main():
    if len(sys.argv) < 3: sys.exit(__doc__)
    old, new, *given = sys.argv[1:]; here = os.path.dirname(os.path.abspath(__file__)); files = []
    for g in given or [os.path.join(here, d) for d in ("private", "harmless")]:
        files += [g] if os.path.isfile(g) else sorted(os.path.join(d, f) for d, _, fs in os.walk(g) for f in fs if f != ".DS_Store")
    changed = lost = more = 0
    with ThreadPoolExecutor(3) as pool:
        for path, a, b in pool.map(lambda p: (p, finds(old, p), finds(new, p)), files):
            if a == b: continue
            changed += 1; lost += len(a - b); more += len(b - a); print(f"== {os.path.relpath(path)}")
            for c, v in sorted(a - b): print(f"   - {c}: {v[:100]}")
            for c, v in sorted(b - a): print(f"   + {c}: {v[:100]}")
    print(f"{len(files)} files, {changed} changed: {lost} finds less, {more} more")

main()
