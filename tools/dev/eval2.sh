#!/bin/bash
# One queue job: rebuild ~/mbs/work (double-single), check that a paired block
# gives the same numbers as the branch-head binary (~/mbs/headref), then time
# the col5_e05 fullauto case alternating head and new build.
# Usage: eval2.sh PREFIX [nobuild] [blocks-only]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prefix="${1:?prefix}"
if [ "${2:-}" != nobuild ]; then
  bash "$here/wsl_build.sh" work gpu32ds 8 > "$HOME/mbs/work_build_gpu32ds.log" 2>&1 || { tail -30 "$HOME/mbs/work_build_gpu32ds.log"; exit 1; }
  tail -1 "$HOME/mbs/work_build_gpu32ds.log"
fi
# Branch-head binaries saved before this session's first rebuild.
if [ ! -x "$HOME/mbs/headref/gpu/bin/mbs_po_gpu_float_ds" ]; then
  mkdir -p "$HOME/mbs/headref/gpu"; cp -a "$HOME/mbs/head_bin" "$HOME/mbs/headref/gpu/bin"
fi
bin=gpu/bin/mbs_po_gpu_float_ds
echo "=== paired block, no pipeline (same chunking): head vs new"
for build in headref work; do MBS_BLOCK_N=512 MBS_BLOCK_TAG="$prefix" bash "$here/block.sh" "$build" "$bin" col5_prod 1 | grep BLOCK; done
a="$HOME/mbs/blocks/headref__mbs_po_gpu_float_ds__col5_prod__$prefix/result"
b="$HOME/mbs/blocks/work__mbs_po_gpu_float_ds__col5_prod__$prefix/result"
for f in "$a"/*; do
  n=$(basename "$f")
  if cmp -s "$f" "$b/$n"; then echo "  identical: $n"; else echo "  DIFFERS:   $n"; case "$n" in *.dat) python3 "$here/compare_dat.py" "$f" "$b/$n";; esac; fi
done
grep -h -i "extinction" "$a"/../stdout.log | head -3
grep -h -i "extinction" "$b"/../stdout.log | head -3
[ "${2:-}" = blocks-only ] || [ "${3:-}" = blocks-only ] && exit 0
ref="$HOME/mbs/runs/e2e_col5_e05__ref__mbs_po_gpu_double/out/mueller_fullauto.dat"
run() { # run TAG BUILD [env...]
  local tag="$1" build="$2"; shift 2
  echo "=== $tag ($build $*)"
  env "$@" MBS_E2E_TAG="${prefix}_$tag" bash "$here/e2e_fullauto.sh" col5_e05 "$build:$bin" | head -3
  local out="$HOME/mbs/runs/e2e_col5_e05__${build}__mbs_po_gpu_float_ds__${prefix}_$tag/out"
  printf '  vs FP64: '; python3 "$here/compare_dat.py" "$ref" "$out/mueller_fullauto.dat"
  grep -h -o '"combined_error95":[0-9.e-]*' "$out/fullauto_status.json" | head -1
}
run head1 headref
run new1 work
run head2 headref
run new2 work
run pipe16 work MBSDEV_PIPELINE_PACKETS=16 MBS_E2E_EXTRA=--orientation-pipeline
run pipe4 work MBSDEV_PIPELINE_PACKETS=4 MBS_E2E_EXTRA=--orientation-pipeline
