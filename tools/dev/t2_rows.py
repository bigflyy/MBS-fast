#!/usr/bin/env python3
"""Commands of the few-theta-row production requests of a fullauto run.

Needs a run with --fullauto-storage legacy (request folders with command.args
stay on disk). For every request with at most 8 theta rows after the first
`allocation_checkpoint` event, prints its arguments that matter for the work
(Sobol prefix, depths, theta angles, special options), grouped by identical
argument sets, plus the events logged just before the first request of each
group. One wide request is printed too, for comparison.

Usage: t2_rows.py OUT_FOLDER
"""
import json
import os
import sys
from collections import OrderedDict

SKIP = {"--threads", "--output", "--analytic-mean-cache", "--analytic-mean-reference-grid", "--analytic-control-weights",
        "--analytic-mean-threads", "--orientation-chunk", "--close"}


def arguments(folder):
    path = os.path.join(folder, "command.args")
    if not os.path.exists(path):
        return None
    lines = open(path, encoding="utf-8", errors="replace").read().split("\n")[1:]
    out, i = [], 0
    while i < len(lines):
        word = lines[i]
        if not word:
            i += 1
            continue
        values = []
        j = i + 1
        while j < len(lines) and lines[j] and not lines[j].startswith("--"):
            values.append(lines[j])
            j += 1
        if word == "--theta-grid-file" and values and os.path.exists(values[0]):
            angles = [l.split()[0] for l in open(values[0]) if l.strip() and not l.startswith("#")]
            values = ["%d angles: %s" % (len(angles), " ".join(angles[:6]) + (" ..." if len(angles) > 6 else ""))]
        if word not in SKIP:
            out.append(word + " " + " ".join(values))
        i = j
    return out


def main():
    out = sys.argv[1]
    events, production = [], False
    groups = OrderedDict()
    wide_shown = False
    for line in open(os.path.join(out, "fullauto_history.jsonl"), encoding="utf-8", errors="replace"):
        try:
            event = json.loads(line)
        except ValueError:
            continue
        name, data = event.get("event"), event.get("data") or {}
        if name == "allocation_checkpoint":
            production = True
        if name not in ("worker_start", "worker_complete", "parameter_snapshot", "worker_dispatch_summary"):
            events.append("%.2f %s" % (event.get("elapsed_seconds", 0), name))
            events = events[-6:]
        if not production or name != "worker_start":
            continue
        rows = data.get("theta_rows", 0)
        args = arguments(data.get("folder", ""))
        if args is None:
            continue
        if rows > 8:
            if not wide_shown:
                print("wide request (%d rows, count %s):\n  %s" % (rows, data.get("count"), "\n  ".join(args)))
                wide_shown = True
            continue
        key = tuple(a for a in args if not a.startswith("--sobol-seed"))
        group = groups.setdefault(key, {"n": 0, "seeds": [], "before": list(events), "at": event.get("elapsed_seconds")})
        group["n"] += 1
        group["seeds"] += [a for a in args if a.startswith("--sobol-seed")]
    for key, group in groups.items():
        print("\n%d requests from %.2f s; events before: %s" % (group["n"], group["at"], ", ".join(group["before"])))
        print("  " + "\n  ".join(key))
        print("  seeds: " + "; ".join(group["seeds"][:10]))


if __name__ == "__main__":
    main()
