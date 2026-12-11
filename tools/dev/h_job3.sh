#!/bin/bash
# Stage H, job 3 (2026-12-11): --phi-subrules after the review fixes
# (Arr2D::Swap in the subrule writer). Rebuild ~/mbs/ph (CPU, DS, FP64), then:
#   a) CLI tests
#   b) CPU P=64 all cases and CPU P=48 coherent (rules 3, 6, 12, 24), bound 1e-12
#   c) FP64 GPU all cases, bound 1e-13; DS GPU all cases, bound 2e-5
#   d) DS GPU with --po-trace-backend resident (cells filled by the resident
#      tracing path), controls case, bound 2e-5
# Every step has its own time limit; the log ends with H_JOB3_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lim() { timeout -k 10 "$@"; }
for target in cpu gpu32ds gpu64; do
  lim 1800 bash "$here/wsl_build.sh" ph "$target" 8 > ~/mbs/ph_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; tail -30 ~/mbs/ph_build_$target.log; exit 1; }
  tail -1 ~/mbs/ph_build_$target.log
done
echo "== a) CLI tests"
(cd ~/mbs/ph && lim 600 bash tests/run_cli_tests.sh > ~/mbs/ph_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/ph_cli.log) fail=$(grep -c 'FAIL' ~/mbs/ph_cli.log)"
t=~/mbs/ph/tests/test_phi_subrules.py
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
check() { # tag, then test arguments
  local tag="$1"; shift
  rm -rf ~/mbs/runs/phi3_$tag
  lim 2400 python3 "$t" --output ~/mbs/runs/phi3_$tag --threads 4 "$@" > ~/mbs/runs/phi3_$tag.log 2>&1
  echo "  $tag exit=$? $(tail -1 ~/mbs/runs/phi3_$tag.log)"
  [ -f ~/mbs/runs/phi3_$tag/comparison.json ] || { tail -5 ~/mbs/runs/phi3_$tag.log; return; }
  python3 - ~/mbs/runs/phi3_$tag/comparison.json <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for r in d["results"]:
    worst = max((max(c["all16_and_ratios"], c["integrals"], c.get("facet_summary", 0.0)), c["rule"]) for c in r["comparisons"])
    m = max(c["all16_and_ratios"] for c in r["comparisons"])
    print(f"    {r['case']:20} worst={worst[0]:.3g} (rule {worst[1]}) matrices={m:.3g} shared={r['seconds']['shared']:.2f}s separate_all/shared={r['separate_all_rules_over_shared']:.2f}")
PY
}
echo "== b) CPU"
check cpu64 --binary ~/mbs/ph/cpu/bin/mbs_po_mpi --backend cpu
check cpu48 --binary ~/mbs/ph/cpu/bin/mbs_po_mpi --backend cpu --phi 48 --case coherent
echo "== c) GPU"
check f64 --binary ~/mbs/ph/gpu/bin/mbs_po_gpu_double --backend cuda --tolerance 1e-13
check ds --binary ~/mbs/ph/gpu/bin/mbs_po_gpu_float_ds --backend cuda --tolerance 2e-5
echo "== d) GPU resident tracing"
check dsres --binary ~/mbs/ph/gpu/bin/mbs_po_gpu_float_ds --backend cuda --tolerance 2e-5 --case controls_absorbing --extra "--po-trace-backend resident"
echo H_JOB3_DONE
