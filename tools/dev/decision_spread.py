#!/usr/bin/env python3
"""Line up the timing-driven decisions of several fullauto runs of one command.

For each result folder prints one block: the depth search (forecast per passing
candidate, chosen depth), every phi calibration (candidate -> validation seconds
and projected score, chosen phi), the final level counts per seed and the number
of rounds and requests. Plain Python (WSL python3 has no numpy).

Usage: decision_spread.py OUT_FOLDER...
"""
import json
import os
import sys


def events(folder):
    with open(os.path.join(folder, "fullauto_history.jsonl"), encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            yield event.get("event"), event.get("data") or {}


def summary(folder):
    depth_costs, depth_chosen = [], None
    calibrations, current = [], None
    startup = []
    last_alloc, rounds, requests = None, 0, 0
    for name, data in events(folder):
        if name == "depth_candidate_cost":
            depth_costs.append("%s:%.2f" % (data.get("candidate"), data.get("forecast_worker_seconds") or -1))
        elif name == "physical_depth_selected":
            depth_chosen = data.get("target_depth")
        elif name == "startup_phi_candidate":
            startup.append("%s:%.2fs/%.0f" % (data.get("phi"), data.get("seconds", 0), data.get("forecast_score", 0)))
        elif name == "phi_candidate":
            key = (data.get("depth"), data.get("theta_rows"))
            if current is None or current["key"] != key or data.get("phi") in current["phi"]:
                current = {"key": key, "phi": {}}
                calibrations.append(current)
            current["phi"][data.get("phi")] = (data.get("validation_seconds", 0), data.get("projected_seconds", 0))
        elif name == "allocation_checkpoint":
            last_alloc = data
        elif name == "round_decision":
            rounds += 1
        elif name == "worker_start":
            requests += 1
    lines = ["  depth forecasts %s -> %s" % (" ".join(depth_costs), depth_chosen)]
    if startup:
        lines.append("  startup phi " + " ".join(startup))
    for c in calibrations:
        best = min(c["phi"].items(), key=lambda item: item[1][1])[0]
        parts = " ".join("%s:%.2fs/%.1f" % (p, v[0], v[1]) for p, v in sorted(c["phi"].items()))
        lines.append("  phi @depth %s rows %s: %s -> min score %s" % (c["key"][0], c["key"][1], parts, best))
    try:
        selected = json.load(open(os.path.join(folder, "calibration.json"))).get("selected_phi")
    except (OSError, ValueError):
        selected = None
    levels = []
    if last_alloc:
        for level in last_alloc.get("counts_by_level", []):
            levels.append("/".join("%dx%d" % (g["count_per_seed"], len(g["theta_indices"])) for g in level))
    lines.append("  final phi %s, levels [%s], rounds %d, requests %d" % (selected, " | ".join(levels), rounds, requests))
    return lines


def main():
    for folder in sys.argv[1:]:
        print(folder.rstrip("/").split("/")[-2] if folder.rstrip("/").endswith("out") else folder)
        try:
            print("\n".join(summary(folder)))
        except OSError as error:
            print("  unreadable:", error)


if __name__ == "__main__":
    main()
