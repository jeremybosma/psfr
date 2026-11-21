#!/usr/bin/env python3
"""Prints the key measurements of one or more fgctl stats files, one line each."""
import json, sys
for path in sys.argv[1:]:
    d = json.load(open(path)); s = d["stats"]
    g = lambda k: s.get(k, {})
    n = max(1, s["presentIntervalSamples"])
    print(f"{path.split('/')[-1].replace('.json',''):28s} shown {s['presentedFPS']:5.1f}/s gen {s['generatedFPS']:4.1f}/s  "
          f"interval p50 {g('presentIntervalMs').get('p50',0):5.1f} p95 {g('presentIntervalMs').get('p95',0):5.1f}  off {100*s['presentIntervalOutliers']/n:4.1f}%  "
          f"delay p50 {g('softwareDelayMs').get('p50',0):5.1f} p95 {g('softwareDelayMs').get('p95',0):5.1f}  target {s['targetDelayMs']:5.1f}  "
          f"gen p50 {g('interpolationMs').get('p50',0):4.1f} p95 {g('interpolationMs').get('p95',0):4.1f} (prep {g('interpolationPrepareMs').get('p50',0):3.1f} model {g('interpolationModelMs').get('p50',0):4.1f})  "
          f"lead p50 {g('presentLeadMs').get('p50',0):4.1f}  err p50 {g('presentErrorMs').get('p50',0):5.1f} p95 {g('presentErrorMs').get('p95',0):5.1f}  "
          f"late {s['generatedLate']}/{s['generatedFailed']} dropped {s['droppedLate']}")
