#!/bin/bash
# Stage G, job 1 (2026-12-11): build the automatic two-GPU-worker rule into
# ~/mbs/gw (double-single and FP64) and check that the rule decides as meant.
#   a) no thread option: expect 2 workers (gpu_workers_decision.json)
#   b) --fullauto-gpu-workers 1 and --threads 4: expect one worker, no decision file
#   c) a checkpointed run started again in the same folder: the saved decision is reused
#   d) FP64 fixed case: gw with --threads 4 (one worker) and gw default (two workers)
#      against the previous build ~/mbs/cf with --threads 4
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$here/wsl_build.sh" gw gpu32ds 8 > ~/mbs/gw_build_gpu32ds.log 2>&1 || { tail -30 ~/mbs/gw_build_gpu32ds.log; exit 1; }
bash "$here/wsl_build.sh" gw gpu64 8 > ~/mbs/gw_build_gpu64.log 2>&1 || { tail -30 ~/mbs/gw_build_gpu64.log; exit 1; }
tail -1 ~/mbs/gw_build_gpu32ds.log; tail -1 ~/mbs/gw_build_gpu64.log
ds=gpu/bin/mbs_po_gpu_float_ds; f64=gpu/bin/mbs_po_gpu_double
show() { # folder: decision file and worker slots from the history
  local out="$1"
  echo "  decision file: $(tr '\n' ' ' < "$out/gpu_workers_auto_v1.txt" 2>/dev/null || echo none)"
  python3 - "$out" <<'PY'
import json, sys, os
out = sys.argv[1]
slots = set(); decision = None
for name in ("fullauto_history.jsonl", "run.log"):
    p = os.path.join(out, name)
    if not os.path.exists(p):
        continue
    for line in open(p):
        try:
            e = json.loads(line)
        except Exception:
            continue
        d = e.get("data") or {}
        if e.get("event") == "worker_start" and isinstance(d, dict):
            slots.add((d.get("gpu"), d.get("pid"), d.get("workers_on_gpu"), d.get("host_budget_mb"), d.get("gpu_memory_fraction"), d.get("threads"), d.get("prepare_threads")))
        if e.get("event") == "parameter_snapshot" and isinstance(d, dict) and d.get("file") == "gpu_workers_decision.json":
            decision = d.get("value")
print("  decision:", json.dumps(decision))
print("  worker processes:", len({s[1] for s in slots}),
      "(gpu, pid, workers_on_gpu, host_budget_mb, gpu_fraction, threads, prepare_threads):", sorted(slots, key=str)[:6])
PY
}
export MBS_RUN_TIMEOUT=900
echo "== a) default, no --threads"
MBS_E2E_THREADS=auto MBS_E2E_TAG=ga bash "$here/e2e_fullauto.sh" col2_e10 "gw:$ds" | grep RUN_DONE
show ~/mbs/runs/e2e_col2_e10__gw__mbs_po_gpu_float_ds__ga/out
echo "== b1) --fullauto-gpu-workers 1"
MBS_E2E_THREADS=auto MBS_E2E_EXTRA="--fullauto-gpu-workers 1" MBS_E2E_TAG=gb1 bash "$here/e2e_fullauto.sh" col2_e10 "gw:$ds" | grep RUN_DONE
show ~/mbs/runs/e2e_col2_e10__gw__mbs_po_gpu_float_ds__gb1/out
echo "== b2) --threads 4"
MBS_E2E_THREADS=4 MBS_E2E_TAG=gb2 bash "$here/e2e_fullauto.sh" col2_e10 "gw:$ds" | grep RUN_DONE
show ~/mbs/runs/e2e_col2_e10__gw__mbs_po_gpu_float_ds__gb2/out
echo "== c) checkpointed run, then the same command again in the same folder"
run=~/mbs/runs/gw_resume; rm -rf "$run"; mkdir -p "$run"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
cmd=(~/mbs/gw/$ds --method po --ri 1.3116 0 --wavelength-um 0.532 --close --backend cuda --particle 1 2 1 --fullauto 0.10 --checkpoint --output "$run/out")
timeout -k 10 900 "${cmd[@]}" > "$run/first.log" 2>&1; echo "  first exit=$? $(tail -1 "$run/first.log")"
timeout -k 10 900 "${cmd[@]}" > "$run/second.log" 2>&1; echo "  second exit=$? $(tail -1 "$run/second.log")"
show "$run/out"
echo "== d) FP64 fixed case"
MBS_E2E_THREADS=4 MBS_E2E_TAG=gd_cf4 bash "$here/e2e_fullauto.sh" col5_e05_fixed "cf:$f64" | grep RUN_DONE
MBS_E2E_THREADS=4 MBS_E2E_TAG=gd_gw4 bash "$here/e2e_fullauto.sh" col5_e05_fixed "gw:$f64" | grep RUN_DONE
MBS_E2E_THREADS=auto MBS_E2E_TAG=gd_gwauto bash "$here/e2e_fullauto.sh" col5_e05_fixed "gw:$f64" | grep RUN_DONE
show ~/mbs/runs/e2e_col5_e05_fixed__gw__mbs_po_gpu_double__gd_gwauto/out
r=~/mbs/runs/e2e_col5_e05_fixed
echo "  gw --threads 4 vs cf: $(python3 "$here/compare_dat.py" ${r}__cf__mbs_po_gpu_double__gd_cf4/out/mueller_fullauto.dat ${r}__gw__mbs_po_gpu_double__gd_gw4/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo "  gw default vs cf:    $(python3 "$here/compare_dat.py" ${r}__cf__mbs_po_gpu_double__gd_cf4/out/mueller_fullauto.dat ${r}__gw__mbs_po_gpu_double__gd_gwauto/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo G_JOB1_DONE
