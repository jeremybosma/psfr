#!/usr/bin/env python3
"""Prints the headline measurements from one or more fgctl stats JSON files as a Markdown table."""
import json
import sys

rows = [
    ("Stream frames received / s", lambda s, a: f"{s['framesReceived'] / s['uptimeSeconds']:.1f}"),
    ("New pictures / s (detected)", lambda s, a: f"{s['framesDistinct'] / s['uptimeSeconds']:.1f}"),
    ("Generated frames / s", lambda s, a: f"{s['framesGenerated'] / s['uptimeSeconds']:.1f}"),
    ("Submitted for presentation / s", lambda s, a: f"{s['framesSubmitted'] / s['uptimeSeconds']:.1f}"),
    ("Confirmed on display / s", lambda s, a: f"{s['framesPresentedConfirmed'] / s['uptimeSeconds']:.1f}"),
    ("of which generated", lambda s, a: f"{s['framesPresentedGenerated'] / s['uptimeSeconds']:.1f}"),
    ("Display interval p50 / p95 / p99 / max (ms)", lambda s, a: "{p50:.1f} / {p95:.1f} / {p99:.1f} / {max:.1f}".format(**s['presentIntervalMs'])),
    ("Intervals off cadence", lambda s, a: f"{s['presentIntervalOutliers']} of {s['presentIntervalSamples']} ({100 * s['presentIntervalOutliers'] / max(1, s['presentIntervalSamples']):.0f}%)"),
    ("Generated late / skipped", lambda s, a: f"{s['generatedLate']} / {s['generatedFailed']}"),
    ("Dropped late / queue overflow", lambda s, a: f"{s['droppedLate']} / {s['droppedOverflow']}"),
    ("Frames lost on network / decode errors", lambda s, a: f"{s['networkFramesLost']} / {s['decodeErrors']}"),
    ("Generation time p50 / p95 (ms)", lambda s, a: "{p50:.1f} / {p95:.1f}".format(**s['interpolationMs'])),
    ("Decode time p50 (ms)", lambda s, a: f"{s['decodeMs']['p50']:.1f}"),
    ("Arrival jitter p50 / p95 (ms)", lambda s, a: "{p50:.1f} / {p95:.1f}".format(**s['arrivalJitterMs'])),
    ("Pacer delay target (ms)", lambda s, a: f"{s['targetDelayMs']:.1f}"),
    ("Software delay, arrival to display, p50 / p95 (ms)", lambda s, a: "{p50:.1f} / {p95:.1f}".format(**s['softwareDelayMs'])),
    ("Audio buffer / target (ms)", lambda s, a: f"{a['bufferedMs']:.0f} / {a['targetMs']:.0f}"),
    ("Audio underruns / hard resyncs", lambda s, a: f"{a['underruns']} / {a['hardResyncs']}"),
    ("Seconds measured", lambda s, a: f"{s['uptimeSeconds']:.1f}"),
]
files = sys.argv[1:]
data = [json.load(open(f)) for f in files]
names = [f.split('/')[-1].replace('stats_', '').replace('.json', '') for f in files]
print("| | " + " | ".join(names) + " |")
print("|---|" + "---|" * len(names))
for title, fn in rows:
    print(f"| {title} | " + " | ".join(fn(d['stats'], d['audio']) for d in data) + " |")
