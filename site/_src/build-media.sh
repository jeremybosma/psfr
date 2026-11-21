#!/bin/bash
# Renders the icons, the Open Graph images, the film (assets/psfr.mp4) and its poster from the templates in this folder.
# Needs: node 22 or later, ffmpeg, python3, and a Chromium binary (set CHROME, or install Playwright's chromium).
# Usage: ./_src/build-media.sh            (from site/)
set -euo pipefail
cd "$(dirname "$0")"
FFMPEG=${FFMPEG:-/opt/homebrew/bin/ffmpeg}
OUT=../assets
TMP=$(mktemp -d)
PORT=8765
python3 serve.py $PORT & SERVER=$!
trap 'kill $SERVER 2>/dev/null; rm -rf "$TMP"' EXIT
sleep 0.7
BASE=http://127.0.0.1:$PORT/_src

for pair in "og-home og" "og-gta og-gta-vi" "og-blog og-blog" "og-post-guide og-post-gta-vi-60-fps-mac" "og-post-explainer og-post-frame-generation"; do
  set -- $pair
  node render.mjs $BASE/$1.html "$TMP/$2.png" 1200 630
  "$FFMPEG" -loglevel error -y -i "$TMP/$2.png" -q:v 3 -pix_fmt yuvj420p "$OUT/$2.jpg"
done

# Icons, from the SVG drawing of the app icon (scripts/make-icon.swift in the repository is the original).
node render.mjs $BASE/apple-touch-icon.svg ../apple-touch-icon.png 180 180
for s in 16 32 48; do node render.mjs $BASE/favicon-small.svg "$TMP/ico$s.png" $s $s 1 0 transparent; done
python3 - "$TMP" ../favicon.ico <<'PY'
import struct, sys
tmp, out = sys.argv[1], sys.argv[2]
sizes = [16, 32, 48]
pngs = [open("%s/ico%d.png" % (tmp, s), "rb").read() for s in sizes]
head = struct.pack("<HHH", 0, 1, len(sizes))
offset = 6 + 16 * len(sizes)
for s, p in zip(sizes, pngs):
    head += struct.pack("<BBBBHHII", s, s, 0, 0, 1, 32, len(p), offset)
    offset += len(p)
open(out, "wb").write(head + b"".join(pngs))
PY

# Film: 13 s at 30 frames per second, one screenshot per frame, then H.264.
mkdir "$TMP/frames"
node frames.mjs $BASE/video.html "$TMP/frames" 13 30
"$FFMPEG" -loglevel error -y -framerate 30 -i "$TMP/frames/f%04d.png" -an -c:v libx264 -profile:v high -preset veryslow -crf 21 \
  -pix_fmt yuv420p -color_primaries bt709 -color_trc bt709 -colorspace bt709 -movflags +faststart "$OUT/psfr.mp4"
# Poster: the moment at 7.9 s (30 becomes 60).
"$FFMPEG" -loglevel error -y -i "$TMP/frames/f0237.png" -q:v 3 -pix_fmt yuvj420p "$OUT/psfr-poster.jpg"
ls -l ../favicon.ico ../apple-touch-icon.png "$OUT"/og*.jpg "$OUT"/psfr.mp4 "$OUT"/psfr-poster.jpg
