#!/usr/bin/env python3
"""Show why requests of two legacy-storage runs do not match: for the earliest unmatched request of
run A, print the request of run B with the same seed line whose command differs least, and the
differing lines. Uses job_compare.key_of.

Usage: job_unmatched.py OUT_A OUT_B [N]
"""
import difflib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from job_compare import jobs  # noqa: E402

a, b = jobs(sys.argv[1]), jobs(sys.argv[2])
n = int(sys.argv[3]) if len(sys.argv) > 3 else 3
only_a = sorted((os.path.getmtime(os.path.join(f, "command.args")), k, f) for k, f in a.items() if k not in b)
only_b = [k for k in b if k not in a]
for stamp, key, folder in only_a[:n]:
    best = min(only_b, key=lambda k: -difflib.SequenceMatcher(None, key, k).ratio())
    print("== A", os.path.basename(folder), "vs B", os.path.basename(b[best]))
    for line in difflib.unified_diff(key.split("\n"), best.split("\n"), lineterm="", n=0):
        if not line.startswith(("---", "+++", "@@")):
            print("  ", line)
