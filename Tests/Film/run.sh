#!/bin/zsh
# Film test: turns photos into films with a moving, turning, zooming camera, anonymizes them and looks at every frame.
# Usage: Tests/Film/run.sh <photo with faces or plates> […]     Everything happens in .build/film. Needs ffmpeg and uv.
# What the app covers in the photo must be covered in every frame, so look at the covered photo first. A place can also be a word on a sign,
# which a film may read differently.
set -e
photos=("${@:a}"); cd "${0:A:h}/../.."; (( $# )) || { sed -n '2,5p' "$0"; exit 2 }
swift build -c release --product anonymize | tail -1; tool="$(swift build -c release --show-bin-path)/anonymize"
work="$PWD/.build/film"; rm -rf "$work"; mkdir -p "$work"
py=(uv run -q --python 3.12 --with numpy --with pillow --with scipy python)
for p in $photos; do
  n="${p:t:r}"; mkdir -p "$work/$n"; "$tool" --no-model --to "$work/$n" "$p" > "$work/$n/photo.txt"; covered=("$work/$n/"*.${p:e})
  $py Tests/Film/make_film.py "$p" "$covered[1]" "$work/$n/film.mp4" 8
  mkdir "$work/$n/copy"; "$tool" --no-model --to "$work/$n/copy" "$work/$n/film.mp4" > "$work/$n/film.txt"; copies=("$work/$n/copy/"*.mp4)
  $py Tests/Film/check_film.py "$copies[1]" "$work/$n/film.mp4.npz" || failed=1
done
echo "Films: $work"; exit ${failed:-0}
