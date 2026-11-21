#!/usr/bin/env python3
"""One line of presentation-path measurements per fgctl stats file."""
import json, sys
for p in sys.argv[1:]:
    s = json.load(open(p))["stats"]; r = lambda k, q="p50": round(s.get(k, {}).get(q, 0), 1)
    print(f"{p.split('/')[-1][:-5]:22s} shown {s['presentedFPS']:.0f} delay {r('softwareDelayMs')}/{r('softwareDelayMs','p95')} target {s['targetDelayMs']:.1f} lead {r('presentLeadMs')} "
          f"err {r('presentErrorMs')}/{r('presentErrorMs','p95')} commit>glass {r('commitToDisplayMs')}/{r('commitToDisplayMs','p95')} "
          f"interval {r('presentIntervalMs')}/{r('presentIntervalMs','p95')}/{r('presentIntervalMs','p99')} off {s['presentIntervalOutliers']}/{s['presentIntervalSamples']} gen {r('interpolationMs')}/{r('interpolationMs','p95')} late {s['generatedLate']} drop {s['droppedLate']}")
