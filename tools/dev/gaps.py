#!/usr/bin/env python3
"""Where a fullauto run spends the time that is not inside worker processing.

Reads OUT/fullauto_history.jsonl (best written with MBSDEV_LOG_ALL=1) and splits
the wall time into:
  - processing inside worker requests (trace+prepare, diffraction+controls,
    analytic setup),
  - "outside processing" of each request as the worker reports it (request
    start-up, output, transport),
  - controller gaps: from one worker_complete to the next worker_start, labelled
    by the events that fall inside the gap.

Usage: gaps.py OUT_DIR [TOP]
"""
import json
import sys
from collections import defaultdict
from pathlib import Path


def load(path):
    events = []
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            line = line.strip()
            if line:
                try:
                    events.append(json.loads(line))
                except ValueError:
                    pass
    return events


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    out = Path(sys.argv[1])
    top = int(sys.argv[2]) if len(sys.argv) > 2 else 15
    events = load(out / "fullauto_history.jsonl")
    if not events:
        print("no events")
        return 1
    total = events[-1]["elapsed_seconds"]
    # Requests may overlap (several workers); count wall time where none runs.
    running = 0
    last_complete = None
    gap_events = []
    gaps = []
    outside = 0.0
    outside_by_kind = defaultdict(float)
    count_by_kind = defaultdict(int)
    first_start = None
    for event in events:
        name = event.get("event", "")
        now = event["elapsed_seconds"]
        data = event.get("data", {}) or {}
        if name == "worker_start":
            if first_start is None:
                first_start = now
            if running == 0 and last_complete is not None:
                gaps.append((now - last_complete, last_complete, list(gap_events)))
            running += 1
            gap_events = []
        elif name == "worker_complete":
            running = max(0, running - 1)
            if running == 0:
                last_complete = now
                gap_events = []
            seconds = max(0.0, float(data.get("outside_processing_seconds", 0)))
            outside += seconds
            kind = "first of a worker" if seconds > 0.1 else "normal"
            outside_by_kind[kind] += seconds
            count_by_kind[kind] += 1
        elif running == 0:
            gap_events.append(name)
    gap_total = sum(g[0] for g in gaps)
    tail = total - (last_complete or total)
    print("total elapsed                  %8.2f s" % total)
    print("before the first request       %8.2f s" % (first_start or 0.0))
    print("controller gaps between reqs   %8.2f s  (%d gaps)" % (gap_total, len(gaps)))
    print("after the last request         %8.2f s" % tail)
    print("worker 'outside processing'    %8.2f s" % outside)
    for kind in outside_by_kind:
        print("  %-26s %8.2f s  (%d requests)" % (kind, outside_by_kind[kind], count_by_kind[kind]))
    by_label = defaultdict(lambda: [0.0, 0])
    for seconds, _, names in gaps:
        label = ",".join(sorted(set(names))) or "(no event)"
        by_label[label][0] += seconds
        by_label[label][1] += 1
    print()
    print("gap time by the events inside the gap:")
    for label, (seconds, count) in sorted(by_label.items(), key=lambda item: -item[1][0])[:top]:
        print("  %8.3f s %5d  %s" % (seconds, count, label[:150]))
    print()
    print("largest gaps:")
    for seconds, at, names in sorted(gaps, key=lambda g: -g[0])[:top]:
        print("  %8.3f s at %8.2f  %s" % (seconds, at, ",".join(names)[:150]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
