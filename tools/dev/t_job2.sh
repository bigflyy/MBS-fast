#!/bin/bash
# Plan 02, job 2 (stage A): what the production requests and controller gaps are.
#  a) col5_e05 with --fullauto-storage legacy, so every request keeps command.args:
#     print the commands of the 2-theta-row requests (t2_rows.py)
#  b) perf of a whole run (perf_e2e.sh), for the controller's hot symbols
# The log ends with T_JOB2_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
export MBS_E2E_THREADS=auto MBS_RUN_TIMEOUT=600
echo "== a) legacy storage run"
MBS_E2E_EXTRA="--fullauto-storage legacy" MBS_E2E_TAG=t2_legacy timeout -k 10 700 \
  bash "$here/e2e_fullauto.sh" col5_e05 "ph:gpu/bin/mbs_po_gpu_float_ds" | grep -E "RUN_DONE|^total elapsed"
python3 "$here/t2_rows.py" "$HOME/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_float_ds__t2_legacy/out"
echo "== b) perf of a whole run"
timeout -k 10 900 bash "$here/perf_e2e.sh" ph t2
echo T_JOB2_DONE
