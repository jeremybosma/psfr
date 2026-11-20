#!/bin/bash
# Sustained live run: keeps a reversible pan going and samples the measurements every 30 s without resetting them,
# so queue growth, audio drift, or a rising delay would show up as a trend.
# usage: live-soak.sh OUTFILE [MINUTES] [left|right]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="${1:-$ROOT/evidence/live/soak.jsonl}"
MINUTES="${2:-5}"
STICK="${3:-left}"
SEQ="$(mktemp)"
python3 - "$STICK" > "$SEQ" <<'EOF'
import json, sys
steps = [{"at_ms": i * 2500, "ms": 2500, "stick": sys.argv[1], "x": 0.6 if i % 2 == 0 else -0.6, "y": 0} for i in range(12)]
print(json.dumps(steps))
EOF
: > "$OUT"
"$F" enhance on >/dev/null
"$F" set pacing smooth >/dev/null
sleep 2
"$F" reset-stats >/dev/null
for ((i = 0; i < MINUTES * 2; i++)); do
  "$F" sequence "$SEQ" >/dev/null || { echo "input rejected; stopping" >&2; break; }
  "$F" stats | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)))" >> "$OUT"
done
rm -f "$SEQ"
echo "wrote $OUT"
