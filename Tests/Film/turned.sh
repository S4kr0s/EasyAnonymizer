#!/bin/bash
# Real films filmed the wrong way round: turns each film upside down and sideways, anonymizes it, turns the copy back and counts open eyes in the original.
# The numbers should be the same as for the upright film. Usage: Tests/Film/turned.sh <anonymize> <face_detection_yunet.onnx> <film> […]     Needs ffmpeg and uv.
set -e; [ $# -ge 3 ] || { sed -n 2,3p "$0"; exit 2; }
tool=$1 model=$2 here=$(cd "$(dirname "$0")" && pwd); shift 2; work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
for film in "$@"; do for way in "upside-down hflip,vflip hflip,vflip" "sideways transpose=1 transpose=2"; do
  read -r name there back <<< "$way"; ffmpeg -y -loglevel error -i "$film" -vf "$there" -c:v libx264 -crf 16 -pix_fmt yuv420p -an "$work/$name.mp4"
  rm -f "$work/$name (anonymized).mp4"; "$tool" --no-model --to "$work" "$work/$name.mp4" > /dev/null
  ffmpeg -y -loglevel error -i "$work/$name (anonymized).mp4" -vf "$back" -c:v libx264 -crf 16 -pix_fmt yuv420p -an "$work/back.mp4"
  echo "$(basename "$film") $name: $(uv run -q --python 3.12 --with numpy --with pillow --with opencv-python-headless python "$here/check_faces.py" "$model" "$film" "$work/back.mp4" | head -1)"
done; done
