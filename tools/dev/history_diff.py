#!/usr/bin/env python3
"""Compare the decisions recorded in two fullauto result folders.

Reads the parameter snapshots (event parameter_snapshot) of each folder's
fullauto_history.jsonl, keeps the last value of every file, and prints the
fields that differ. Fields that are plainly timings or process data are skipped.

Usage: history_diff.py OUT_A OUT_B
"""
import json
import sys

SKIP_WORDS = ("seconds", "elapsed", "pid", "time", "wall", "_mib", "budget_mb", "rss", "unix", "free", "available",
              "folder", "path", "hash", "nonce", "samples", "sequence")


def snapshots(folder):
    found = {}
    with open(folder + "/fullauto_history.jsonl", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            data = event.get("data") or {}
            if event.get("event") == "parameter_snapshot" and isinstance(data, dict):
                found[data.get("file")] = data.get("value")
    return found


def flatten(value, prefix=""):
    if isinstance(value, dict):
        for key, item in value.items():
            yield from flatten(item, prefix + "." + str(key))
    elif isinstance(value, list):
        for index, item in enumerate(value):
            yield from flatten(item, prefix + "[" + str(index) + "]")
    else:
        yield prefix, value


def main():
    a, b = snapshots(sys.argv[1]), snapshots(sys.argv[2])
    for name in sorted(set(a) | set(b), key=str):
        if name not in a or name not in b:
            print("only in one folder:", name)
            continue
        fa, fb = dict(flatten(a[name])), dict(flatten(b[name]))
        for key in sorted(set(fa) | set(fb)):
            if any(word in key.lower() for word in SKIP_WORDS):
                continue
            if fa.get(key) != fb.get(key):
                print("%s %s: %s | %s" % (name, key, str(fa.get(key))[:80], str(fb.get(key))[:80]))


if __name__ == "__main__":
    main()
