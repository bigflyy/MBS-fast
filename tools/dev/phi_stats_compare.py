#!/usr/bin/env python3
"""Compare phi calibration statistics of two fullauto runs (plain Python, no numpy).

Each phi_candidate event in fullauto_history.jsonl carries the validation
statistics of one candidate (statistical95_scaled_M11, ratio95). They depend
only on the validation matrices and the fitted control weights, not on timing.
So a run with one shared request for all candidates (stage H) and a run with
one request per candidate must agree to rounding for every candidate that both
runs scored on the same depth, theta grid and calibration kind.

Usage: phi_stats_compare.py RUN_A_OUT RUN_B_OUT [TOLERANCE]
Prints one line per matched candidate and the largest relative difference.
With TOLERANCE, exits 1 (and prints FAIL) when no candidate matches, when a
statistic is finite in one run and missing in the other, or when a relative
difference exceeds TOLERANCE.
"""
import json
import os
import sys


def candidates(out):
    """(depth, theta_rows, working, pilot_count, phi, occurrence) -> statistics."""
    found = {}
    seen = {}
    for line in open(os.path.join(out, "fullauto_history.jsonl")):
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("event") != "phi_candidate":
            continue
        d = event.get("data") or {}
        key = (d.get("depth"), d.get("theta_rows"), d.get("working_recheck"), d.get("pilot_count"), d.get("phi"))
        seen[key] = seen.get(key, 0) + 1
        found[key + (seen[key],)] = tuple(float("nan") if v is None else float(v) for v in (d.get("statistical95_scaled_M11"), d.get("ratio95")))
    return found


def main():
    a, b = candidates(sys.argv[1]), candidates(sys.argv[2])
    worst = 0.0
    matched = 0
    mismatched_missing = 0
    for key in sorted(set(a) & set(b), key=str):
        diffs = []
        for x, y in zip(a[key], b[key]):
            if x != x or y != y:
                if (x != x) != (y != y):
                    mismatched_missing += 1
                continue
            diffs.append(abs(x - y) / max(abs(x), abs(y), 1e-300))
        d = max(diffs) if diffs else 0.0
        worst = max(worst, d)
        matched += 1
        print("depth=%s rows=%s working=%s count=%s phi=%s #%s: stat95 %.6g vs %.6g, ratio95 %.6g vs %.6g, rel diff %.3g"
              % (key + a[key][:1] + b[key][:1] + a[key][1:] + b[key][1:] + (d,)))
    only = len(set(a) ^ set(b))
    print("PHI_STATS matched=%d unmatched=%d missing_on_one_side=%d max_relative_difference=%.3g"
          % (matched, only, mismatched_missing, worst))
    if len(sys.argv) > 3:
        tolerance = float(sys.argv[3])
        if matched == 0 or mismatched_missing or not worst <= tolerance:
            print("PHI_STATS FAIL (tolerance %g)" % tolerance)
            sys.exit(1)
        print("PHI_STATS PASS (tolerance %g)" % tolerance)


if __name__ == "__main__":
    main()
