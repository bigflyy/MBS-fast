#!/bin/bash
# Plan 02, job 5: do more GPU workers fill the GPU's idle time? col5_e05 on
# ~/mbs/gb, 4 interleaved rounds: the automatic default (2 workers x 4 threads)
# against 4 workers x 2 threads, with the stage split of the first round.
# The log ends with T_JOB5_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
export MBS_E2E_THREADS=auto MBS_RUN_TIMEOUT=600
timeout -k 10 2400 bash "$here/eval5.sh" t5 col5_e05 4 def=gb "w4=gb:MBS_E2E_EXTRA=--fullauto-gpu-workers 4 --fullauto-dispatch-threads 2"
r=~/mbs/runs/e2e_col5_e05__gb__mbs_po_gpu_float_ds__t5
python3 "$here/decision_spread.py" ${r}_def_r1/out ${r}_w4_r1/out ${r}_w4_r2/out | grep -E "^e2e|final phi"
for v in def w4; do echo "  $v r1:"; python3 "$here/history_profile.py" ${r}_${v}_r1/out | sed -n '/^stage/,$p' | sed 's/^/    /'; done
echo T_JOB5_DONE
