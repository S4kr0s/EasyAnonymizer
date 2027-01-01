"""Writes test files that carry an invented persona in every visible and hidden place.

Used by run.sh. The persona and all values are made up.
"""
import base64, bz2, csv, datetime, email.message, gzip, io, json, lzma, os, plistlib, random, sqlite3, sys, tarfile, zipfile

from PIL import Image, ImageDraw, ImageFont, PngImagePlugin

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
P = dict(first="Henrike", last="Obermoser", mail="h.obermoser@brandtner-solar.de", phone="+49 171 5558842", phone2="0721 4478123", street="Lindenallee 47", zip="76229", city="Karlsruhe",
         company="Brandtner Solartechnik GmbH", birthday="14.03.1987", iban="DE89 3704 0044 0532 0130 00", customer="KD-448812", plate="KA-HO 1987", ip="84.142.17.93", password="Sommer!2024xK", user="hobermoser", friend="Tobias Kaczmarek", friendmail="tobias-kaczmarek@gmail.com")
NAME = f"{P['first']} {P['last']}"

def path(n): return os.path.join(out, n)
def write(n, s, enc="utf-8"): open(path(n), "wb").write(s if isinstance(s, bytes) else s.encode(enc))

LETTER = f"""{P['company']}
Industriestraße 12
76189 Karlsruhe

{NAME}
{P['street']}
{P['zip']} {P['city']}

Karlsruhe, 12. Mai 2025

Kundennummer: {P['customer']}

Wartungsvertrag für Ihre Photovoltaikanlage

Sehr geehrte Frau {P['last']},

vielen Dank für Ihren Auftrag. Der Rechnungsbetrag beläuft sich auf 1.249,00 EUR.
Bitte überweisen Sie auf das Konto {P['iban']}.
Bei Fragen erreichen Sie Herrn {P['friend']} unter {P['phone2']} oder per E-Mail an {P['mail']}.

Ihr Geburtsdatum in unseren Unterlagen: {P['birthday']}
Ihr Fahrzeug mit dem Kennzeichen {P['plate']} darf im Hof parken.

Mit freundlichen Grüßen

{P['friend']}
Kundendienst
"""
write("brief.txt", LETTER)
write("brief-latin1.txt", LETTER, "cp1252")
write("brief-utf16.txt", LETTER, "utf-16")
write(f"Vertrag_{P['last']}_{P['first']}.md", f"# Wartungsvertrag\n\nZwischen **{P['company']}** und **{NAME}**, [{P['mail']}](mailto:{P['mail']}).\n\n| Name | Telefon |\n|---|---|\n| {NAME} | {P['phone']} |\n| {P['friend']} | {P['phone2']} |\n")
write("notes-en.txt", f"Meeting notes\n\nAttendees: {NAME}, {P['friend']}\n\nHenrike will send the contract to Tobias by Friday. Call her at {P['phone']}.\nMs. Obermoser lives at {P['street']}, {P['zip']} {P['city']}.\nThe maintenance window stays open until 6 pm.\n")

record = {"id": 7, "customer": {"firstName": P["first"], "lastName": P["last"], "email": P["mail"], "phone": P["phone"], "birthDate": "1987-03-14", "address": {"street": P["street"], "zip": P["zip"], "city": P["city"]}}, "iban": P["iban"].replace(" ", ""), "customerNumber": P["customer"], "status": "active", "plan": "premium", "amount": 1249.0, "note": f"Anruf von {NAME} am Montag, Rückruf durch {P['friend']}.", "ip": P["ip"], "tags": ["wartung", "solar"]}
write("kunde.json", json.dumps(record, indent=2, ensure_ascii=False))
write("kunde-escaped.json", json.dumps({"müller": f"Frau {NAME} aus Köln", "url": f"https://portal.brandtner-solar.de/users/{P['user']}?email={P['mail'].replace('@','%40')}"}))
write("events.jsonl", "".join(json.dumps({"ts": f"2025-05-1{i}T08:30:00Z", "level": "info", "user": P["user"], "email": P["mail"], "msg": f"login ok for {P['mail']} from {P['ip']}"}) + "\n" for i in range(4)))
rows = [["Kundennummer", "Vorname", "Nachname", "E-Mail", "Telefon", "Straße", "PLZ", "Ort", "Geburtsdatum", "Umsatz", "Status"], [P["customer"], P["first"], P["last"], P["mail"], P["phone"], P["street"], P["zip"], P["city"], P["birthday"], "1249,00", "aktiv"], ["KD-448813", "Tobias", "Kaczmarek", P["friendmail"], P["phone2"], "Am Zwinger 3", "79098", "Freiburg", "02.11.1979", "310,50", "inaktiv"], ["KD-448814", "Xiadani", "Quetzalli", "xq@example.org", "0151 23456789", "Rue du Lac 8", "68100", "Mulhouse", "30.06.1991", "88,00", "aktiv"]]
buf = io.StringIO(); csv.writer(buf, delimiter=";", lineterminator="\r\n").writerows(rows); write("kunden.csv", "\ufeff" + buf.getvalue())
write("people.tsv", "name\tdepartment\tsalary\n" + f"{NAME}\tSales\t52000\n{P['friend']}\tSupport\t48000\n")
write("order.xml", f"""<?xml version="1.0" encoding="UTF-8"?>
<!-- exported by {P['user']} -->
<order xmlns="urn:shop" id="A-1"><buyer email="{P['mail']}"><name>{NAME}</name><street>{P['street']}</street><postcode>{P['zip']}</postcode><town>{P['city']}</town></buyer><item sku="PV-12" qty="3">Modul 400 W</item><remark><![CDATA[Bitte bei {NAME} klingeln & warten]]></remark></order>
""")
write("page.html", f"""<!DOCTYPE html><html lang="de"><head><title>Profil von {NAME}</title><meta name="author" content="{P['friend']}"><meta property="og:description" content="{NAME} wohnt in {P['city']}"></head>
<body data-user="{P['user']}"><!-- TODO: {P['mail']} anrufen --><h1>Willkommen, <b>Henrike</b> <i>Obermoser</i>!</h1><p>Ihre Anlage l&auml;uft. Kontakt: <a href="mailto:{P['mail']}">E-Mail</a>, <a href="tel:+491715558842">Telefon</a></p>
<img src="/img/{P['last'].lower()}.jpg" alt="Foto von {NAME}"><script>window.user = {{"name": "{NAME}", "token": "sk_{'live'}_51Hx8a7Kq2Zr9LmNpQ4tVw"}};</script></body></html>
""")
write("config.yaml", f"server:\n  host: {P['ip']}\n  port: 8080\ndatabase:\n  user: {P['user']}\n  password: \"{P['password']}\"\nowner:\n  name: {NAME}\n  email: {P['mail']}\nfeatures:\n  - dark_mode\n  - export\n")
write(".env", f"# {P['friend']}\nAPP_NAME=portal\nDB_PASSWORD={P['password']}\nADMIN_EMAIL={P['mail']}\nAWS_ACCESS_KEY_ID=AK{'IA'}IOSFODNN7QXMPLE1\nAWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYzzKq81LmTe\n")
write("settings.ini", f"[user]\nname = {NAME}\nemail = {P['mail']}\n[ui]\ntheme = dark\n")
write("dump.sql", f"CREATE TABLE customers (id INT, first_name TEXT, last_name TEXT, email TEXT, phone TEXT);\nINSERT INTO customers (id, first_name, last_name, email, phone) VALUES (1,'{P['first']}','{P['last']}','{P['mail']}','{P['phone']}'),(2,'Tobias','Kaczmarek','{P['friendmail']}','{P['phone2']}');\nINSERT INTO customers VALUES (3,'Séan','O''Rourkeson','sean@orourkeson.test','+353 86 555 1212');\n")
write("server.log", f"2025-05-12 08:30:11 INFO  [auth] login user={P['user']} ip={P['ip']}\n2025-05-12 08:30:12 WARN  [mail] could not deliver to {P['mail']}\n2025-05-12 08:30:13 ERROR /Users/{P['user']}/Projects/portal/app.py:41 KeyError\n")
write("app.py", f'''"""Portal. Author: {P['friend']} <{P['friendmail']}>"""
import os

ADMIN = "{P['mail']}"
API_KEY = "sk_{'live'}_51Hx8a7Kq2Zr9LmNpQ4tVw"


def greet(name: str) -> str:
    # {P['first']} wants this in German
    return f"Hallo {{name}}"


if __name__ == "__main__":
    print(greet("{NAME}"))
''')
write("contact.vcf", f"BEGIN:VCARD\r\nVERSION:3.0\r\nN:{P['last']};{P['first']};;;\r\nFN:{NAME}\r\nORG:{P['company']}\r\nEMAIL;TYPE=WORK:{P['mail']}\r\nTEL;TYPE=CELL:{P['phone']}\r\nADR;TYPE=HOME:;;{P['street']};{P['city']};;{P['zip']};Germany\r\nBDAY:1987-03-14\r\nNOTE:Kennt {P['friend']} aus dem\r\n  Studium\\, ruft gern an\r\nPHOTO;ENCODING=b;TYPE=JPEG:/9j/4AAQSkZJRgABAQAAAQABAAD\r\n AAAA\r\nEND:VCARD\r\n")
write("termin.ics", f"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:abc-{P['user']}@brandtner-solar.de\r\nDTSTART:20250512T083000Z\r\nSUMMARY:Wartung bei {NAME}\r\nLOCATION:{P['street']}\\, {P['zip']} {P['city']}\r\nORGANIZER;CN={P['friend']}:mailto:{P['friendmail']}\r\nATTENDEE;CN=\"{NAME}\":mailto:{P['mail']}\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
write("track.gpx", f'<?xml version="1.0"?><gpx version="1.1" creator="App"><metadata><author><name>{NAME}</name></author></metadata><trk><name>Heimweg</name><trkseg><trkpt lat="49.006889" lon="8.403653"><ele>115</ele></trkpt><trkpt lat="49.007112" lon="8.404011"><ele>116</ele></trkpt></trkseg></trk></gpx>')
write("logo.svg", f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:sodipodi="http://sodipodi.sourceforge.net/DTD/sodipodi-0.dtd" width="200" height="60" sodipodi:docname="/Users/{P["user"]}/Desktop/logo.svg"><title>Karte {NAME}</title><text x="5" y="20">{P["first"]} <tspan>{P["last"]}</tspan></text><circle r="5"/></svg>')
write("film.srt", f"1\n00:00:01,000 --> 00:00:03,000\nHallo {P['first']}!\n\n2\n00:00:04,000 --> 00:00:06,000\nIch bin {P['friend']}.\n")
write("notebook.ipynb", json.dumps({"cells": [{"cell_type": "code", "source": [f"df = load('/Users/{P['user']}/data.csv')\n", "df.head()"], "outputs": [{"output_type": "stream", "text": [f"{NAME}  {P['mail']}\n"]}], "metadata": {}, "execution_count": 1}], "metadata": {"authors": [{"name": P["friend"]}]}, "nbformat": 4, "nbformat_minor": 5}))

# Pictures
def font(n):
    for f in ("/System/Library/Fonts/Supplemental/Arial.ttf", "/Library/Fonts/Arial.ttf"):
        if os.path.exists(f): return ImageFont.truetype(f, n)
    return ImageFont.load_default(n)
def letter_image(scale=1.0, angle=0):
    im = Image.new("RGB", (int(1240 * scale), int(1754 * scale)), "white"); d = ImageDraw.Draw(im); y = int(120 * scale)
    for line in LETTER.split("\n"): d.text((int(130 * scale), y), line, font=font(int(26 * scale)), fill=(20, 20, 30)); y += int(38 * scale)
    if angle:
        im = im.rotate(angle, expand=True, fillcolor=(120, 100, 80), resample=Image.BICUBIC)
    return im
letter_image().save(path("brief-scan.png"), pnginfo=(lambda i: (i.add_text("Author", NAME), i)[1])(PngImagePlugin.PngInfo()))
photo = letter_image(1.6, 4); ex = photo.getexif(); ex[0x013B] = NAME; ex[0x010F] = "Apple"; ex[0x0110] = "iPhone 15 Pro"; ex[0x8298] = NAME; ex[0x010E] = f"Brief an {NAME}"
g = ex.get_ifd(0x8825); g[1] = "N"; g[2] = (49.0, 0.0, 24.8); g[3] = "E"; g[4] = (8.0, 24.0, 13.15); e = ex.get_ifd(0x8769); e[0x9003] = "2025:05:12 08:30:00"; e[0xA430] = NAME; e[0xA431] = "SN99118822"
photo.save(path("brief-foto.jpg"), quality=88, exif=ex)
letter_image().rotate(90, expand=True).save(path("brief-quer.jpg"), quality=90)
b64 = io.BytesIO(); card = Image.new("RGB", (700, 260), "white"); ImageDraw.Draw(card).text((30, 40), f"{NAME}\n{P['mail']}\n{P['phone']}", font=font(36), fill="black"); card.save(b64, "PNG")
write("embedded.html", f'<html><body><p>Visitenkarte</p><img src="data:image/png;base64,{base64.b64encode(b64.getvalue()).decode()}"></body></html>')
card.save(path("karte.tiff"), compression="tiff_lzw"); card.save(path("karte.gif")); card.save(path("karte.webp"))

# Mail
m = email.message.EmailMessage(); m["From"] = f'"{P["friend"]}" <{P["friendmail"]}>'; m["To"] = f"{NAME} <{P['mail']}>"; m["Subject"] = f"Wartungsvertrag für {NAME} – Übersicht"; m["Date"] = "Mon, 12 May 2025 08:30:00 +0200"; m["Message-ID"] = f"<123@{P['user']}-macbook.local>"; m["X-Originating-IP"] = P["ip"]; m["Received"] = f"from {P['user']}-macbook ({P['ip']}) by mx.brandtner-solar.de"
m.set_content(LETTER); m.add_alternative(f"<html><body><p>Hallo <b>{P['first']}</b> {P['last']}, Rechnungsbetrag 1.249,00 EUR</p></body></html>", subtype="html")
m.add_attachment(b64.getvalue(), maintype="image", subtype="png", filename=f"Karte {NAME}.png"); m.add_attachment(buf.getvalue().encode(), maintype="text", subtype="csv", filename="kunden.csv")
write("mail.eml", m.as_bytes()); write("box.mbox", b"From x@y Mon May 12 08:30:00 2025\n" + m.as_bytes() + b"\n\nFrom x@y Mon May 12 08:31:00 2025\n" + m.as_bytes() + b"\n")

# Word
import docx
from docx.shared import Inches
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
d = docx.Document(); d.core_properties.author = P["friend"]; d.core_properties.last_modified_by = NAME; d.core_properties.title = f"Vertrag {NAME}"; d.core_properties.comments = P["mail"]
d.sections[0].header.paragraphs[0].text = f"{P['company']} · {P['phone2']}"; d.sections[0].footer.paragraphs[0].text = f"Bearbeiter: {P['friend']}"
for line in LETTER.split("\n"): d.add_paragraph(line)
p = d.add_paragraph("Unterschrift: "); 
for part in ("Hen", "rike ", "Ober", "moser"): p.add_run(part).bold = part != "Ober"
h = p.add_run(f" geheim: {P['password']}"); h.font.hidden = True
t = d.add_table(rows=2, cols=3); [setattr(t.rows[0].cells[i], "text", v) for i, v in enumerate(["Name", "Telefon", "Leistung"])]; [setattr(t.rows[1].cells[i], "text", v) for i, v in enumerate([NAME, P["phone"], "Jahreswartung"])]
b64.seek(0); pic = d.add_picture(b64, width=Inches(3)); pic._inline.docPr.set("descr", f"Visitenkarte von {NAME}"); pic._inline.docPr.set("name", f"C:\\Users\\{P['user']}\\karte.png")
par = d.add_paragraph(); ins = OxmlElement("w:ins"); ins.set(qn("w:author"), P["friend"]); ins.set(qn("w:date"), "2025-05-12T08:30:00Z"); ins.set(qn("w:id"), "9"); r = OxmlElement("w:r"); tx = OxmlElement("w:t"); tx.text = "eingefügt"; r.append(tx); ins.append(r); par._p.append(ins)
dl = OxmlElement("w:del"); dl.set(qn("w:author"), P["friend"]); dl.set(qn("w:id"), "10"); r = OxmlElement("w:r"); tx = OxmlElement("w:delText"); tx.text = f"gelöscht: {P['friendmail']}"; r.append(tx); dl.append(r); par._p.append(dl)
rid = d.part.relate_to(f"mailto:{P['mail']}", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink", is_external=True); hl = OxmlElement("w:hyperlink"); hl.set(qn("r:id"), rid); r = OxmlElement("w:r"); tx = OxmlElement("w:t"); tx.text = "schreiben"; r.append(tx); hl.append(r); par._p.append(hl)
if hasattr(d, "add_comment"): d.add_comment(p.runs, text=f"Bitte {NAME} anrufen", author=P["friend"], initials="TK")
d.save(path("vertrag.docx"))

# Excel
import openpyxl
from openpyxl.comments import Comment
from openpyxl.worksheet.datavalidation import DataValidation
wb = openpyxl.Workbook(); ws = wb.active; ws.title = "Kunden"
for i, row in enumerate(rows): ws.append([datetime.datetime.strptime(v, "%d.%m.%Y") if i and j == 8 else float(v.replace(",", ".")) if i and j == 9 else int(v) if i and j == 6 else v for j, v in enumerate(row)])
ws["A2"].comment = Comment(f"Rückruf an {NAME}", P["friend"]); ws["L1"] = "Voll"; ws["L2"] = "=B2&\" \"&C2"; ws["M2"] = f'=CONCATENATE("{NAME}","!")'; ws["J5"] = "=SUM(J2:J4)"
dv = DataValidation(type="list", formula1=f'"{NAME},{P["friend"]}"'); ws.add_data_validation(dv); dv.add("N2"); ws["D2"].hyperlink = f"mailto:{P['mail']}"; ws.oddHeader.center.text = f"Liste {P['friend']}"
hs = wb.create_sheet(f"Akte {P['last']}"); hs.sheet_state = "hidden"; hs["A1"] = f"Diagnose für {NAME}: Rücken"; wb.defined_names["Chef"] = openpyxl.workbook.defined_name.DefinedName("Chef", attr_text=f'"{P["friend"]}"')
wb.properties.creator = P["friend"]; wb.properties.lastModifiedBy = NAME; wb.save(path("kunden.xlsx"))

# PowerPoint
import pptx
from pptx.util import Inches as PI
pr = pptx.Presentation(); pr.core_properties.author = P["friend"]; s = pr.slides.add_slide(pr.slide_layouts[1]); s.shapes.title.text = f"Projekt für {NAME}"; s.placeholders[1].text = f"Kontakt: {P['mail']}\nJahreswartung geplant"; s.notes_slide.notes_text_frame.text = f"{P['friend']} fragen, ob {P['first']} kommt"
b64.seek(0); q = s.shapes.add_picture(b64, PI(1), PI(4)); q._element.nvPicPr.cNvPr.set("descr", f"Karte von {NAME}")
s2 = pr.slides.add_slide(pr.slide_layouts[5]); s2.shapes.title.text = f"Versteckt: {P['phone']}"; s2._element.set("show", "0"); pr.save(path("projekt.pptx"))

# OpenDocument
from odf.opendocument import OpenDocumentText, OpenDocumentSpreadsheet
from odf.text import P as OP, Span
from odf.table import Table, TableRow, TableCell
from odf import dc, meta as ometa
o = OpenDocumentText(); [o.text.addElement(OP(text=l)) for l in LETTER.split("\n")]; pp = OP(text="Von "); pp.addElement(Span(text=P["first"])); pp.addText(" "); pp.addElement(Span(text=P["last"])); o.text.addElement(pp); o.meta.addElement(ometa.InitialCreator(text=P["friend"])); o.meta.addElement(dc.Creator(text=NAME)); o.save(path("brief.odt"))
o = OpenDocumentSpreadsheet(); tb = Table(name="Kunden")
for row in rows:
    tr = TableRow(); 
    for v in row: c = TableCell(valuetype="string"); c.addElement(OP(text=v)); tr.addElement(c)
    tb.addElement(tr)
o.spreadsheet.addElement(tb); o.save(path("kunden.ods"))

# PDF
from reportlab.pdfgen import canvas
from reportlab.lib.utils import ImageReader
c = canvas.Canvas(path("brief.pdf")); c.setAuthor(P["friend"]); c.setTitle(f"Vertrag {NAME}"); c.setSubject(P["mail"]); c.bookmarkPage("a"); c.addOutlineEntry(f"Akte {NAME}", "a")
y = 780
for l in LETTER.split("\n"): c.drawString(60, y, l); y -= 15
c.textAnnotation(f"Notiz von {P['friend']}", (400, 400, 420, 420)); c.linkURL(f"mailto:{P['mail']}", (60, 60, 200, 80)); c.showPage()
c.drawString(60, 780, "Allgemeine Wartungsbedingungen"); c.drawString(60, 760, "Die Wartung erfolgt einmal im Jahr."); c.showPage()
c.setFillColorRGB(1, 1, 1); c.drawString(60, 700, f"unsichtbar {P['password']} {NAME}"); c.setFillColorRGB(0, 0, 0); c.drawString(60, 780, "Seite mit unsichtbarem Text"); c.showPage(); c.save()
scan = letter_image(); sb = io.BytesIO(); scan.save(sb, "JPEG", quality=85, exif=ex); c = canvas.Canvas(path("scan.pdf")); c.drawImage(ImageReader(sb), 0, 0, 595, 842); c.showPage(); c.save()

# Databases and lists
db = sqlite3.connect(path("app.sqlite")); db.executescript("CREATE TABLE users(id INTEGER PRIMARY KEY, name TEXT, email TEXT UNIQUE, phone INTEGER, plan TEXT, avatar BLOB); CREATE TABLE log(txt TEXT); CREATE VIRTUAL TABLE search USING fts5(body); CREATE TRIGGER t AFTER UPDATE ON users BEGIN INSERT INTO log VALUES (old.name || ' -> ' || new.name); END; CREATE INDEX ix ON users(name);")
db.execute("INSERT INTO users VALUES (1,?,?,?,?,?)", (NAME, P["mail"], 491715558842, "premium", b64.getvalue())); db.execute("INSERT INTO users VALUES (2,?,?,?,?,NULL)", (P["friend"], P["friendmail"], 497214478123, "basic")); db.execute("INSERT INTO search VALUES (?)", (f"Gespräch mit {NAME} über Jahreswartung",))
db.execute("INSERT INTO log VALUES (?)", (f"deleted {NAME}",)); db.commit(); db.execute("DELETE FROM log"); db.commit(); db.close()
plistlib.dump({"UserName": NAME, "Mail": P["mail"], "WindowWidth": 800, "Recent": [f"/Users/{P['user']}/Desktop/brief.txt"], "Card": b64.getvalue()}, open(path("prefs.plist"), "wb"), fmt=plistlib.FMT_BINARY)
plistlib.dump({"UserName": NAME, "Mail": P["mail"], "WindowWidth": 800}, open(path("prefs-xml.plist"), "wb"))

# Archives
inner = io.BytesIO()
with zipfile.ZipFile(inner, "w", zipfile.ZIP_DEFLATED) as z: z.writestr(f"{P['last']}/brief.txt", LETTER); z.writestr("readme.txt", "Allgemeine Hinweise zur Jahreswartung")
with zipfile.ZipFile(path("paket.zip"), "w", zipfile.ZIP_DEFLATED) as z: z.writestr("innen.zip", inner.getvalue()); z.writestr("kunde.json", json.dumps(record)); z.write(path("vertrag.docx"), f"Akten/{NAME}/vertrag.docx")
with tarfile.open(path("paket.tar.gz"), "w:gz") as t:
    ti = tarfile.TarInfo(f"home/{P['user']}/brief.txt"); ti.size = len(LETTER.encode()); ti.uname = P["user"]; ti.gname = "staff"; t.addfile(ti, io.BytesIO(LETTER.encode()))
gzip.open(path("server.log.gz"), "wb").write(open(path("server.log"), "rb").read())

# Older and binary formats
import xlwt
w = xlwt.Workbook(); s = w.add_sheet("Kunden"); [[s.write(i, j, v) for j, v in enumerate(row)] for i, row in enumerate(rows)]; w.owner = P["friend"]; w.save(path("alt.xls"))
write("brief.rtf", "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0 Arial;}}{\\info{\\author " + P["friend"] + "}{\\operator " + NAME + "}}\\f0\\fs24 Sehr geehrte Frau {\\b Ober}moser,\\par Ihr Betreuer {\\i Tobias} Kaczmarek ruft unter " + P["phone2"] + " an.\\par Der Rechnungsbetrag bel\\'e4uft sich auf 1.249 EUR.\\par}")
write("spielstand.dat", bytes(random.Random(1).randbytes(300)) + b"\x00\x09" + NAME.encode() + b"\x00\x00\x07" + P["mail"].encode() + b"\x00" + NAME.encode("utf-16-le") + b"\x00\x00\x01\x02" + bytes(200))
print(len(os.listdir(out)), "files")
