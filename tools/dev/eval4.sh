#!/bin/bash
# Interleaved whole runs of one case on the branch-head binary (~/mbs/headref)
# and the new build (~/mbs/work), each compared with the first head run.
# Usage: eval4.sh PREFIX CASE REPEATS [BINARYNAME]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prefix="${1:?prefix}"; name="${2:?case}"; repeats="${3:-3}"; binname="${4:-mbs_po_gpu_float_ds}"
bin="gpu/bin/$binname"
first=""
for i in $(seq 1 "$repeats"); do
  for build in headref work; do
    tag="${prefix}_r$i"
    MBS_E2E_TAG="$tag" bash "$here/e2e_fullauto.sh" "$name" "$build:$bin" | grep RUN_DONE
    out="$HOME/mbs/runs/e2e_${name}__${build}__${binname}__$tag/out"
    [ -z "$first" ] && first="$out/mueller_fullauto.dat"
    printf '  vs first head run: '; python3 "$here/compare_dat.py" "$first" "$out/mueller_fullauto.dat"
    python3 "$here/history_profile.py" "$out" | sed -n 2,5p
    grep -h -o '"combined_error95":[0-9.e-]*' "$out/fullauto_status.json" | head -1
  done
done
