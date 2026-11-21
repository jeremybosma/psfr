#!/bin/bash
# Live comparison on the paired PS5: the same reversible pan with frame generation off, with only the jitter buffer
# (real frames paced, nothing generated), on (smooth), and on (responsive).
# Run it with the game showing something safe to pan, such as the pause-menu map (left stick) or free roam (right stick).
# usage: live-compare.sh OUTDIR [left|right]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="${1:-$ROOT/evidence/live}"
STICK="${2:-left}"
mkdir -p "$OUT"
SEQ="$(mktemp)"
cat > "$SEQ" <<EOF
[{"at_ms":0,"ms":2500,"stick":"$STICK","x":0.7,"y":0},{"at_ms":2700,"ms":2500,"stick":"$STICK","x":-0.7,"y":0},
 {"at_ms":5400,"ms":2500,"stick":"$STICK","x":0.7,"y":0},{"at_ms":8100,"ms":2500,"stick":"$STICK","x":-0.7,"y":0}]
EOF
run() { # name enhance pacing [generation]
  "$F" set pacing "$3" >/dev/null
  "$F" set generation "${4:-on}" >/dev/null
  "$F" enhance "$2" >/dev/null
  sleep 3
  "$F" reset-stats >/dev/null
  "$F" sequence "$SEQ" >/dev/null &
  sleep 5
  [ "$2" = on ] && [ "${4:-on}" = on ] && "$F" capture "$OUT/generated_$1.png" generated >/dev/null || true
  wait
  "$F" stats > "$OUT/stats_$1.json"
}
run off off smooth
run buffer_only on smooth off
run on_smooth on smooth
run on_responsive on responsive
"$F" set pacing smooth >/dev/null
"$F" set generation on >/dev/null
rm -f "$SEQ"
echo "wrote $OUT/stats_{off,buffer_only,on_smooth,on_responsive}.json"
