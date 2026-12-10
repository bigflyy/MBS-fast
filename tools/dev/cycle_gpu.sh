#!/bin/bash
# One development cycle for a CUDA kernel change, as a single queue job:
# build the working tree, replay production blocks, compare with references.
#
# Usage: cycle_gpu.sh TARGET BINARY BLOCK [BLOCK...]
#   TARGET - gpu64 or gpu32ds (see wsl_build.sh)
#   BINARY - gpu/bin/mbs_po_gpu_double or gpu/bin/mbs_po_gpu_float_ds
# References, when present under ~/mbs/ref (frozen copies of baseline binaries):
#   the double-precision baseline result and the baseline result of the same binary name.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target="${1:?target}"; binary="${2:?binary}"; shift 2
bash "$here/wsl_build.sh" work "$target" "${MBS_JOBS:-6}" > "$HOME/mbs/work_build_$target.log" 2>&1
code=$?
grep -E "BUILD_OK|error|Error" "$HOME/mbs/work_build_$target.log" | head -20
[ "$code" -ne 0 ] && { echo "BUILD FAILED"; tail -30 "$HOME/mbs/work_build_$target.log"; exit "$code"; }
name="$(basename "$binary")"
for block in "$@"; do
  MBS_GPU_TIMING=1 bash "$here/block.sh" work "$binary" "$block" "${MBS_REPEATS:-2}" | grep BLOCK
  out="$HOME/mbs/blocks/work__${name}__${block}"
  awk '/GPU timing diffract/ { for (i = 1; i <= NF; ++i) if ($i ~ /^kernels=/) { sub("kernels=", "", $i); sub("ms", "", $i); sum += $i } } END { printf "  kernel_ms_total=%.1f\n", sum }' "$out/stdout.log"
  for ref in "ref__mbs_po_gpu_double__${block}" "ref__${name}__${block}"; do
    if [ -f "$HOME/mbs/blocks/$ref/result/result.dat" ]; then
      printf '  vs %s: ' "$ref"
      python3 "$here/compare_dat.py" "$HOME/mbs/blocks/$ref/result/result.dat" "$out/result/result.dat"
    fi
  done
done
