#!/usr/bin/env python3
"""Summarize where a fullauto run spent its wall time.

Reads OUT/fullauto_history.jsonl (one JSON event per line, written by the
fullauto controller) and prints:
  - total elapsed time and the time spent inside worker requests,
  - the same split per controller stage (a stage starts at each marker event;
    stages can interleave, so each stage's wall time is the sum of the
    intervals spent under its label),
  - worker totals: requests, orientations, trace and diffraction seconds.

Usage: history_profile.py OUT_DIR [--events] [--jobs]
"""
import json
import sys
from collections import OrderedDict, defaultdict
from pathlib import Path

# Events that mark the beginning of a new controller stage.
STAGE_MARKERS = {
    "depth_candidate": "depth search",
    "physical_depth_selected": "after depth selection",
    "analytic_mean_pilot": "analytic controls",
    "dense_theta_pilot_work_budget": "theta pilot",
    "kernel_selection": "kernel selection",
    "phi_candidate": "phi selection",
    "startup_phi_candidate": "phi selection",
    "resource_candidate": "resource tuning",
    "final_resource_calibration": "resource tuning",
    "cutoff_correction_start": "production",
    "round_decision": "production",
    "multilevel_definition": "startup tuning",
}


def load(path):
    events = []
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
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
    show_events = "--events" in sys.argv
    show_jobs = "--jobs" in sys.argv
    events = load(out / "fullauto_history.jsonl")
    if not events:
        print("no events")
        return 1
    total = events[-1]["elapsed_seconds"]
    stage = "startup"
    stage_first = OrderedDict()
    stage_last = {}
    stage_worker = defaultdict(float)
    stage_jobs = defaultdict(int)
    stage_orient = defaultdict(int)
    stage_wall = defaultdict(float)
    previous_time = 0.0
    starts = {}
    worker = dict(seconds=0.0, trace=0.0, diffraction=0.0, outside=0.0, setup=0.0,
                  requests=0, orientations=0, rows=0, checkpoint=0.0, callback=0.0)
    counts = defaultdict(int)
    job_rows = []
    for event in events:
        name = event.get("event", "")
        counts[name] += 1
        data = event.get("data", {}) or {}
        now = event["elapsed_seconds"]
        # The interval up to this event belongs to the label that was current.
        stage_wall[stage] += now - previous_time
        previous_time = now
        if name in STAGE_MARKERS and STAGE_MARKERS[name] != stage:
            stage = STAGE_MARKERS[name]
        stage_first.setdefault(stage, now)
        stage_last[stage] = now
        if name == "worker_start":
            starts[data.get("folder")] = data
        elif name == "worker_complete":
            begun = starts.get(data.get("folder"), {})
            seconds = float(data.get("seconds", 0))
            worker["seconds"] += seconds
            worker["trace"] += float(data.get("trace_prepare_seconds", 0))
            worker["diffraction"] += float(data.get("diffraction_and_controls_seconds", 0))
            worker["outside"] += max(0.0, float(data.get("outside_processing_seconds", 0)))
            worker["setup"] += float(data.get("analytic_setup_seconds", 0))
            worker["requests"] += 1
            worker["orientations"] += int(begun.get("count", 0))
            worker["rows"] += int(begun.get("theta_rows", 0))
            stage_worker[stage] += seconds
            stage_jobs[stage] += 1
            stage_orient[stage] += int(begun.get("count", 0))
            job_rows.append((now, stage, seconds, begun.get("count", 0), begun.get("theta_rows", 0),
                             begun.get("phi", 0), begun.get("depth", 0), begun.get("paired_depth", 0),
                             float(data.get("trace_prepare_seconds", 0)),
                             float(data.get("diffraction_and_controls_seconds", 0)),
                             float(data.get("outside_processing_seconds", 0))))
        elif name == "worker_dispatch_summary":
            worker["checkpoint"] += float(data.get("checkpoint_seconds", 0))
            worker["callback"] += float(data.get("callback_seconds", 0))
    print("total elapsed            %10.2f s" % total)
    print("inside worker requests   %10.2f s  (%d requests, %d orientations, %d theta rows)"
          % (worker["seconds"], worker["requests"], worker["orientations"], worker["rows"]))
    print("  trace+prepare          %10.2f s" % worker["trace"])
    print("  diffraction+controls   %10.2f s" % worker["diffraction"])
    print("  analytic setup         %10.2f s" % worker["setup"])
    print("  outside processing     %10.2f s  (request start-up, output, transport)" % worker["outside"])
    print("controller commit        %10.2f s  (checkpoint %.2f, callbacks %.2f)"
          % (worker["checkpoint"] + worker["callback"], worker["checkpoint"], worker["callback"]))
    print("not in a worker request  %10.2f s" % (total - worker["seconds"]))
    print()
    # Before 2026-12-13 the wall column ran from a stage's first event to the
    # next new stage's first event, which misplaced interleaved stages (4.2 s of
    # phi selection showed up as "analytic controls" with no worker requests).
    stage_wall[stage] += total - previous_time
    print("%-24s %9s %9s %7s %12s" % ("stage (time under label)", "wall s", "worker s", "jobs", "orientations"))
    for name in stage_first:
        print("%-24s %9.2f %9.2f %7d %12d" % (name, stage_wall[name], stage_worker[name], stage_jobs[name], stage_orient[name]))
    if show_events:
        print()
        for name, count in sorted(counts.items(), key=lambda item: -item[1]):
            print("%6d %s" % (count, name))
    if show_jobs:
        print()
        print("%9s %-18s %8s %7s %5s %4s %3s %3s %8s %8s %8s" % (
            "at", "stage", "seconds", "count", "rows", "phi", "n", "pn", "trace", "diffr", "outside"))
        for row in job_rows:
            print("%9.2f %-18s %8.3f %7d %5d %4d %3d %3d %8.3f %8.3f %8.3f" % row)
    return 0


if __name__ == "__main__":
    sys.exit(main())
