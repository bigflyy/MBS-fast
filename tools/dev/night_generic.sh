#!/bin/bash
# After merging the CUDA paired-depth pass: rebuild both CUDA profiles, find example
# particles whose batches contain generic (over 8 vertices) beams, and compare the shared
# pass with the frozen FP64 baseline and with two separate passes. Also rechecks col107_bal.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
C="$here/compare_dat.py"
for target in gpu64 gpu32ds; do
  [ "${MBS_SKIP_BUILD:-0}" = 1 ] && break
  bash "$here/wsl_build.sh" work "$target" "${MBS_JOBS:-4}" > "$HOME/mbs/work_build_$target.log" 2>&1 \
    || { echo "BUILD FAILED $target"; tail -30 "$HOME/mbs/work_build_$target.log"; exit 1; }
  grep BUILD_OK "$HOME/mbs/work_build_$target.log"
done
for block in ${MBS_GENERIC_BLOCKS:-drox_gpu bullet_gpu col107_bal}; do
  [ "$block" = col107_bal ] && export MBS_BLOCK_N=64 || unset MBS_BLOCK_N
  echo "=== $block"
  MBS_BLOCK_TAG=gen bash "$here/block.sh" ref gpu/bin/mbs_po_gpu_double "$block" 1 | grep BLOCK
  for bin in mbs_po_gpu_double mbs_po_gpu_float_ds; do
    MBS_GPU_TIMING=1 MBS_BLOCK_TAG=gen bash "$here/block.sh" work "gpu/bin/$bin" "$block" 1 | grep BLOCK
    MBS_GPU_TIMING=1 MBS_PO_PAIRED_SEPARATE=1 MBS_BLOCK_TAG=gensep bash "$here/block.sh" work "gpu/bin/$bin" "$block" 1 | grep BLOCK
    for tag in gen gensep; do
      out="$HOME/mbs/blocks/work__${bin}__${block}__$tag"
      echo "  $bin $tag: $(grep -ohE 'path=[^ ]+' "$out/stdout.log" | sort | uniq -c | tr '\n' ' ') $(grep -h 'Paired depth CUDA' "$out/stdout.log" | head -1)"
      for f in "$HOME/mbs/blocks/ref__mbs_po_gpu_double__${block}__gen/result"/result*.dat; do
        printf '    %s vs FP64 baseline: ' "$(basename "$f")"; python3 "$C" "$f" "$out/result/$(basename "$f")"
      done
    done
    for f in "$HOME/mbs/blocks/work__${bin}__${block}__gensep/result"/result*.dat; do
      printf '    %s shared vs separate: ' "$(basename "$f")"
      python3 "$C" "$f" "$HOME/mbs/blocks/work__${bin}__${block}__gen/result/$(basename "$f")"
    done
  done
done
