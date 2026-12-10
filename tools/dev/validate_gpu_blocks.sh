#!/bin/bash
# Run production blocks on the frozen reference binaries and on the work build,
# then print kernel times and the numerical differences against double precision.
#
# Usage: validate_gpu_blocks.sh BLOCK [BLOCK...]
# For each block: ref double, ref double-single (upstream), work double-single.
# A reference result that already exists is reused.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kernel_ms() {
  awk '/GPU timing diffract/ { for (i = 1; i <= NF; ++i) if ($i ~ /^kernels=/) { sub("kernels=", "", $i); sub("ms", "", $i); sum += $i } } END { printf "%.1f", sum }' "$1"
}
for block in "$@"; do
  echo "=== $block"
  for pair in "ref gpu/bin/mbs_po_gpu_double" "ref gpu/bin/mbs_po_gpu_float_ds" "work gpu/bin/mbs_po_gpu_float_ds"; do
    set -- $pair
    build="$1"; binary="$2"
    out="$HOME/mbs/blocks/${build}__$(basename "$binary")__${block}"
    if [ "$build" = ref ] && [ -f "$out/result/result.dat" ]; then
      echo "reused $out"
    else
      MBS_GPU_TIMING=1 bash "$here/block.sh" "$build" "$binary" "$block" 1 | grep BLOCK
    fi
    echo "  kernel_ms_total=$(kernel_ms "$out/stdout.log")"
  done
  reference="$HOME/mbs/blocks/ref__mbs_po_gpu_double__${block}/result"
  for candidate in "ref__mbs_po_gpu_float_ds" "work__mbs_po_gpu_float_ds"; do
    for file in "$reference"/result*.dat; do
      name="$(basename "$file")"
      other="$HOME/mbs/blocks/${candidate}__${block}/result/$name"
      [ -f "$other" ] || { echo "  MISSING $other"; continue; }
      printf '  %s %s vs double: ' "$candidate" "$name"
      python3 "$here/compare_dat.py" "$file" "$other"
    done
  done
done
