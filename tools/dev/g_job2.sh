#!/bin/bash
# Stage G, job 2 (2026-12-11): whole runs, old default against the new default.
#   cfdef  previous build (~/mbs/cf), no thread option: one worker, fullauto's own threads
#   gwdef  new build (~/mbs/gw), no thread option: the automatic rule (two workers here)
#   gw1    new build with --fullauto-gpu-workers 1: same binary, one worker
# Then one droxtal round: the rule keeps droxtals on one worker (packet-hybrid tracing
# needs one), so gwx forces two workers to see whether that exclusion costs time.
# Usage: g_job2.sh [ROUNDS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rounds="${1:-5}"
export MBS_RUN_TIMEOUT=900
bash "$here/eval5.sh" gauto col5_e05 "$rounds" "cfdef=cf:MBS_E2E_THREADS=auto" "gwdef=gw:MBS_E2E_THREADS=auto" \
  "gw1=gw:MBS_E2E_THREADS=auto,MBS_E2E_EXTRA=--fullauto-gpu-workers 1"
bash "$here/eval5.sh" gdrox drox20_e10 1 "cfdef=cf:MBS_E2E_THREADS=auto" "gwdef=gw:MBS_E2E_THREADS=auto" \
  "gwx=gw:MBS_E2E_THREADS=auto,MBS_E2E_EXTRA=--fullauto-gpu-workers 2 --fullauto-dispatch-threads 4"
for v in cfdef gwdef gwx; do
  f=$(ls -d ~/mbs/runs/e2e_drox20_e10__*__gdrox_${v}_r1/out 2>/dev/null | head -1)
  [ -n "$f" ] && python3 - "$f" "$v" <<'PY'
import json, sys
out, name = sys.argv[1], sys.argv[2]
for line in open(out + "/fullauto_history.jsonl"):
    try:
        e = json.loads(line)
    except Exception:
        continue
    d = e.get("data") or {}
    if e.get("event") == "parameter_snapshot" and d.get("file") in ("trace_backend_calibration.json", "gpu_workers_decision.json"):
        print(name, d["file"], json.dumps(d.get("value"))[:400])
PY
done
echo G_JOB2_DONE
