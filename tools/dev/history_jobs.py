#!/usr/bin/env python3
"""Group the worker requests of a fullauto run by their shape and show which
shapes cost the most time. Also prints the command file of the most expensive
request of each of the top groups, so it can be replayed as a stand-alone run.

Usage: history_jobs.py OUT_DIR [TOP]
"""
import json
import sys
from collections import defaultdict
from pathlib import Path


def main():
    out = Path(sys.argv[1])
    top = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    starts = {}
    groups = defaultdict(lambda: dict(seconds=0.0, trace=0.0, diff=0.0, jobs=0, orient=0, worst=(0.0, "")))
    with open(out / "fullauto_history.jsonl", "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            data = event.get("data", {}) or {}
            if event.get("event") == "worker_start":
                starts[data.get("folder")] = data
            elif event.get("event") == "worker_complete":
                begun = starts.get(data.get("folder"))
                if not begun:
                    continue
                key = (begun.get("count"), begun.get("theta_rows"), begun.get("phi"), begun.get("depth"),
                       begun.get("paired_depth"), begun.get("pipeline"), begun.get("threads"), begun.get("chunk"))
                group = groups[key]
                seconds = float(data.get("seconds", 0))
                group["seconds"] += seconds
                group["trace"] += float(data.get("trace_prepare_seconds", 0))
                group["diff"] += float(data.get("diffraction_and_controls_seconds", 0))
                group["jobs"] += 1
                group["orient"] += int(begun.get("count", 0))
                if seconds > group["worst"][0]:
                    group["worst"] = (seconds, data.get("folder", ""))
    total = sum(group["seconds"] for group in groups.values()) or 1.0
    print("%7s %5s %4s %3s %3s %5s %3s %5s | %5s %9s %6s %8s %9s  us/(orient*row*phi)" % (
        "count", "rows", "phi", "n", "pn", "pipe", "thr", "chunk", "jobs", "seconds", "share", "trace", "diffr"))
    ranked = sorted(groups.items(), key=lambda item: -item[1]["seconds"])
    for key, group in ranked[:top]:
        count, rows, phi, depth, paired, pipeline, threads, chunk = key
        work = max(1, group["orient"] * int(rows or 1) * int(phi or 1))
        print("%7s %5s %4s %3s %3s %5s %3s %5s | %5d %9.1f %5.1f%% %8.1f %9.1f  %.3f" % (
            count, rows, phi, depth, paired, pipeline, threads, chunk, group["jobs"], group["seconds"],
            100.0 * group["seconds"] / total, group["trace"], group["diff"], 1e6 * group["diff"] / work))
    for key, group in ranked[:3]:
        folder = group["worst"][1]
        print("--- most expensive request of group %s: %.1f s, %s" % (key, group["worst"][0], folder))
        command = Path(folder) / "command.args"
        if command.exists():
            print(" ".join(command.read_text(errors="replace").split("\n")))
        else:
            print("(no command.args on disk)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
