#!/bin/bash
# Sustained live run with the current settings: keeps a reversible stick pan going and writes one line per minute to
# OUTFILE (JSON lines): that minute's measurements (statistics are reset each minute, so a drift shows as a trend),
# audio counters, thermal state, power source, and whole-system power from the battery controller.
# The game must show something safe to pan for the whole run (the in-game map). With SOAK_INPUT=none it sends no input and only
# samples, for a run that something else is driving (scripts/live-drive.py); SOAK_APPEND=1 adds to OUTFILE instead of replacing it.
# usage: live-soak.sh OUTFILE [MINUTES] [left|right]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="${1:-$ROOT/evidence/live/soak.jsonl}"
MINUTES="${2:-5}"
STICK="${3:-left}"
SEQ="$(mktemp)"
python3 - "$STICK" > "$SEQ" <<'EOF'
import json, sys
# An even number of steps, so every sequence ends where it began.
steps = [{"at_ms": i * 2450, "ms": 2400, "stick": sys.argv[1], "x": 0.6 if i % 2 == 0 else -0.6, "y": 0} for i in range(12)]
print(json.dumps(steps))
EOF
PID="$(pgrep -x PS5FrameGen | head -1)"
cpu() { ps -o time= -p "$PID" | awk -F'[:.]' '{ n=NF; s=$(n-1)+$n/100; if (n>=3) s+=$(n-2)*60; if (n>=4) s+=$(n-3)*3600; print s }'; }
[ "${SOAK_APPEND:-0}" = 1 ] || : > "$OUT"
for ((i = 1; i <= MINUTES; i++)); do
  "$F" reset-stats >/dev/null
  # On the GTA map L3 recentres the view, which undoes any slow drift of the pan. Set SOAK_RECENTER=0 for other scenes.
  [ "${SOAK_INPUT:-pan}" = pan ] && [ "${SOAK_RECENTER:-1}" = 1 ] && "$F" press l3 100 >/dev/null && sleep 1
  C0="$(cpu)"; T0="$(date +%s)"
  if [ "${SOAK_INPUT:-pan}" = pan ]; then
    "$F" sequence "$SEQ" >/dev/null || { echo "input rejected at minute $i; stopping" >&2; break; }
    "$F" sequence "$SEQ" >/dev/null || { echo "input rejected at minute $i; stopping" >&2; break; }
  else
    sleep 58.8
  fi
  "$F" stats > "$OUT.stats"; "$F" status > "$OUT.status"
  W="$(ioreg -r -n AppleSmartBattery -w0 | grep -o '"SystemLoad"=[0-9]*' | cut -d= -f2)"
  python3 - "$OUT" "$i" "$C0" "$(cpu)" "$T0" "$(date +%s)" "${W:-0}" >> "$OUT" <<'EOF'
import json, sys
out, minute, c0, c1, t0, t1, w = sys.argv[1:]
s = json.load(open(out + ".stats"))["stats"]; st = json.load(open(out + ".status"))
q = lambda k, p: round(s.get(k, {}).get(p, 0), 1)
print(json.dumps({"minute": int(minute), "ended": int(t1), "shown_fps": s["presentedFPS"], "generated_fps": s["generatedFPS"],
  "interval_p50": q("presentIntervalMs", "p50"), "interval_p95": q("presentIntervalMs", "p95"),
  "off_cadence": s["presentIntervalOutliers"], "intervals": s["presentIntervalSamples"],
  "delay_p50": q("softwareDelayMs", "p50"), "delay_p95": q("softwareDelayMs", "p95"), "target_delay": round(s["targetDelayMs"], 1),
  "generation_p50": q("interpolationMs", "p50"), "generation_p95": q("interpolationMs", "p95"), "generated_late": s["generatedLate"],
  "queue_depth": s["queueDepth"], "dropped_late": s["droppedLate"], "dropped_overflow": s["droppedOverflow"], "frames_lost": s["networkFramesLost"],
  "audio_underruns": st["audio"]["underruns"], "audio_resyncs": st["audio"]["hardResyncs"], "audio_buffered_ms": round(st["audio"]["bufferedMs"], 1),
  "thermal": st.get("thermal_state"), "on_battery": st.get("on_battery"), "generation_speed": s.get("generationSpeed"),
  "system_watts": int(w) / 1000, "cpu_percent_of_one_core": round(100 * (float(c1) - float(c0)) / max(1, int(t1) - int(t0)), 1), "phase": st["phase"]}))
EOF
done
rm -f "$SEQ" "$OUT.stats" "$OUT.status"
echo "wrote $OUT"
