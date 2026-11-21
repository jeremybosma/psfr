#!/bin/bash
# Measures synthetic-input-to-picture time N times on the live session and prints the samples and their summary.
# The game must show a still picture that a stick moves at once (the in-game map works). Each sample deflects the
# stick for 300 ms and then deflects it the other way, so the view ends where it started.
# usage: latency.sh OUT.json [N] [left|right]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
F="$ROOT/.build/release/fgctl"
OUT="$1"; N="${2:-20}"; SIDE="${3:-left}"
: > "$OUT.tmp"
for i in $(seq 1 "$N"); do
  x=0.8; if [ $((i % 2)) -eq 0 ]; then x=-0.8; fi
  "$F" raw "{\"cmd\":\"latency\",\"side\":\"$SIDE\",\"x\":$x,\"ms\":300}" | tr -d '\n' >> "$OUT.tmp"; echo >> "$OUT.tmp"
  sleep 1.6
done
python3 - "$OUT" <<'E'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1] + ".tmp") if l.strip()]
ok = [r for r in rows if r.get("ok")]
def q(k):
    v = sorted(r[k] for r in ok if k in r)
    return {"n": len(v), "min": round(v[0], 1), "p50": round(v[len(v) // 2], 1), "p90": round(v[int(len(v) * 0.9)], 1), "max": round(v[-1], 1)} if v else None
s = {"samples": rows, "input_to_decoded_ms": q("input_to_decoded_ms"), "input_to_display_ms": q("input_to_display_ms"), "failed": len(rows) - len(ok)}
json.dump(s, open(sys.argv[1], "w"), indent=1)
print(json.dumps({k: s[k] for k in ("input_to_decoded_ms", "input_to_display_ms", "failed")}))
E
rm -f "$OUT.tmp"
