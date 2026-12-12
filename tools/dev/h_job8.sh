#!/bin/bash
# Stage H, job 8 (2026-12-12): training shared only when its price is not
# above training alone (SharedPhiTraining). Rebuild ~/mbs/ph, CLI tests, then:
#   a) FP64 col5_e05 shared: per-candidate statistics against job 6's old-path
#      run (h5f_old, same decisions) with bound 1e-12, and its answer
#   b) DS col5_e05, 5 interleaved rounds against the old path
# The log ends with H_JOB8_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for target in cpu gpu32ds gpu64; do
  timeout -k 10 1800 bash "$here/wsl_build.sh" ph "$target" 8 > ~/mbs/ph_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error" ~/mbs/ph_build_$target.log | head -20; exit 1; }
  tail -1 ~/mbs/ph_build_$target.log
done
echo "== CLI tests"
(cd ~/mbs/ph && timeout -k 10 600 bash tests/run_cli_tests.sh > ~/mbs/ph_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/ph_cli.log) fail=$(grep -c 'FAIL' ~/mbs/ph_cli.log)"
phi_events() { # fullauto output folder
  python3 - "$1" <<'PY'
import json, sys, os
out = sys.argv[1]
starts = 0
for line in open(os.path.join(out, "fullauto_history.jsonl")):
    try:
        e = json.loads(line)
    except Exception:
        continue
    d = e.get("data") or {}
    ev = e.get("event")
    if ev == "worker_start":
        starts += 1
    if ev == "shared_phi_calibration":
        print("    shared phi %s depth %s: shared %s req %.1fs, timing %s req %.1fs, training: %s" % (d["shared_phi"], d["depth"], d["shared_requests"], d["shared_wall_seconds"], d["timing_requests"], d["timing_wall_seconds"], d["training"]))
    if ev in ("shared_phi_training", "phi_shared_decision"):
        print("   ", ev, json.dumps(d))
    if ev == "phi_candidate":
        print("    phi_candidate phi=%s depth=%s seconds=%.3g score=%.3g setup=%.3g" % (d.get("phi"), d.get("depth"), d.get("validation_seconds", 0), d.get("projected_seconds", 0), d.get("analytic_setup_once_seconds", 0)))
    if ev == "phi_score_floor":
        print("    phi_score_floor phi=%s depth=%s training_skipped=%s" % (d.get("phi"), d.get("depth"), d.get("training_skipped")))
c = json.load(open(os.path.join(out, "calibration.json")))
print("    last calibration: selected_phi=%s shared=%s; worker requests in run: %d" % (c.get("selected_phi"), c.get("shared_phi_request"), starts))
PY
}
export MBS_E2E_THREADS=auto
echo "== a) FP64 col5_e05 shared"
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double
MBS_RUN_TIMEOUT=1800 MBS_E2E_TAG=h8f_new timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "ph:gpu/bin/mbs_po_gpu_double" | grep RUN_DONE
python3 "$here/history_profile.py" ${r}__h8f_new/out 2>/dev/null | grep -iE "phi selection|inside worker" | sed 's/^/    /'
phi_events ${r}__h8f_new/out | grep -E "shared|last calibration"
python3 "$here/phi_stats_compare.py" ${r}__h8f_new/out ${r}__h5f_old/out 1e-12 | tail -2 | sed 's/^/  /'
echo "  answer vs job 6 old path (FP64): $(python3 "$here/compare_dat.py" ${r}__h5f_old/out/mueller_fullauto.dat ${r}__h8f_new/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo "== b) DS col5_e05, 5 interleaved rounds"
export MBS_RUN_TIMEOUT=900
timeout -k 10 7200 bash "$here/eval5.sh" h8 col5_e05 5 new=ph old=ph:MBS_FULLAUTO_PHI_SHARED=0
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_float_ds
for i in 1 2 3 4 5; do
  echo "  new r$i:"; phi_events ${r}__h8_new_r$i/out | grep -E "shared|last calibration"
  python3 "$here/history_profile.py" ${r}__h8_new_r$i/out 2>/dev/null | grep -iE "phi selection" | sed 's/^/    /'
  python3 "$here/history_profile.py" ${r}__h8_old_r$i/out 2>/dev/null | grep -iE "phi selection" | sed 's/^/    old /'
done
python3 "$here/phi_stats_compare.py" ${r}__h8_new_r1/out ${r}__h8_old_r1/out | tail -1 | sed 's/^/  DS r1 /'
echo H_JOB8_DONE
