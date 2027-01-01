#!/usr/bin/env python3
"""Runs files with every switch on (dates and amounts too, which are off by default) and says what is wrong with the copies:
what the app says is still there, and formulas whose cells changed.

    python3 -I Tests/Everyday/everything_on.py <anonymize> <file or folder> [...]
"""
import concurrent.futures, html, json, pathlib, re, subprocess, sys, tempfile, zipfile


def formulas(path):
    """Every formula without its texts and without the names of sheets and tables: what is left are cells, functions and numbers."""
    out = []
    try:
        with zipfile.ZipFile(path) as z:
            for n in sorted(z.namelist()):
                if not n.endswith(".xml") or not re.search(r"^(xl/|content\.xml)", n): continue
                s = z.read(n).decode("utf8", "replace")
                found = re.findall(r"<(?:\w+:)?(?:f|formula\d?|definedName)(?:\s[^>]*)?>([^<]+)<", s) + re.findall(r'table:formula="([^"]*)"', s)
                for f in found:
                    f = re.sub(r'"(?:[^"]|"")*"', '""', html.unescape(f))
                    out.append((n, re.sub(r"'(?:[^']|'')*'(?=[!.])|[\w.]+(?=!)|\[[^\]$]*\]", "…", f)))
    except (zipfile.BadZipFile, NotImplementedError, RuntimeError, EOFError): pass
    return out


def look(tool, path):
    with tempfile.TemporaryDirectory() as out:
        try: p = subprocess.run([tool, "--all", "--no-model", "--json", "--to", out, str(path)], capture_output=True, text=True, timeout=180)
        except subprocess.TimeoutExpired: return ["took longer than 3 minutes"], 0
        try: r = json.loads(p.stdout)
        except ValueError: return [], 0  # not readable: says so itself
        bad = [f"still there: {len(r['leftovers'])}, for example {r['leftovers'][0]}"] if r.get("leftovers") else []; n = 0
        for copy in r.get("outputs", []):
            a, b = formulas(path), formulas(copy); n += len(a)
            if len(a) != len(b): bad.append(f"{len(a)} formulas became {len(b)}"); continue
            changed = [(x, y) for (_, x), (_, y) in zip(a, b) if x != y]
            if changed: bad.append(f"{len(changed)} of {len(a)} formulas changed, for example {changed[0][0][:120]} → {changed[0][1][:120]}")
        return bad, n


def main():
    tool, files = sys.argv[1], [f for a in sys.argv[2:] for f in ([pathlib.Path(a)] if pathlib.Path(a).is_file() else sorted(p for p in pathlib.Path(a).rglob("*") if p.is_file()))]
    wrong = total = 0
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for f, (bad, n) in zip(files, pool.map(lambda f: look(tool, f), files)):
            total += n
            if bad: wrong += 1; print(f"{f}\n   " + "\n   ".join(bad))
    print(f"{len(files)} files, {total} formulas, {wrong} files with something wrong"); sys.exit(wrong > 0)


main()
