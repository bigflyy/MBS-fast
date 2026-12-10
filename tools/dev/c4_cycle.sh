#!/bin/bash
# Paired-depth CUDA shared pass (build c4): build one target, replay the
# paired blocks with the shared pass and with MBS_PO_PAIRED_SEPARATE=1, the
# non-paired col107_off block, and compare everything with the frozen FP64
# baseline results (ref__mbs_po_gpu_double__BLOCK__c4nN, made by c4_baseline.sh).
#
# Usage: c4_cycle.sh TARGET BINARY [BUILD]
#   TARGET - gpu64 or gpu32ds; BINARY - gpu/bin/mbs_po_gpu_double or gpu/bin/mbs_po_gpu_float_ds
#   BUILD  - 1 (default) builds first, 0 reuses the existing ~/mbs/c4 binary
# Environment: MBS_BLOCK_N (default 64), MBS_REPEATS (default 2), C4_BLOCKS
# (default "col107_bal plate40_gpu"), C4_OFF (default 1: also run col107_off).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target="${1:?target}"; binary="${2:?binary}"; build="${3:-1}"
n="${MBS_BLOCK_N:-64}"; export MBS_BLOCK_N="$n"
repeats="${MBS_REPEATS:-2}"
name="$(basename "$binary")"
blocks="${C4_BLOCKS:-col107_bal plate40_gpu}"
if [ "$build" = 1 ]; then
  bash "$here/wsl_build.sh" c4 "$target" "${MBS_JOBS:-4}" > "$HOME/mbs/c4_build_$target.log" 2>&1
  code=$?
  grep -E "BUILD_OK|error|warning: .*paired" "$HOME/mbs/c4_build_$target.log" | head -30
  [ "$code" -ne 0 ] && { echo "BUILD FAILED"; tail -40 "$HOME/mbs/c4_build_$target.log"; exit "$code"; }
fi

kernels() {
  awk '/GPU timing diffract/ { for (i = 1; i <= NF; ++i) if ($i ~ /^kernels=/) { sub("kernels=", "", $i); sub("ms", "", $i); sum += $i; c++ } } END { printf "  kernel_ms_total=%.1f launches=%d\n", sum, c }' "$1/stdout.log"
  grep -c "GPU timing paired shared pass" "$1/stdout.log" | sed 's/^/  paired_shared_batches=/'
  grep -E "Paired depth CUDA diffraction|Phase 2|paired-depth pass" "$1/stdout.log" | sed 's/^/  /'
  grep -E "^gpu_paired|^gpu_diffraction_including" "$1/result/result_phase_timings.tsv" 2>/dev/null | sed 's/^/  /'
}

for block in $blocks; do
  case "$block" in
    col107_bal) lowerfile=result_depth16.dat ;;
    plate40_gpu) lowerfile=result_depth12.dat ;;
    *) lowerfile="" ;;
  esac
  ref="$HOME/mbs/blocks/ref__mbs_po_gpu_double__${block}__c4n$n"
  sharedDir="$HOME/mbs/blocks/c4__${name}__${block}__c4n$n"
  sepDir="$HOME/mbs/blocks/c4__${name}__${block}__c4n${n}sep"
  echo "== $block n=$n binary=$name"
  MBS_BLOCK_TAG="c4n$n" MBS_GPU_TIMING=1 bash "$here/block.sh" c4 "$binary" "$block" "$repeats" | grep BLOCK
  kernels "$sharedDir"
  MBS_PO_PAIRED_SEPARATE=1 MBS_BLOCK_TAG="c4n${n}sep" MBS_GPU_TIMING=1 bash "$here/block.sh" c4 "$binary" "$block" "$repeats" | grep BLOCK
  kernels "$sepDir"
  for f in result.dat $lowerfile; do
    echo "  $f"
    printf '    shared vs ref64:   '; python3 "$here/compare_dat.py" "$ref/result/$f" "$sharedDir/result/$f"
    printf '    separate vs ref64: '; python3 "$here/compare_dat.py" "$ref/result/$f" "$sepDir/result/$f"
    printf '    shared vs separate: '; python3 "$here/compare_dat.py" "$sepDir/result/$f" "$sharedDir/result/$f"
  done
done

if [ "${C4_OFF:-1}" = 1 ]; then
  block=col107_off
  ref="$HOME/mbs/blocks/ref__mbs_po_gpu_double__${block}__c4n$n"
  refSame="$HOME/mbs/blocks/ref__${name}__${block}__c4n$n"
  out="$HOME/mbs/blocks/c4__${name}__${block}__c4n$n"
  echo "== $block n=$n binary=$name"
  MBS_BLOCK_TAG="c4n$n" MBS_GPU_TIMING=1 bash "$here/block.sh" c4 "$binary" "$block" "$repeats" | grep BLOCK
  kernels "$out"
  printf '    vs ref64: '; python3 "$here/compare_dat.py" "$ref/result/result.dat" "$out/result/result.dat"
  printf '    vs ref same binary: '; python3 "$here/compare_dat.py" "$refSame/result/result.dat" "$out/result/result.dat"
  # Timing of the same block on the frozen baseline binary right now (same machine load).
  MBS_BLOCK_TAG="c4n${n}t" MBS_GPU_TIMING=1 bash "$here/block.sh" ref "$binary" "$block" "$repeats" | grep BLOCK
  kernels "$HOME/mbs/blocks/ref__${name}__${block}__c4n${n}t"
fi
