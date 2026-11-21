#!/bin/bash
# Runs the same reversible stick pan once per configuration on the live session and writes OUTDIR/NAME.json for each
# (fgctl stats plus CPU and system power). The game must already show something safe to pan.
# usage: live-matrix.sh OUTDIR left|right NAME=key:value,key:value ...
#   keys: enhance on|off, generation on|off, pacing smooth|responsive, speed normal|fast|fastest, choose N, scale S, output 60|120, scaling sharp|standard
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="$1"; STICK="$2"; shift 2
mkdir -p "$OUT"
SEQ="$(mktemp)"
cat > "$SEQ" <<EOF
[{"at_ms":0,"ms":2500,"stick":"$STICK","x":0.7,"y":0},{"at_ms":2700,"ms":2500,"stick":"$STICK","x":-0.7,"y":0},
 {"at_ms":5400,"ms":2500,"stick":"$STICK","x":0.7,"y":0},{"at_ms":8100,"ms":2500,"stick":"$STICK","x":-0.7,"y":0}]
EOF
apply() {
  case "$1" in
    enhance) "$F" enhance "$2" >/dev/null ;;
    generation) "$F" set generation "$2" >/dev/null ;;
    pacing) "$F" set pacing "$2" >/dev/null ;;
    speed) "$F" set generation-speed "$2" >/dev/null ;;
    choose) "$F" set present-choose-after "$2" >/dev/null ;;
    scale) "$F" set inference-scale "$2" >/dev/null ;;
    output) "$F" set output-fps "$2" >/dev/null ;;
    scaling) "$F" set scaling "$2" >/dev/null ;;
  esac
}
for spec in "$@"; do
  name="${spec%%=*}"; rest="${spec#*=}"
  IFS=',' read -ra pairs <<< "$rest"
  for kv in "${pairs[@]}"; do apply "${kv%%:*}" "${kv#*:}"; done
  sleep 3
  "$F" sequence "$SEQ" >/dev/null &
  sleep 0.3
  "$ROOT/scripts/measure.sh" "$OUT/$name" 10
  wait
done
rm -f "$SEQ"
