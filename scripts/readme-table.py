#!/usr/bin/env python3
"""Draws docs/images/table-before-after.png: the example table and what the app made of it. What changed is coloured, one colour per person.

Usage: uv run --with pillow python scripts/readme-table.py docs/examples/customers.csv "docs/examples/anonymized/customers (anonymized).csv" docs/images/table-before-after.png"""
import csv, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

before, after = [list(csv.reader(open(p))) for p in sys.argv[1:3]]
SF, S = "/System/Library/Fonts/SFNS.ttf", 2
def font(size, weight):
    f = ImageFont.truetype(SF, size * S); f.set_variation_by_axes([100, min(28, max(17, size)), 400, weight]) if len(f.get_variation_axes()) == 4 else None; return f
head, cell, bold, title = font(15, 600), font(17, 400), font(17, 600), font(26, 500)
INK, SOFT, LINE, PAPER, BACK, RED = (38, 35, 42), (128, 120, 112), (226, 221, 213), (251, 250, 246), (236, 233, 227), (176, 74, 48)
PEOPLE = [(214, 230, 250), (255, 226, 200), (214, 240, 214), (238, 220, 246)]
probe = ImageDraw.Draw(Image.new("RGB", (8, 8)))
widths = [max(probe.textlength(r[i], font=head if n == 0 else cell) for t in (before, after) for n, r in enumerate(t)) + 30 * S for i in range(len(before[0]))]
row, m, top = 42 * S, 40 * S, 66 * S; w, h = int(sum(widths)) + 16 * S, row * len(before) + 12 * S
gap = 92 * S; image = Image.new("RGB", (w + 2 * m, top + h + gap + h + m), BACK); d = ImageDraw.Draw(image)
colour = {}
for r in before[1:]: colour.setdefault(r[0], PEOPLE[len(colour) % len(PEOPLE)])
for n, (name, table) in enumerate((("Before", before), ("After", after))):
    y0 = top + n * (h + gap); shade = Image.new("L", image.size, 0); ImageDraw.Draw(shade).rounded_rectangle((m, y0 + 5 * S, m + w, y0 + h + 5 * S), 10 * S, fill=60)
    image.paste((60, 50, 40), (0, 0), shade.filter(ImageFilter.GaussianBlur(10 * S))); d.rounded_rectangle((m, y0, m + w, y0 + h), 10 * S, fill=PAPER); d.text((m + 2 * S, y0 - 40 * S), name, font=title, fill=(70, 62, 54))
    for i, r in enumerate(table):
        x, y = m + 8 * S, y0 + 6 * S + i * row
        if i: d.line((m + 14 * S, y, m + w - 14 * S, y), fill=LINE, width=S)
        for k, v in enumerate(r):
            if i and v != (after if n == 0 else before)[i][k]: d.rounded_rectangle((x + 5 * S, y + 6 * S, x + widths[k] - 5 * S, y + row - 6 * S), 6 * S, fill=colour[before[i][0]])
            right = k == len(r) - 1; tx = x + widths[k] - 15 * S - probe.textlength(v, font=head if i == 0 else cell) if right else x + 15 * S
            d.text((tx, y + row / 2), v, font=head if i == 0 else cell, fill=SOFT if i == 0 else INK, anchor="lm"); x += widths[k]
cx, cy = m + w // 2, top + h + gap // 2 - 2 * S
d.line((cx, cy - 20 * S, cx, cy + 8 * S), fill=RED, width=5 * S); d.polygon([(cx - 13 * S, cy + 5 * S), (cx + 13 * S, cy + 5 * S), (cx, cy + 21 * S)], fill=RED)
image.save(sys.argv[3], optimize=True); print(image.size)
