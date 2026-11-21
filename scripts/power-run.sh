#!/bin/bash
# Power and load per generation setting on a looping fixture. The battery controller's power figure updates
# slowly, so each setting settles for 30 s and is then sampled for 120 s.
# usage: power-run.sh OUTDIR
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"; OUT="$1"; mkdir -p "$OUT"
one() { sleep 30; "$ROOT/scripts/measure.sh" "$OUT/$1" 120; }
"$F" enhance off >/dev/null; one power_off
"$F" enhance on >/dev/null
for s in normal fast fastest; do "$F" set generation-speed "$s" >/dev/null; one "power_$s"; done
"$F" set generation-speed normal >/dev/null
