#!/bin/bash
# One queue job: (1) run-to-run spread of the paired col5 block on the same
# double-single binary and head vs new, then the same on FP64 (builds
# ~/mbs/work gpu64 too); (2) REPEATS x (head, new default) col5_e05 whole runs,
# interleaved. Usage: eval3.sh PREFIX REPEATS [nobuild]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prefix="${1:?prefix}"; repeats="${2:-3}"
if [ "${3:-}" != nobuild ]; then
  bash "$here/wsl_build.sh" work gpu64 8 > "$HOME/mbs/work_build_gpu64.log" 2>&1 || { tail -30 "$HOME/mbs/work_build_gpu64.log"; exit 1; }
  tail -1 "$HOME/mbs/work_build_gpu64.log"
fi
blockpair() { # blockpair BINARYNAME
  local name="$1" bin="gpu/bin/$1"
  for t in a b; do
    for build in headref work; do MBS_BLOCK_N=512 MBS_BLOCK_TAG="${prefix}$t" bash "$here/block.sh" "$build" "$bin" col5_prod 1 | grep -o 'BLOCK tag=[^ ]* .*exit=[0-9]* wall_s=[0-9.]*'; done
  done
  local d="$HOME/mbs/blocks"
  for f in result.dat result_depth8.dat; do
    printf '  %-18s head a vs head b: ' "$f"; python3 "$here/compare_dat.py" "$d/headref__${name}__col5_prod__${prefix}a/result/$f" "$d/headref__${name}__col5_prod__${prefix}b/result/$f"
    printf '  %-18s new a vs new b:   ' "$f"; python3 "$here/compare_dat.py" "$d/work__${name}__col5_prod__${prefix}a/result/$f" "$d/work__${name}__col5_prod__${prefix}b/result/$f"
    printf '  %-18s head a vs new a:  ' "$f"; python3 "$here/compare_dat.py" "$d/headref__${name}__col5_prod__${prefix}a/result/$f" "$d/work__${name}__col5_prod__${prefix}a/result/$f"
  done
  for f in result_integrals.tsv result_depth8_integrals.tsv; do
    echo "  $f head a / new a (first data lines):"
    sed -n 1,3p "$d/headref__${name}__col5_prod__${prefix}a/result/$f" | cut -c1-220
    sed -n 2,3p "$d/work__${name}__col5_prod__${prefix}a/result/$f" | cut -c1-220
  done
}
echo "=== blocks, double-single"; blockpair mbs_po_gpu_float_ds
echo "=== blocks, FP64"; blockpair mbs_po_gpu_double
[ "$repeats" -gt 0 ] || exit 0
bin=gpu/bin/mbs_po_gpu_float_ds
ref="$HOME/mbs/runs/e2e_col5_e05__ref__mbs_po_gpu_double/out/mueller_fullauto.dat"
for i in $(seq 1 "$repeats"); do
  for build in headref work; do
    tag="${prefix}_r$i"
    MBS_E2E_TAG="$tag" bash "$here/e2e_fullauto.sh" col5_e05 "$build:$bin" | grep RUN_DONE
    out="$HOME/mbs/runs/e2e_col5_e05__${build}__mbs_po_gpu_float_ds__$tag/out"
    printf '  vs FP64: '; python3 "$here/compare_dat.py" "$ref" "$out/mueller_fullauto.dat"
  done
done
