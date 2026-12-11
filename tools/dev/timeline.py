#!/usr/bin/env python3
"""Split the time of fullauto worker requests by MBSDEV_TIMELINE marks.

The file holds "pid monotonic_seconds label" lines from the controller (labels
c_*) and its workers (w_*, m_*, t_*); see src/DevTimeline.h. Prints, for the
controller and for the workers separately, the summed time between consecutive
marks of the same process, and the two hand-overs between them (controller sent
-> worker received, worker replied -> controller received), matched in order.

Usage: timeline.py FILE
"""
import sys
from collections import defaultdict


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    rows = []
    with open(sys.argv[1]) as handle:
        for line in handle:
            parts = line.split()
            if len(parts) == 3:
                rows.append((float(parts[1]), int(parts[0]), parts[2]))
    rows.sort()
    if not rows:
        print("no marks")
        return 1
    controller = {pid for _, pid, label in rows if label.startswith("c_")}
    streams = {"controller": [r for r in rows if r[1] in controller],
               "workers": [r for r in rows if r[1] not in controller]}
    span = rows[-1][0] - rows[0][0]
    print("marks %d, span %.2f s, controller pids %s, worker pids %d"
          % (len(rows), span, sorted(controller), len({r[1] for r in streams["workers"]})))
    for name, stream in streams.items():
        pairs = defaultdict(lambda: [0.0, 0, 0.0])
        last = {}
        for time, pid, label in stream:
            if pid in last:
                before_time, before_label = last[pid]
                cell = pairs[(before_label, label)]
                cell[0] += time - before_time
                cell[1] += 1
                cell[2] = max(cell[2], time - before_time)
            last[pid] = (time, label)
        print()
        print("%s: time between consecutive marks of one process" % name)
        print("  %10s %6s %9s %9s  %s" % ("total s", "count", "mean ms", "max ms", "from -> to"))
        for (a, b), (total, count, peak) in sorted(pairs.items(), key=lambda item: -item[1][0])[:30]:
            print("  %10.3f %6d %9.3f %9.1f  %s -> %s" % (total, count, 1000 * total / count, 1000 * peak, a, b))
    sent = [t for t, pid, label in rows if label == "c_sent"]
    received = [t for t, pid, label in rows if label == "w_recv"]
    replied = [t for t, pid, label in rows if label == "w_replied"]
    collected = [t for t, pid, label in rows if label == "c_received"]
    print()
    for title, a, b in (("controller sent -> worker received request", sent, received),
                        ("worker replied -> controller received result", replied, collected)):
        n = min(len(a), len(b))
        gaps = [b[i] - a[i] for i in range(n)]
        if gaps:
            print("%-46s %8.3f s over %d (mean %.3f ms, max %.1f ms)"
                  % (title, sum(gaps), n, 1000 * sum(gaps) / n, 1000 * max(gaps)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
