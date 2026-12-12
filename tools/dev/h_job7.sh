#!/bin/bash
# Stage H, job 7 (2026-12-12): after the review fixes (shared validation batch
# before the timing pairs, timed setup only, lazy shared training with the
# score floor, switch kept in phi_shared_request_v1.txt and left out of the
# environment fingerprint, no packet tracing for subrule requests).
#   a) rebuild ~/mbs/ph (CPU, DS, FP64), CLI tests
#   b) col2_e10 DS shared: phi events, training plan, setup per candidate
#   c) switch kept across resumes (legacy storage, completed run started again):
#      started with =0, resumed without it; started without, resumed with =1
#   d) FP64 col5_e05 shared vs old: per-candidate statistics (bound 1e-12), answers
#   e) DS col5_e05, 5 interleaved rounds
# Every step has its own time limit; the log ends with H_JOB7_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for target in cpu gpu32ds gpu64; do
  timeout -k 10 1800 bash "$here/wsl_build.sh" ph "$target" 8 > ~/mbs/ph_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error" ~/mbs/ph_build_$target.log | head -20; exit 1; }
  tail -1 ~/mbs/ph_build_$target.log
done
echo "== a) CLI tests"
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
export MBS_RUN_TIMEOUT=900
echo "== b) col2_e10 DS shared"
MBS_E2E_THREADS=auto MBS_E2E_TAG=h7b timeout -k 10 1000 bash "$here/e2e_fullauto.sh" col2_e10 "ph:gpu/bin/mbs_po_gpu_float_ds" | grep RUN_DONE
phi_events ~/mbs/runs/e2e_col2_e10__ph__mbs_po_gpu_float_ds__h7b/out
echo "== c) switch kept across resumes"
resume_case() { # tag, env for the first run, env for the second run
  local run=~/mbs/runs/h7_$1; rm -rf "$run"; mkdir -p "$run"
  local cmd=(~/mbs/ph/gpu/bin/mbs_po_gpu_float_ds --method po --ri 1.3116 0 --wavelength-um 0.532 --close --backend cuda --particle 1 2 1 --fullauto 0.10 --fullauto-storage legacy --checkpoint --output "$run/out")
  env $2 timeout -k 10 900 "${cmd[@]}" > "$run/first.log" 2>&1; echo "  $1 first ($2) exit=$? receipt=$(cat "$run/out/phi_shared_request_v1.txt" 2>/dev/null)"
  env $3 timeout -k 10 900 "${cmd[@]}" > "$run/second.log" 2>&1; echo "  $1 second ($3) exit=$? $(tail -1 "$run/second.log")"
}
resume_case off MBS_FULLAUTO_PHI_SHARED=0 H7_UNUSED=1
resume_case on H7_UNUSED=1 MBS_FULLAUTO_PHI_SHARED=1
export MBS_RUN_TIMEOUT=1800 MBS_E2E_THREADS=auto
echo "== d) FP64 col5_e05, shared vs old"
for v in new old; do
  envs=(MBS_E2E_TAG=h7f_$v); [ "$v" = old ] && envs+=(MBS_FULLAUTO_PHI_SHARED=0)
  env "${envs[@]}" timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "ph:gpu/bin/mbs_po_gpu_double" | grep RUN_DONE
  python3 "$here/history_profile.py" ~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double__h7f_$v/out 2>/dev/null | grep -iE "phi|inside worker" | head -3 | sed 's/^/    /'
done
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double
phi_events ${r}__h7f_new/out
python3 "$here/phi_stats_compare.py" ${r}__h7f_new/out ${r}__h7f_old/out 1e-12 | sed 's/^/  /'
echo "  answers new vs old (FP64): $(python3 "$here/compare_dat.py" ${r}__h7f_old/out/mueller_fullauto.dat ${r}__h7f_new/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo "== e) DS col5_e05, 5 interleaved rounds"
export MBS_RUN_TIMEOUT=900
timeout -k 10 7200 bash "$here/eval5.sh" h7 col5_e05 5 new=ph old=ph:MBS_FULLAUTO_PHI_SHARED=0
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_float_ds
for i in 1 2 3 4 5; do
  echo "  new r$i:"; phi_events ${r}__h7_new_r$i/out | grep -E "shared phi|shared_phi_training|last calibration"
  python3 "$here/history_profile.py" ${r}__h7_new_r$i/out 2>/dev/null | grep -iE "phi selection" | sed 's/^/    /'
  python3 "$here/history_profile.py" ${r}__h7_old_r$i/out 2>/dev/null | grep -iE "phi selection" | sed 's/^/    old /'
done
python3 "$here/phi_stats_compare.py" ${r}__h7_new_r1/out ${r}__h7_old_r1/out | tail -1 | sed 's/^/  DS r1 /'
echo H_JOB7_DONE
