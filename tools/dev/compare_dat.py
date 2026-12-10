#!/usr/bin/env python3
"""Compare two Mueller matrix result files (result.dat of a worker request).

Each data row is: theta, weight, then 16 matrix elements M11..M44.
Prints the largest difference of any element, scaled by the reference M11 of
the same row, and the largest relative difference of M11 itself.

Usage: compare_dat.py REFERENCE.dat CANDIDATE.dat [LIMIT]
Exit code 1 when the scaled difference exceeds LIMIT (default: no limit).
"""
import sys


def load(path):
    rows = []
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            parts = line.split()
            if len(parts) < 18:
                continue
            try:
                values = [float(part) for part in parts[:18]]
            except ValueError:
                continue  # header line
            rows.append(values)
    return rows


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    reference = load(sys.argv[1])
    candidate = load(sys.argv[2])
    limit = float(sys.argv[3]) if len(sys.argv) > 3 else None
    if len(reference) != len(candidate) or not reference:
        print("ROW COUNT DIFFERS: %d vs %d" % (len(reference), len(candidate)))
        return 1
    worst_scaled = 0.0
    worst_where = None
    worst_m11 = 0.0
    for ref, cand in zip(reference, candidate):
        if abs(ref[0] - cand[0]) > 1e-9:
            print("THETA DIFFERS: %r vs %r" % (ref[0], cand[0]))
            return 1
        m11 = abs(ref[2])
        if m11 <= 0.0:
            continue
        worst_m11 = max(worst_m11, abs(cand[2] - ref[2]) / m11)
        for index in range(2, 18):
            scaled = abs(cand[index] - ref[index]) / m11
            if scaled > worst_scaled:
                worst_scaled = scaled
                worst_where = (ref[0], "M%d%d" % ((index - 2) // 4 + 1, (index - 2) % 4 + 1))
    print("rows=%d max|dMij|/M11=%.3e at theta=%s %s   max|dM11|/M11=%.3e" % (
        len(reference), worst_scaled, worst_where[0] if worst_where else "-",
        worst_where[1] if worst_where else "-", worst_m11))
    if limit is not None and worst_scaled > limit:
        print("FAIL: above limit %.3e" % limit)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
