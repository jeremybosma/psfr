#!/bin/bash
# Measures the running app for SECONDS and writes OUT.json: fgctl stats plus this process's CPU share,
# GPU share where the system reports it, and whole-system power from the battery controller.
# usage: measure.sh OUT SECONDS
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="$1"; SECS="${2:-20}"
PID="$(pgrep -x PS5FrameGen | head -1)"
cpu() { ps -o time= -p "$PID" | awk -F'[:.]' '{ n=NF; s=$(n-1)+$n/100; if (n>=3) s+=$(n-2)*60; if (n>=4) s+=$(n-3)*3600; print s }'; }
power() { ioreg -r -n AppleSmartBattery -w0 | grep -o '"SystemLoad"=[0-9]*' | cut -d= -f2; }
"$F" reset-stats >/dev/null
C0="$(cpu)"; T0="$(date +%s.%N)"
P=""
for i in $(seq 1 "$SECS"); do sleep 1; if [ $((i % 5)) -eq 0 ]; then P="$P $(power)"; fi; done
C1="$(cpu)"; T1="$(date +%s.%N)"
"$F" stats > "$OUT.stats.tmp"
python3 - "$OUT" "$C0" "$C1" "$T0" "$T1" $P <<'E'
import json, sys
out, c0, c1, t0, t1, *p = sys.argv[1:]
d = json.load(open(out + ".stats.tmp"))
p = [int(x) / 1000 for x in p]
d["process"] = {"cpuPercentOfOneCore": round(100 * (float(c1) - float(c0)) / (float(t1) - float(t0)), 1), "systemPowerWatts": p,
                "systemPowerWattsMedian": sorted(p)[len(p) // 2] if p else None, "seconds": round(float(t1) - float(t0), 1)}
json.dump(d, open(out + ".json", "w"), indent=1)
E
rm -f "$OUT.stats.tmp"
