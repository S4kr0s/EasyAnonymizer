"""Looks for the persona in the anonymized copies. Shares no code with the app.

Opens every container it knows, down to the raw bytes, and also checks that harmless content is still there.
"""
import base64, bz2, email, email.policy, gzip, io, json, lzma, os, plistlib, re, sqlite3, sys, tarfile, zipfile

CANARIES = ["henrike", "obermoser", "kaczmarek", "tobias", "brandtner", "5558842", "4478123", "lindenallee", "76229", "karlsruhe", "0532013000", "0532 0130 00", "448812", "ka-ho 1987", "84.142.17.93", "sommer!2024xk", "14.03.1987", "1987-03-14", "am zwinger", "freiburg", "quetzalli", "xiadani", "mulhouse", "orourkeson", "o''rourkeson", "AKIAIOSFODNN7QXMPLE1".lower(), "wjalrxutn", "sk_live_51", "sn99118822", "49.0068", "8.4036", "31850"]
KEEP = {"kunde.json": ['"status": "active"', '"amount": 1249.0', '"plan": "premium"'], "kunden.csv": ["1249,00", "aktiv", "Kundennummer;Vorname"], "order.xml": ['sku="PV-12"', "Modul 400 W"], "config.yaml": ["port: 8080", "- dark_mode"], "dump.sql": ["CREATE TABLE customers", "INSERT INTO customers"], "app.py": ["def greet(name: str)", 'return f"Hallo {name}"'], "server.log": ["KeyError", "[auth] login"], "brief.txt": ["Wartungsvertrag", "1.249,00 EUR", "Photovoltaikanlage"], "vertrag.docx": ["Jahreswartung", "Rechnungsbetrag"], "kunden.xlsx": ["Umsatz", "aktiv"], "projekt.pptx": ["Jahreswartung geplant"], "brief.pdf": ["Wartungsbedingungen", "Rechnungsbetrag"], "app.sqlite": ["premium", "Jahreswartung"], "track.gpx": ["<ele>115</ele>"], "brief.odt": ["Wartungsvertrag"], "kunden.ods": ["Umsatz"], "alt.xls": ["Umsatz"], "brief.rtf": ["Rechnungsbetrag"], "mail.eml": ["Rechnungsbetrag"], "page.html": ["l&auml;uft"], "logo.svg": ["<circle"], "film.srt": ["00:00:04,000 --> 00:00:06,000"], "brief-scan.png": ["Wartungsvertrag"], "scan.pdf": ["Wartungsvertrag"], "brief-foto.jpg": ["Photovoltaik"], "brief-quer.jpg": ["Wartungsvertrag"], "contact.vcf": ["BEGIN:VCARD"], "termin.ics": ["DTSTART:20250512T083000Z"], "events.jsonl": ['"level": "info"'], "people.tsv": ["Support", "48000"], "prefs.plist": ["WindowWidth"], "notebook.ipynb": ["df.head()"], ".env": ["APP_NAME=portal"], "settings.ini": ["theme = dark"], "notes-en.txt": ["maintenance window"]}

def ocr(data):
    """Text recognition by a tiny Swift helper; prints nothing when it isn't there."""
    import subprocess, tempfile
    helper = os.environ.get("OCR_HELPER")
    if not helper: return ""
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        f.write(data); f.flush(); return subprocess.run([helper, f.name], capture_output=True, text=True).stdout

def texts(name, data, depth=0):
    """Yields (place, text) for everything readable inside."""
    yield name + " raw", data.decode("latin-1"); yield name + " utf8", data.decode("utf-8", "ignore")
    if b"\0" in data[:4000]: yield name + " utf16", data.decode("utf-16-le", "ignore"); yield name + " utf16+1", data[1:].decode("utf-16-le", "ignore")
    if depth > 6: return
    if data[:2] == b"PK":
        z = zipfile.ZipFile(io.BytesIO(data)); assert z.testzip() is None, name
        for i in z.infolist():
            yield f"{name}/names", i.filename + " " + i.comment.decode("latin-1"); d = z.read(i)
            yield from texts(f"{name}/{i.filename}", d, depth + 1)
            if i.filename.endswith((".xml", ".rels")): yield f"{name}/{i.filename} joined", re.sub(rb"<[^>]+>", b"", d).decode("utf-8", "ignore")
    elif data[:2] == b"\x1f\x8b":
        d = gzip.decompress(data)
        try:
            t = tarfile.open(fileobj=io.BytesIO(d))
            for m in t: yield f"{name}/tar", f"{m.name} {m.uname} {m.gname}"; f = t.extractfile(m); yield from texts(f"{name}/{m.name}", f.read(), depth + 1) if f else ()
        except tarfile.ReadError: yield from texts(name + "/gz", d, depth + 1)
    elif data[:15] == b"SQLite format 3":
        import tempfile
        with tempfile.NamedTemporaryFile(suffix=".sqlite") as f:
            f.write(data); f.flush(); db = sqlite3.connect(f.name); assert db.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
            for (t,) in db.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall():
                for row in db.execute(f'SELECT * FROM "{t}"'):
                    for v in row:
                        if isinstance(v, bytes): yield from texts(f"{name}/{t} blob", v, depth + 1)
                        else: yield f"{name}/{t}", str(v)
    elif data[:4] == b"%PDF":
        import pymupdf
        d = pymupdf.open(stream=data, filetype="pdf"); yield name + " info", json.dumps(d.metadata) + str(d.get_toc()) + str(d.embfile_names())
        for x in range(1, d.xref_length()):
            yield f"{name} object", d.xref_object(x)
            if d.xref_is_stream(x): s = d.xref_stream(x); yield f"{name} stream", s.decode("latin-1")
        for p in d:
            yield f"{name} page {p.number + 1}", p.get_text(); yield f"{name} links", str(p.get_links()) + str([a.info for a in p.annots()]); yield f"{name} page {p.number + 1} seen", ocr(p.get_pixmap(dpi=200).tobytes("png"))
    elif data[:4] in (b"\x89PNG", b"GIF8", b"II*\0", b"MM\0*", b"RIFF") or data[:3] == b"\xff\xd8\xff":
        from PIL import Image
        im = Image.open(io.BytesIO(data)); yield name + " details", str(im.info) + str(dict(im.getexif())) + str(dict(im.getexif().get_ifd(0x8769))) + "GPS" * len(im.getexif().get_ifd(0x8825)); b = io.BytesIO(); im.convert("RGB").save(b, "PNG"); yield name + " seen", ocr(b.getvalue())
    elif data[:6] == b"bplist":
        def walk(v):
            if isinstance(v, dict):
                yield name, " ".join(v)
                for x in v.values(): yield from walk(x)
            elif isinstance(v, list):
                for x in v: yield from walk(x)
            elif isinstance(v, bytes): yield from texts(name + "/data", v, depth + 1)
            else: yield name, str(v)
        yield from walk(plistlib.loads(data))
    elif name.endswith((".eml", ".mbox")):
        for part in re.split(rb"(?m)^From MAILER-DAEMON.*\n", data) if name.endswith(".mbox") else [data]:
            m = email.message_from_bytes(part, policy=email.policy.default); yield name + " headers", str(m.items())
            for p in m.walk():
                if not p.is_multipart(): yield name + " part name", str(p.get_filename()); yield from texts(name + "/part", p.get_payload(decode=True) or b"", depth + 1)
    elif name.endswith((".xls",)) and data[:4] == b"\xd0\xcf\x11\xe0":
        import xlrd
        for s in xlrd.open_workbook(file_contents=data).sheets(): yield name + "/" + s.name, "\n".join(str(v) for r in range(s.nrows) for v in s.row_values(r))
    for m in re.finditer(rb"base64,([A-Za-z0-9+/=]{80,})", data): yield from texts(name + "/embedded", base64.b64decode(m[1]), depth + 1)
    if name.endswith((".rtf",)): yield name + " plain", re.sub(r"\\'([0-9a-f]{2})", lambda m: chr(int(m[1], 16)), re.sub(r"\\[a-z]+-?\d* ?|[{}\n]", "", data.decode("latin-1")))
    if name.endswith((".json", ".ipynb")): yield name + " parsed", json.dumps(json.loads(data), ensure_ascii=False)

def opens(name, data):
    b = io.BytesIO(data)
    if name.endswith(".docx"): import docx; docx.Document(b)
    elif name.endswith(".xlsx"): import openpyxl; openpyxl.load_workbook(b)
    elif name.endswith(".pptx"): import pptx; pptx.Presentation(b)
    elif name.endswith((".odt", ".ods")): from odf.opendocument import load; load(b)
    elif name.endswith((".xml", ".svg", ".gpx", ".plist")) and data[:6] != b"bplist": import xml.dom.minidom; xml.dom.minidom.parseString(data)
    elif name.endswith((".json", ".ipynb")): json.loads(data)
    elif name.endswith(".jsonl"): [json.loads(l) for l in data.splitlines() if l]
    elif name.endswith((".yaml",)): import yaml; yaml.safe_load(data)
    elif name.endswith(".sql"): sqlite3.connect(":memory:").executescript(data.decode())
    elif name.endswith(".py"): compile(data, name, "exec")
    elif name.endswith(".csv"): import csv; w = {len(r) for r in csv.reader(io.StringIO(data.decode("utf-8-sig")), delimiter=";")}; assert len(w) == 1, w

folder, before = sys.argv[1:3]; bad = 0; seen = set()
originals = {os.path.splitext(f)[0]: f for f in os.listdir(before)}
for f in sorted(os.listdir(folder)):
    data = open(os.path.join(folder, f), "rb").read(); base = re.sub(r" \((anonymized|anonymisiert)\)", "", f); leaks = {}; problems = []; everything = []
    try:
        for place, t in texts(base, data):
            low = t.lower(); everything.append(t)
            for c in CANARIES:
                if c in low: i = low.index(c); leaks.setdefault(c, f"{place}: …{t[max(0, i - 25):i + 30]!r}")
        if any(c in f.lower() for c in CANARIES): leaks["file name"] = f
        opens(base, data)
    except Exception as e: problems.append(f"does not open: {type(e).__name__} {e}")
    whole = "\n".join(everything)
    for k in KEEP.get(base, []):
        if k not in whole and k.replace(" ", "") not in whole.replace(" ", ""): problems.append(f"lost: {k!r}")
    if leaks or problems: bad += 1
    print(("LEAK " if leaks else "BAD  " if problems else "ok   ") + f); [print("       ", c, "→", w) for c, w in leaks.items()]; [print("       ", p) for p in problems]
print(f"{bad} of {len(os.listdir(folder))} files with problems; {len(os.listdir(before)) - len(os.listdir(folder))} missing"); sys.exit(bad > 0)
