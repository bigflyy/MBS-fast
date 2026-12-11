#!/usr/bin/env python3
"""Compare the worker requests of two fullauto runs kept with --fullauto-storage legacy.

Requests are matched by their command (thread options and the run's own folder
removed). For each matched pair it prints the largest difference of result.dat
(all 16 elements, scaled by M11 of the row) and of the analytic control table
(result_analytic_facets.tsv, relative), in the order the first run finished
them. Requests found in one run only are counted.

Usage: job_compare.py OUT_A OUT_B [TOP]
"""
import os
import sys

THREAD_OPTIONS = ("--threads", "--analytic-mean-threads", "--po-prepare-threads", "--orientation-chunk")


def key_of(folder, root):
    with open(os.path.join(folder, "command.args"), encoding="utf-8") as handle:
        parts = [line.rstrip("\n") for line in handle]
    out, skip = [], False
    for index, part in enumerate(parts):
        if skip:
            skip = False
            continue
        if part in THREAD_OPTIONS:
            skip = True
            continue
        if part == "--output":
            skip = True
            continue
        part = part.replace(root, "ROOT")
        if "/weights_" in part:
            part = "WEIGHTS"
        out.append(part)
    return "\n".join(out[1:])


def table(path, first_column_skip):
    rows = []
    if not os.path.exists(path):
        return rows
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            parts = line.split()
            try:
                values = [float(v) for v in parts]
            except ValueError:
                continue
            rows.append(values[first_column_skip:])
    return rows


def dat_difference(a, b):
    worst = 0.0
    for ra, rb in zip(a, b):
        scale = abs(ra[1]) or 1.0  # columns: weight, M11..M44 after the angle
        for x, y in zip(ra[1:], rb[1:]):
            worst = max(worst, abs(x - y) / scale)
    return worst if len(a) == len(b) else float("inf")


def control_difference(a, b):
    worst = 0.0
    for ra, rb in zip(a, b):
        for x, y in zip(ra[:8], rb[:8]):
            worst = max(worst, abs(x - y) / max(abs(x), abs(y), 1e-300))
    return worst if len(a) == len(b) else float("inf")


def jobs(out):
    root = os.path.abspath(out)
    base = os.path.join(out, "jobs")
    found = {}
    for name in os.listdir(base):
        folder = os.path.join(base, name)
        if os.path.exists(os.path.join(folder, "command.args")):
            found[key_of(folder, root)] = folder
    return found


def main():
    a, b = jobs(sys.argv[1]), jobs(sys.argv[2])
    top = int(sys.argv[3]) if len(sys.argv) > 3 else 15
    pairs = []
    for key, fa in a.items():
        fb = b.get(key)
        if fb is None:
            continue
        da = dat_difference(table(os.path.join(fa, "result", "result.dat"), 1), table(os.path.join(fb, "result", "result.dat"), 1))
        dc = control_difference(table(os.path.join(fa, "result", "result_analytic_facets.tsv"), 1),
                                table(os.path.join(fb, "result", "result_analytic_facets.tsv"), 1))
        stamp = os.path.getmtime(os.path.join(fa, "command.args"))
        pairs.append((stamp, da, dc, fa, key))
    print("matched %d, only in A %d, only in B %d" % (len(pairs), len(a) - len(pairs), len(b) - len(pairs)))
    pairs.sort()
    large = [p for p in pairs if p[1] > 1e-6 or p[2] > 1e-6]
    print("pairs with a difference above 1e-6: %d" % len(large))
    for stamp, da, dc, folder, key in large[:top]:
        words = key.split("\n")
        info = " ".join(w for w in words if w.startswith("--sobol") or w.isdigit())[:60]
        print("  dat %.2e  controls %.2e  %s  %s" % (da, dc, os.path.basename(folder), info))
    print("largest dat difference among all pairs: %.2e" % max(p[1] for p in pairs))
    print("largest control difference among all pairs: %.2e" % max(p[2] for p in pairs))


if __name__ == "__main__":
    main()
