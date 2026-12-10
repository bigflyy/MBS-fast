#!/bin/bash
# Paired-depth CUDA shared pass (build c4), second cycle:
# 1. mixed-precision build and the usual c4_cycle comparisons at 64 orientations;
# 2. the FP64 binary (already built) at each paired block's default
#    orientation count: frozen baseline first, then shared and separate.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "#### mixed precision, 64 orientations"
MBS_BLOCK_N=64 bash "$here/c4_cycle.sh" gpu32ds gpu/bin/mbs_po_gpu_float_ds 1 || exit $?
for spec in col107_bal:256 plate40_gpu:512; do
  block="${spec%%:*}"; n="${spec##*:}"
  echo "#### FP64 default count $block n=$n"
  MBS_BLOCK_N="$n" MBS_BLOCK_TAG="c4n$n" MBS_GPU_TIMING=1 bash "$here/block.sh" ref gpu/bin/mbs_po_gpu_double "$block" 1 | grep BLOCK
  MBS_BLOCK_N="$n" MBS_REPEATS=1 C4_BLOCKS="$block" C4_OFF=0 bash "$here/c4_cycle.sh" gpu64 gpu/bin/mbs_po_gpu_double 0
done
