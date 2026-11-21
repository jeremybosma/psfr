#!/bin/bash
# Reconnects once per stream setting and runs the same stick pan twice on each, with the app's default processing.
# Writes OUTDIR/NAME_1.json, NAME_2.json and NAME_source.png. The game must show something safe to pan (the in-game map).
# usage: live-profiles.sh OUTDIR left|right NAME='{"height":720}' ...   (JSON fields: height, fps, codec, bitrate)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="$1"; STICK="$2"; shift 2
mkdir -p "$OUT"
SEQ="$(mktemp)"
cat > "$SEQ" <<EOF
[{"at_ms":0,"ms":2500,"stick":"$STICK","x":0.7,"y":0},{"at_ms":2700,"ms":2500,"stick":"$STICK","x":-0.7,"y":0},
 {"at_ms":5400,"ms":2500,"stick":"$STICK","x":0.7,"y":0},{"at_ms":8100,"ms":2500,"stick":"$STICK","x":-0.7,"y":0}]
EOF
DEFAULT='{"height":1080,"fps":60,"codec":"h264","bitrate":15000}'
for spec in "$@" "restore=$DEFAULT"; do
  name="${spec%%=*}"; json="${spec#*=}"
  "$F" raw "{\"cmd\":\"profile\",${DEFAULT:1:${#DEFAULT}-2}}" >/dev/null
  "$F" raw "{\"cmd\":\"profile\",${json:1:${#json}-2}}" >/dev/null
  "$F" disconnect >/dev/null; sleep 12
  "$F" connect >/dev/null
  for i in $(seq 1 20); do sleep 4; p=$("$F" status | grep '"phase"'); case "$p" in *connecting*|*ready*) ;; *) break;; esac; done
  if ! "$F" status | grep -q '"phase" : "streaming"'; then echo "$name: $("$F" status | grep '"detail"')"; sleep 20; continue; fi
  [ "$name" = restore ] && break
  sleep 5
  for pass in 1 2; do
    "$F" sequence "$SEQ" >/dev/null &
    sleep 0.3
    "$ROOT/scripts/measure.sh" "$OUT/${name}_$pass" 10
    wait
  done
  "$F" capture "$OUT/${name}_source.png" source >/dev/null
done
rm -f "$SEQ"
