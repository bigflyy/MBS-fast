#!/bin/bash
# Stage H, job 5 (2026-12-12): whole runs, one shared request for all phi
# candidates (default) against MBS_FULLAUTO_PHI_SHARED=0, same binary ~/mbs/ph
# (built by h_job4.sh), two GPU workers (no --threads: the automatic default).
#   a) FP64, README column col5_e05, one run each: phi calibration statistics
#      per candidate must agree to rounding (phi_stats_compare.py); answers
#   b) DS, col5_e05, 5 interleaved rounds: wall, requests, answers; phi
#      calibration statistics of round 1
# Every step has its own time limit; the log ends with H_JOB5_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lim() { timeout -k 10 "$@"; }
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
calib() { # fullauto output folder: phi selection summary and its worker time
  python3 - "$1" <<'PY'
import json, sys, os
out = sys.argv[1]
shared = []
for line in open(os.path.join(out, "fullauto_history.jsonl")):
    try:
        e = json.loads(line)
    except Exception:
        continue
    if e.get("event") == "shared_phi_calibration":
        d = e["data"]; shared.append("phi %s depth %s: timing %s req %.1fs, shared %s req %.1fs" % (d["shared_phi"], d["depth"], d["timing_requests"], d["timing_wall_seconds"], d["shared_requests"], d["shared_wall_seconds"]))
c = json.load(open(os.path.join(out, "calibration.json")))
print("    selected_phi=%s shared=%s; %s" % (c.get("selected_phi"), c.get("shared_phi_request"), "; ".join(shared) or "no shared calibration"))
PY
  python3 "$here/history_profile.py" "$1" 2>/dev/null | grep -iE "phi|inside worker" | head -4 | sed 's/^/    /'
}
echo "== 0a) worker subrules with --orientation-pipeline (job 4 passed the option wrongly)"
t=~/mbs/ph/tests/test_phi_subrules.py
for spec in "f64pipe gpu/bin/mbs_po_gpu_double 1e-13" "dspipe gpu/bin/mbs_po_gpu_float_ds 2e-5"; do
  set -- $spec; tag=$1
  rm -rf ~/mbs/runs/phi5_$tag
  lim 2400 python3 "$t" --output ~/mbs/runs/phi5_$tag --threads 4 --binary ~/mbs/ph/$2 --backend cuda --tolerance $3 --extra=--orientation-pipeline > ~/mbs/runs/phi5_$tag.log 2>&1
  echo "  $tag exit=$? $(tail -1 ~/mbs/runs/phi5_$tag.log)"
  [ -f ~/mbs/runs/phi5_$tag/comparison.json ] && python3 - ~/mbs/runs/phi5_$tag/comparison.json <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for r in d["results"]:
    worst = max((max(c["all16_and_ratios"], c["integrals"], c.get("facet_summary", 0.0)), c["rule"]) for c in r["comparisons"])
    m = max(c["all16_and_ratios"] for c in r["comparisons"])
    print(f"    {r['case']:20} worst={worst[0]:.3g} (rule {worst[1]}) matrices={m:.3g}")
PY
done
echo "== 0b) legacy storage: stop the controller after the phi calibration, then resume"
run=~/mbs/runs/h5_interrupt; rm -rf "$run"; mkdir -p "$run"
cmd=(~/mbs/ph/gpu/bin/mbs_po_gpu_float_ds --method po --ri 1.3116 0 --wavelength-um 0.532 --close --backend cuda --particle 1 2 1 --fullauto 0.10 --fullauto-storage legacy --checkpoint --output "$run/out")
timeout -k 10 900 "${cmd[@]}" > "$run/first.log" 2>&1 &
pid=$!
for i in $(seq 1 1200); do grep -q '"event":"phi_candidate"' "$run/out/fullauto_history.jsonl" 2>/dev/null && break; sleep 0.5; done
kill -TERM $pid 2>/dev/null; wait $pid; echo "  first stopped, exit=$?"
lim 900 "${cmd[@]}" > "$run/second.log" 2>&1; echo "  second exit=$? $(tail -1 "$run/second.log")"
grep '"event":"shared_phi_calibration"' "$run/out/fullauto_history.jsonl" | python3 -c '
import sys, json
for l in sys.stdin:
    d = json.loads(l)["data"]; print("    shared_phi_calibration: timing_requests=%s shared_requests=%s" % (d["timing_requests"], d["shared_requests"]))'
echo "  second run: $(grep -m1 'restored cached index' "$run/second.log")"
export MBS_RUN_TIMEOUT=1800 MBS_E2E_THREADS=auto
echo "== a) FP64 col5_e05, shared vs old"
for v in new old; do
  envs=(); [ "$v" = old ] && envs=(MBS_FULLAUTO_PHI_SHARED=0)
  env "${envs[@]}" MBS_E2E_TAG=h5f_$v timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "ph:gpu/bin/mbs_po_gpu_double" | grep RUN_DONE
  calib ~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double__h5f_$v/out
done
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double
python3 "$here/phi_stats_compare.py" ${r}__h5f_new/out ${r}__h5f_old/out | sed 's/^/  /'
echo "  answers new vs old (FP64): $(python3 "$here/compare_dat.py" ${r}__h5f_old/out/mueller_fullauto.dat ${r}__h5f_new/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo "== b) DS col5_e05, 5 interleaved rounds"
export MBS_RUN_TIMEOUT=900
lim 7200 bash "$here/eval5.sh" h5 col5_e05 5 new=ph old=ph:MBS_FULLAUTO_PHI_SHARED=0
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_float_ds
for i in 1 2 3 4 5; do for v in new old; do echo "  $v r$i:"; calib ${r}__h5_${v}_r$i/out; done; done
python3 "$here/phi_stats_compare.py" ${r}__h5_new_r1/out ${r}__h5_old_r1/out | tail -1 | sed 's/^/  DS r1 /'
echo "  DS new r1 vs FP64 new: $(python3 "$here/compare_dat.py" ~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double__h5f_new/out/mueller_fullauto.dat ${r}__h5_new_r1/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo H_JOB5_DONE
