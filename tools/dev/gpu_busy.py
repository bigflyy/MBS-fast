#!/usr/bin/env python3
"""Share of time the GPU was busy during a fullauto run, overall and per stage.

SAMPLES is nvidia-smi output (--query-gpu=timestamp,utilization.gpu,memory.used
--format=csv,noheader,nounits -lms 100). OUT is the run's result folder; its
fullauto_history.jsonl gives the run's time span (unix_seconds) and the stage
of each moment, with the stage markers of history_profile.py. utilization.gpu
is the percentage of the last sample period in which a kernel ran.

Usage: gpu_busy.py SAMPLES OUT
"""
import json
import sys
import time
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from history_profile import STAGE_MARKERS  # noqa: E402


def read_samples(path):
    samples = []
    for line in open(path, encoding="utf-8", errors="replace"):
        parts = [p.strip() for p in line.split(",")]
        if len(parts) < 3:
            continue
        try:
            moment = datetime.strptime(parts[0], "%Y/%m/%d %H:%M:%S.%f")
            samples.append((time.mktime(moment.timetuple()) + moment.microsecond / 1e6, float(parts[1]), float(parts[2])))
        except ValueError:
            continue
    return samples


def read_stages(out):
    marks, first, last = [], None, None
    stage = "startup"
    for line in open(Path(out) / "fullauto_history.jsonl", encoding="utf-8", errors="replace"):
        try:
            event = json.loads(line)
        except ValueError:
            continue
        moment = event.get("unix_seconds")
        if moment is None:
            continue
        first = moment if first is None else first
        last = moment
        name = event.get("event")
        if name in STAGE_MARKERS and STAGE_MARKERS[name] != stage:
            stage = STAGE_MARKERS[name]
            marks.append((moment, stage))
    return [(first, "startup")] + marks, first, last


def main():
    samples = read_samples(sys.argv[1])
    marks, first, last = read_stages(sys.argv[2])
    inside = [s for s in samples if first <= s[0] <= last]
    if not inside:
        print("no samples inside the run (clock mismatch?)")
        return
    per_stage = {}
    order = []
    for moment, busy, _ in inside:
        stage = "startup"
        for mark_time, mark_stage in marks:
            if mark_time <= moment:
                stage = mark_stage
        if stage not in per_stage:
            per_stage[stage] = []
            order.append(stage)
        per_stage[stage].append(busy)
    total = [s[1] for s in inside]
    print("  run %.1f s, %d samples, GPU busy mean %.0f%%, samples at 0%%: %.0f%%, peak memory %.0f MiB"
          % (last - first, len(inside), sum(total) / len(total), 100.0 * sum(1 for b in total if b == 0) / len(total),
             max(s[2] for s in inside)))
    for stage in order:
        values = per_stage[stage]
        print("    %-22s %5.1f s  GPU busy mean %3.0f%%" % (stage, len(values) * 0.1, sum(values) / len(values)))


if __name__ == "__main__":
    main()
