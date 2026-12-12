#!/usr/bin/env python3
"""Wall time, requests and worker seconds of each production round of a fullauto run.

Usage: round_spans.py OUT_FOLDER
"""
import json, sys
prev = None; reqs = 0; ws = 0.0
for line in open(sys.argv[1] + "/fullauto_history.jsonl"):
    try: e = json.loads(line)
    except ValueError: continue
    n = e.get("event"); t = e["elapsed_seconds"]
    if n == "allocation_checkpoint" and prev is None: prev = t
    if prev is None: continue
    if n == "worker_start": reqs += 1
    if n == "worker_complete": ws += e["data"].get("seconds", 0)
    if n == "round_decision":
        print("round %s ends %.2f s, took %.2f s wall, %d requests, %.2f worker-s" % (e["data"]["round"], t, t - prev, reqs, ws))
        prev = t; reqs = 0; ws = 0.0
print("end of run %.2f" % t)
