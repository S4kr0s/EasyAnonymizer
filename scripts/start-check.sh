#!/bin/zsh
# Starts the finished app and runs the release build over example files. The unit tests only see the debug build:
# 0.1.0 passed them all and quit at every start, because GitHub's compiler made something else of the release build.
#   scripts/start-check.sh <EasyAnonymizer.app> [<anonymize>]
set -euo pipefail
APP=${1:A} ROOT=${0:A:h:h}; TOOL=${2:-}; cd "$ROOT"
die() { print -u2 "start-check: $*"; exit 1; }
open -g -j -n "$APP" || die "$APP can't be opened"
sleep 3; PID=$(pgrep -f "^$APP/Contents/MacOS/EasyAnonymizer" | head -1) || die "the app quit right after the start"
for i in {1..20}; do sleep 1; kill -0 $PID 2>/dev/null || die "the app quit after $((i + 3)) seconds"; done
kill $PID; echo "start-check: the app stays open"

[[ -n $TOOL ]] || { swift build -c release --arch arm64 --product anonymize 2>&1 | tail -1; TOOL=$(swift build -c release --arch arm64 --show-bin-path)/anonymize; }
OUT=$(mktemp -d); trap 'rm -rf "$OUT"' EXIT; n=0
# One of them is a picture, so text, faces and plates are looked for as well.
for f in docs/images/before-after.jpg docs/examples/*(.) Tests/Everyday/private/*(.); do
    "$TOOL" --no-model --to "$OUT" "$f" > "$OUT/.log" 2>&1 || die "$f: exit $? $(tail -3 "$OUT/.log")"; n=$((n + 1))
done
(( $(ls "$OUT" | wc -l) == n )) || die "$n files, but $(ls "$OUT" | wc -l) copies"
echo "start-check: $n files have a checked copy"
