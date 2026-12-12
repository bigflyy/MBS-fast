#!/bin/bash
# Stage H, job 4 (2026-12-12): fullauto side of one request for all phi
# candidates (FullAutoSharedPhi.inc). Rebuild ~/mbs/ph (CPU, DS, FP64), then:
#   a) CLI tests
#   b) worker subrules with --orientation-pipeline (the CUDA default inside
#      fullauto, not covered by jobs 1 and 3): FP64 bound 1e-13, DS bound 2e-5
#   c) whole fullauto run col2_e10, DS, two GPU workers: shared (default) and
#      MBS_FULLAUTO_PHI_SHARED=0, one round each; shared_phi_calibration events,
#      calibration choices, requests, difference
#   d) legacy (file) storage with --checkpoint, run twice in one folder: the
#      second run re-splits the shared requests from verified files
#   e) CPU build, col2_e10, shared (time limit 20 min)
# Every step has its own time limit; the log ends with H_JOB4_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lim() { timeout -k 10 "$@"; }
for target in cpu gpu32ds gpu64; do
  lim 1800 bash "$here/wsl_build.sh" ph "$target" 8 > ~/mbs/ph_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error|Error" ~/mbs/ph_build_$target.log | head -20; tail -20 ~/mbs/ph_build_$target.log; exit 1; }
  tail -1 ~/mbs/ph_build_$target.log
done
echo "== a) CLI tests"
(cd ~/mbs/ph && lim 600 bash tests/run_cli_tests.sh > ~/mbs/ph_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/ph_cli.log) fail=$(grep -c 'FAIL' ~/mbs/ph_cli.log)"
t=~/mbs/ph/tests/test_phi_subrules.py
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
check() { # tag, then test arguments
  local tag="$1"; shift
  rm -rf ~/mbs/runs/phi4_$tag
  lim 2400 python3 "$t" --output ~/mbs/runs/phi4_$tag --threads 4 "$@" > ~/mbs/runs/phi4_$tag.log 2>&1
  echo "  $tag exit=$? $(tail -1 ~/mbs/runs/phi4_$tag.log)"
  [ -f ~/mbs/runs/phi4_$tag/comparison.json ] || { tail -5 ~/mbs/runs/phi4_$tag.log; return; }
  python3 - ~/mbs/runs/phi4_$tag/comparison.json <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for r in d["results"]:
    worst = max((max(c["all16_and_ratios"], c["integrals"], c.get("facet_summary", 0.0)), c["rule"]) for c in r["comparisons"])
    m = max(c["all16_and_ratios"] for c in r["comparisons"])
    print(f"    {r['case']:20} worst={worst[0]:.3g} (rule {worst[1]}) matrices={m:.3g} shared={r['seconds']['shared']:.2f}s separate_all/shared={r['separate_all_rules_over_shared']:.2f}")
PY
}
echo "== b) worker subrules with --orientation-pipeline"
check f64pipe --binary ~/mbs/ph/gpu/bin/mbs_po_gpu_double --backend cuda --tolerance 1e-13 --extra "--orientation-pipeline"
check dspipe --binary ~/mbs/ph/gpu/bin/mbs_po_gpu_float_ds --backend cuda --tolerance 2e-5 --extra "--orientation-pipeline"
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
    if ev in ("shared_phi_calibration", "phi_shared_decision"):
        print("   ", ev, json.dumps(d))
    if ev == "phi_candidate":
        print("    phi_candidate phi=%s depth=%s seconds=%.3g score=%.3g working=%s" % (d.get("phi"), d.get("depth"), d.get("validation_seconds", 0), d.get("projected_seconds", 0), d.get("working_recheck")))
    if ev == "phi_score_floor":
        print("    phi_score_floor phi=%s depth=%s" % (d.get("phi"), d.get("depth")))
c = json.load(open(os.path.join(out, "calibration.json")))
print("    last calibration: selected_phi=%s shared=%s working=%s; worker requests in run: %d" % (c.get("selected_phi"), c.get("shared_phi_request"), c.get("working_grid_recheck"), starts))
PY
}
export MBS_RUN_TIMEOUT=900
echo "== c) whole run col2_e10, DS, shared vs old (two GPU workers)"
MBS_E2E_THREADS=auto lim 2000 bash "$here/eval5.sh" h4c col2_e10 1 new=ph old=ph:MBS_FULLAUTO_PHI_SHARED=0
for v in new old; do echo "  $v:"; phi_events ~/mbs/runs/e2e_col2_e10__ph__mbs_po_gpu_float_ds__h4c_${v}_r1/out; done
echo "== d) legacy storage, --checkpoint, same command twice"
run=~/mbs/runs/h4_resume; rm -rf "$run"; mkdir -p "$run"
cmd=(~/mbs/ph/gpu/bin/mbs_po_gpu_float_ds --method po --ri 1.3116 0 --wavelength-um 0.532 --close --backend cuda --particle 1 2 1 --fullauto 0.10 --fullauto-storage legacy --checkpoint --output "$run/out")
lim 900 "${cmd[@]}" > "$run/first.log" 2>&1; echo "  first exit=$? $(tail -1 "$run/first.log")"
phi_events "$run/out"
lim 900 "${cmd[@]}" > "$run/second.log" 2>&1; echo "  second exit=$? $(tail -1 "$run/second.log")"
phi_events "$run/out"
echo "  receipts listing phi_N files: $(grep -l '/phi_' "$run"/out/jobs/*/integral_outputs.fnv 2>/dev/null | wc -l)"
echo "  first vs second: $(python3 "$here/compare_dat.py" "$run/out/mueller_fullauto.dat" ~/mbs/runs/e2e_col2_e10__ph__mbs_po_gpu_float_ds__h4c_new_r1/out/mueller_fullauto.dat 2>&1 | tail -1) (legacy vs memory run of c)"
echo "== e) CPU build, col2_e10, shared"
MBS_RUN_TIMEOUT=1200 MBS_E2E_THREADS=4 MBS_E2E_TAG=h4cpu lim 1300 bash "$here/e2e_fullauto.sh" col2_e10 "ph:cpu/bin/mbs_po_mpi" | grep RUN_DONE
phi_events ~/mbs/runs/e2e_col2_e10__ph__mbs_po_mpi__h4cpu/out 2>&1 | tail -8
echo H_JOB4_DONE
