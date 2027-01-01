#!/bin/zsh
# Leak test: plants an invented persona in about 50 file formats, anonymizes them and searches the copies.
# Usage: Tests/Leak/run.sh [--no-model]     Everything happens in .build/leak.
set -e
cd "$(dirname "$0")/../.."
work="$PWD/.build/leak"; rm -rf "$work"; mkdir -p "$work/in" "$work/out" "$work/bin"
swift build -c release --product anonymize 2>&1 | tail -1
swiftc -O Tests/Leak/ocr.swift -o "$work/bin/ocr"
py=(uv run -q --python 3.12 --with pillow --with python-docx --with openpyxl --with python-pptx --with odfpy --with reportlab --with xlwt --with xlrd --with pymupdf --with pyyaml python)
$py Tests/Leak/make_fixtures.py "$work/in"
[[ -x /usr/bin/textutil ]] && textutil -convert doc "$work/in/brief.txt" -output "$work/in/alt.doc" -encoding UTF-8 -inputencoding UTF-8
tool=$(swift build -c release --show-bin-path)/anonymize
for f in "$work"/in/*(D.); do
  "$tool" "$@" --json --to "$work/out" "$f" > "$work/report.tmp" 2>"$work/error.tmp" || echo "exit $? for ${f:t}: $(head -c 300 "$work/error.tmp") $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("leftovers"))' "$work/report.tmp" 2>/dev/null)"
  cat "$work/report.tmp" >> "$work/reports.jsonl"
done
OCR_HELPER="$work/bin/ocr" $py Tests/Leak/check_leaks.py "$work/out" "$work/in"
