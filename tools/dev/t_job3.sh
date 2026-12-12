#!/bin/bash
# Plan 02, job 3 (stage B, first fix): balanced cutoff children priced from the
# unpruned profile before their first timing (FullAutoWork.inc), so a round in
# which several rows first reach the correction threshold grows them together.
# Build ~/mbs/gb (CPU, double-single, FP64), CLI tests, then:
#   a) FP64 col5_e05: previous build ~/mbs/ph vs ~/mbs/gb, answers and decisions
#   b) double-single col5_e05, 5 interleaved rounds old=ph new=gb, GPU busy of
#      the last new run, round spans
# The log ends with T_JOB3_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for target in cpu gpu32ds gpu64; do
  timeout -k 10 1800 bash "$here/wsl_build.sh" gb "$target" 8 > ~/mbs/gb_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error" ~/mbs/gb_build_$target.log | head -20; exit 1; }
  tail -1 ~/mbs/gb_build_$target.log
done
echo "== CLI tests"
(cd ~/mbs/gb && timeout -k 10 600 bash tests/run_cli_tests.sh > ~/mbs/gb_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/gb_cli.log) fail=$(grep -c 'FAIL' ~/mbs/gb_cli.log)"
export MBS_E2E_THREADS=auto
rounds() { python3 "$here/round_spans.py" "$1" 2>/dev/null | sed 's/^/    /'; }
echo "== a) FP64 col5_e05, previous build then new build"
for build in ph gb; do
  MBS_RUN_TIMEOUT=1800 MBS_E2E_TAG=t3f timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "$build:gpu/bin/mbs_po_gpu_double" | grep -E "RUN_DONE"
done
f=~/mbs/runs/e2e_col5_e05__BUILD__mbs_po_gpu_double__t3f/out
python3 "$here/decision_spread.py" ${f/BUILD/ph} ${f/BUILD/gb}
echo "  answer gb vs ph (FP64): $(python3 "$here/compare_dat.py" ${f/BUILD/ph}/mueller_fullauto.dat ${f/BUILD/gb}/mueller_fullauto.dat 2>&1 | tail -1)"
echo "== b) double-single col5_e05, 5 interleaved rounds"
export MBS_RUN_TIMEOUT=900
timeout -k 10 3600 bash "$here/eval5.sh" t3 col5_e05 5 old=ph new=gb
r=~/mbs/runs/e2e_col5_e05__BUILD__mbs_po_gpu_float_ds__t3
python3 "$here/decision_spread.py" ${r/BUILD/ph}_old_r1/out ${r/BUILD/gb}_new_r1/out ${r/BUILD/gb}_new_r2/out | grep -E "^e2e|final phi"
for v in "ph old" "gb new"; do set -- $v; echo "  rounds $2 r1:"; rounds ${r/BUILD/$1}_$2_r1/out; done
echo T_JOB3_DONE
