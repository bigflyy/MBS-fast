#!/bin/bash
# F10 (2026-12-11): one queue job for the clipping side-test change.
# Builds ~/mbs/tr from the working tree (starting from a copy of ~/mbs/cf so the
# builds are incremental), checks FP64 equality against ~/mbs/cf on replay
# blocks, then times the double-single col5_prod block, cf and tr alternating.
# Usage: f10_job.sh [ROUNDS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rounds="${1:-4}"
cmp() { python3 "$here/compare_dat.py" "$1" "$2" 2>&1 | tail -2; }
blk() { bash "$here/block.sh" "$@" | grep '^BLOCK'; }
hot() { sed -n 's/.*tracing=\([0-9.]*\) s, beam preparation=\([0-9.]*\) s.*/trace_cpu=\1 prep_cpu=\2/p' "$1/stdout.log" | tail -1; }

if [ ! -d "$HOME/mbs/tr" ]; then cp -a "$HOME/mbs/cf" "$HOME/mbs/tr"; fi
for t in gpu64 gpu32ds cpu; do
  bash "$here/wsl_build.sh" tr "$t" 8 > "$HOME/mbs/tr_build_$t.log" 2>&1 || { echo "BUILD_FAIL $t"; tail -20 "$HOME/mbs/tr_build_$t.log"; exit 1; }
  grep BUILD_OK "$HOME/mbs/tr_build_$t.log"
done

echo "== FP64 equality (tr vs cf)"
B="$HOME/mbs/blocks"
for spec in "gpu/bin/mbs_po_gpu_double col5_prod" "gpu/bin/mbs_po_gpu_double drox_gpu" "gpu/bin/mbs_po_gpu_double col107_bal" "cpu/bin/mbs_po_mpi plate40_cpu"; do
  set -- $spec; bin=$1; block=$2; name=$(basename "$bin")
  for b in cf tr; do MBS_BLOCK_TAG=f10 blk "$b" "$bin" "$block" 1; done
  for f in "$B/cf__${name}__${block}__f10/result"*.dat "$B/cf__${name}__${block}__f10/result/"*.dat; do
    [ -f "$f" ] || continue
    g="${f/cf__/tr__}"
    echo "$block $(basename "$f"): $(cmp "$f" "$g" | tr '\n' ' ')"
  done
done

echo "== DS timing col5_prod N=4096, alternating"
for r in $(seq 1 "$rounds"); do
  for b in cf tr; do
    line=$(MBS_BLOCK_N=4096 MBS_BLOCK_TAG=f10t blk "$b" gpu/bin/mbs_po_gpu_float_ds col5_prod 1)
    echo "$b r$r $(sed -n 's/.*\(wall_s=[0-9.]*\).*/\1/p' <<< "$line") $(hot "$B/${b}__mbs_po_gpu_float_ds__col5_prod__f10t")"
  done
done
f="$B/cf__mbs_po_gpu_float_ds__col5_prod__f10t/result"
echo "DS tr vs cf (last round): $(cmp "$(ls "$f"/*.dat | head -1)" "$(ls "${f/cf__/tr__}"/*.dat | head -1)" | tr '\n' ' ')"
echo F10_JOB_DONE
