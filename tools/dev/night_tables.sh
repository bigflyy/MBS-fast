#!/bin/bash
# Rebuild the double-single work binary (direction tables from unrounded angles),
# replay the blocks and the repository's phase-cancellation test against FP64.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
MBS_JOBS="${MBS_JOBS:-4}" MBS_REPEATS=1 bash "$here/cycle_gpu.sh" gpu32ds gpu/bin/mbs_po_gpu_float_ds col107_off || exit 1
for block in col107_bal plate40_gpu col100_back; do
  echo "=== $block"
  MBS_GPU_TIMING=1 bash "$here/block.sh" work gpu/bin/mbs_po_gpu_float_ds "$block" 1 | grep BLOCK
  for file in "$HOME/mbs/blocks/ref__mbs_po_gpu_double__${block}/result"/result*.dat; do
    printf '  %s vs double: ' "$(basename "$file")"
    python3 "$here/compare_dat.py" "$file" "$HOME/mbs/blocks/work__mbs_po_gpu_float_ds__${block}/result/$(basename "$file")"
  done
done
echo "=== test_gpu_reduced_profiles: reference FP64, candidate work double-single"
timeout 600 python3 "$HOME/mbs/work/tests/test_gpu_reduced_profiles.py" \
  --reference "$HOME/mbs/ref/gpu/bin/mbs_po_gpu_double" --candidate "$HOME/mbs/work/gpu/bin/mbs_po_gpu_float_ds" 2>&1 | grep -E "mode|Assertion"
