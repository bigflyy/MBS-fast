#!/bin/bash
# F10 sixth job (2026-12-11): where does the 1e-13 FP64 difference between ~/mbs/cf
# and ~/mbs/tr come from? ~/mbs/c0 = copy of tr with the committed (HEAD)
# Intersection.h put back, rebuilt incrementally (FP64 only). Then c0 is compared
# with cf (same source) and with tr (only the side test differs).
# Usage: f10_job6.sh HEAD_INTERSECTION_H
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
B="$HOME/mbs/blocks"
cmpdat() { python3 "$here/compare_dat.py" "$1" "$2" 2>&1 | tail -1; }
[ -d "$HOME/mbs/c0" ] || cp -a "$HOME/mbs/tr" "$HOME/mbs/c0"
cp "$1" "$HOME/mbs/c0/src/geometry/Intersection.h"
start=$(date +%s)
make -C "$HOME/mbs/c0/gpu" fp64 GPU_ARCH=89 -j8 GIT_DESCRIBE=c0-head-intersection > "$HOME/mbs/c0_build_gpu64.log" 2>&1 || { tail -20 "$HOME/mbs/c0_build_gpu64.log"; exit 1; }
echo "BUILD_OK c0 gpu64 seconds=$(( $(date +%s) - start ))"
for spec in "1 512 g1" "4 2048 g4"; do
  set -- $spec
  MBS_BLOCK_THREADS=$1 MBS_BLOCK_N=$2 MBS_BLOCK_TAG=$3 bash "$here/block.sh" c0 gpu/bin/mbs_po_gpu_double col5_prod 1 | grep '^BLOCK'
  f="$B/c0__mbs_po_gpu_double__col5_prod__$3/result/result.dat"
  echo "threads=$1 c0 vs cf: $(cmpdat "$f" "${f/c0__/cf__}")"
  echo "threads=$1 c0 vs tr: $(cmpdat "$f" "${f/c0__/tr__}")"
done
echo F10_JOB6_DONE
