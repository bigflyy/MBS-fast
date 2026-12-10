#!/bin/bash
# Paired-depth CUDA work (build c4): baseline results of the frozen ref
# binaries at a small orientation count, tagged so other jobs' folders stay
# untouched. Prints the BLOCK lines and the diffraction path lines.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
n="${MBS_BLOCK_N:-64}"
export MBS_BLOCK_N="$n"
for binary in gpu/bin/mbs_po_gpu_double gpu/bin/mbs_po_gpu_float_ds; do
  for block in col107_bal plate40_gpu col107_off; do
    MBS_BLOCK_TAG="c4n$n" MBS_GPU_TIMING=1 bash "$here/block.sh" ref "$binary" "$block" 1 | grep BLOCK
    out="$HOME/mbs/blocks/ref__$(basename "$binary")__${block}__c4n$n"
    grep -o 'GPU timing diffract path=[^ ]* reduction=[^ ]* layout=[^ ]*' "$out/stdout.log" | sort | uniq -c
    awk '/GPU timing diffract/ { for (i = 1; i <= NF; ++i) if ($i ~ /^kernels=/) { sub("kernels=", "", $i); sub("ms", "", $i); sum += $i } } END { printf "  kernel_ms_total=%.1f\n", sum }' "$out/stdout.log"
    grep -E "Phase 2|paired|GPU paired" "$out/stdout.log" | head -5
    ls "$out/result"
  done
done
