#!/usr/bin/env python3
"""Per-column relative differences of result_analytic_facets.tsv between two request folders.

Usage: control_columns.py JOB_A JOB_B
"""
import sys


def load(path):
    with open(path, encoding="utf-8") as handle:
        header = handle.readline().split()
        rows = [[float(v) for v in line.split()] for line in handle if line.strip()]
    return header, rows


ha, a = load(sys.argv[1] + "/result/result_analytic_facets.tsv")
hb, b = load(sys.argv[2] + "/result/result_analytic_facets.tsv")
assert ha == hb and len(a) == len(b)
for col, name in enumerate(ha):
    worst, where = 0.0, None
    for ra, rb in zip(a, b):
        x, y = ra[col], rb[col]
        d = abs(x - y) / max(abs(x), abs(y), 1e-300)
        if d > worst:
            worst, where = d, (ra[0], x, y)
    print("%-20s %.2e  %s" % (name, worst, where))
