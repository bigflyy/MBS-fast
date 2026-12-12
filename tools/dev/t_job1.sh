#!/bin/bash
# Plan 02, job 1 (2026-12-12): how busy is the GPU during a whole automatic run
# of the current build (~/mbs/ph, double-single, two GPU workers by default)?
# Samples nvidia-smi every 100 ms during two runs of col5_e05 and prints the
# share of samples with the GPU busy, overall and per fullauto stage
# (gpu_busy.py). The log ends with T_JOB1_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
export MBS_E2E_THREADS=auto MBS_RUN_TIMEOUT=600
smi=/usr/lib/wsl/lib/nvidia-smi
for i in 1 2; do
  tag="t1_r$i"
  samples="$HOME/mbs/runs/gpu_busy_$tag.csv"
  # timestamp,utilization.gpu,memory used; one line per 100 ms
  "$smi" --query-gpu=timestamp,utilization.gpu,memory.used --format=csv,noheader,nounits -lms 100 > "$samples" &
  sampler=$!
  MBS_E2E_TAG="$tag" timeout -k 10 700 bash "$here/e2e_fullauto.sh" col5_e05 "ph:gpu/bin/mbs_po_gpu_float_ds" | grep -E "RUN_DONE|^total elapsed"
  kill "$sampler" 2>/dev/null; wait "$sampler" 2>/dev/null
  out="$HOME/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_float_ds__$tag/out"
  python3 "$here/gpu_busy.py" "$samples" "$out"
done
echo T_JOB1_DONE
