#!/bin/bash
# One development cycle for a CPU change, as a single queue job: build the
# working tree, replay production blocks on the frozen reference binary and on
# the new one, and compare every result file of the block.
#
# Usage: cycle_cpu.sh BLOCK [BLOCK...]
# Environment: MBS_BLOCK_THREADS (default 4), MBS_BLOCK_N, MBS_REPEATS (default 1),
#              MBS_SKIP_BUILD=1 to reuse the existing work build.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${MBS_SKIP_BUILD:-0}" != 1 ]; then
  bash "$here/wsl_build.sh" work cpu "${MBS_JOBS:-6}" > "$HOME/mbs/work_build_cpu.log" 2>&1
  code=$?
  grep -E "BUILD_OK|error|Error" "$HOME/mbs/work_build_cpu.log" | head -20
  [ "$code" -ne 0 ] && { echo "BUILD FAILED"; tail -30 "$HOME/mbs/work_build_cpu.log"; exit "$code"; }
fi
for block in "$@"; do
  echo "=== $block"
  bash "$here/block.sh" ref cpu/bin/mbs_po_mpi "$block" "${MBS_REPEATS:-1}" | grep BLOCK
  bash "$here/block.sh" work cpu/bin/mbs_po_mpi "$block" "${MBS_REPEATS:-1}" | grep BLOCK
  reference="$HOME/mbs/blocks/ref__mbs_po_mpi__${block}/result"
  for file in "$reference"/result*.dat; do
    name="$(basename "$file")"
    printf '  %s work vs ref: ' "$name"
    python3 "$here/compare_dat.py" "$file" "$HOME/mbs/blocks/work__mbs_po_mpi__${block}/result/$name"
  done
done
