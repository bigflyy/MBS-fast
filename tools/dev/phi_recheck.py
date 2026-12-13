#!/usr/bin/env python3
"""Offline look at the phi re-check of saved fullauto runs (plan 02 stage C1).

For each run folder: the first phi calibration (startup depth) and the working
re-check (chosen depth), each as candidate -> score or 'floor' (ruled out by the
score floor), plus the winner. Then a summary from the calibration.json
snapshots: how often the re-check winner differed from the first winner, and
what became of previous*2 when the first calibration's floor ruled it out.
Plain Python (WSL python3 has no numpy).

Usage: phi_recheck.py RUNS_ROOT
"""
import json
import os
import sys
from collections import Counter


def calibrations(path):
    out, current = [], None
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            name, data = event.get("event"), event.get("data") or {}
            if name not in ("phi_candidate", "phi_score_floor"):
                continue
            working = data.get("working_recheck")
            key = (data.get("depth"), data.get("theta_rows") if name == "phi_candidate" else None)
            phi = data.get("phi")
            if current is None or current["depth"] != data.get("depth") or phi in current["c"]:
                current = {"depth": data.get("depth"), "c": {}, "working": working, "rows": None}
                out.append(current)
            if name == "phi_candidate":
                current["rows"] = data.get("theta_rows")
                if working is not None:
                    current["working"] = working
                current["c"][phi] = ("score", data.get("projected_seconds"), data.get("validation_seconds"),
                                     data.get("candidate_resolved"))
            else:
                current["c"][phi] = ("floor", data.get("score_lower_bound"), data.get("incumbent_score"), None)
    return out


def winner(cal):
    scored = [(not v[3], v[1], p) for p, v in cal["c"].items() if v[0] == "score"]
    return min(scored)[2] if scored else None


def main():
    root = sys.argv[1]
    rows = []
    for dirpath, dirnames, filenames in os.walk(root, followlinks=True):
        if "fullauto_history.jsonl" in filenames:
            try:
                cals = calibrations(os.path.join(dirpath, "fullauto_history.jsonl"))
            except OSError:
                continue
            if len(cals) >= 1:
                rows.append((dirpath, cals))
    print()
    snapshot_summary([os.path.join(path, "fullauto_history.jsonl") for path, _ in rows])


def snapshot_summary(paths):
    """Count from the calibration.json snapshots the controller recorded: the
    first working re-check and the calibration right before it (its winner
    and floor results as the code saw them, ties included)."""
    stats, changes = Counter(), Counter()
    for path in paths:
        snaps = []
        for line in open(path, encoding="utf-8", errors="replace"):
            try:
                event = json.loads(line)
            except ValueError:
                continue
            data = event.get("data") or {}
            if event.get("event") != "parameter_snapshot" or data.get("file") != "calibration.json":
                continue
            value = data.get("value")
            if isinstance(value, dict) and "selected_phi" in value:
                snaps.append(value)
        pair = next(((snaps[i - 1], v) for i, v in enumerate(snaps)
                     if i and v.get("working_grid_recheck") and not snaps[i - 1].get("working_grid_recheck")), None)
        if pair is None:
            stats["no startup re-check"] += 1
            continue
        first, recheck = pair
        prev = first["selected_phi"]
        floored = {c["phi"] for c in first.get("phi_candidates", []) if "score_lower_bound" in c}
        seen = {c["phi"]: ("floor" if "score_lower_bound" in c else "score") for c in recheck.get("phi_candidates", [])}
        stats["runs with a startup re-check"] += 1
        if recheck["selected_phi"] != prev:
            changes["%s->%s" % (prev, recheck["selected_phi"])] += 1
        if prev * 2 in floored:
            stats["previous*2 floored first"] += 1
            stats["  then at the re-check: %s" % seen.get(prev * 2, "not a candidate")] += 1
            if recheck["selected_phi"] == prev * 2:
                stats["  and won the re-check"] += 1
    for key, value in sorted(stats.items()):
        print("%-45s %d" % (key, value))
    print("winner changes:", ", ".join("%s x%d" % item for item in sorted(changes.items())))

if __name__ == "__main__":
    main()
