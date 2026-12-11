#!/bin/bash
# Rebuild the double-single CUDA build in ~/mbs/work and run one whole fullauto
# case with MBSDEV_COMMAND_LOG, which records every worker command and the
# worker's trace timings and prepared-beam cache counters.
# Usage: cmdlog_run.sh CASE [TAG] [CACHE_MIB] [nobuild]
#   CACHE_MIB - optional MBSDEV_TRACE_CACHE_MIB (host prepared-beam cache size)
# Output: ~/mbs/runs/cmdlog_CASE[_TAG].txt and the usual e2e run folder.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
name="${1:?case}"; tag="${2:-}"
[ -n "${3:-}" ] && export MBSDEV_TRACE_CACHE_MIB="$3"
if [ "${4:-}" != nobuild ]; then
# Keep the binaries of the previous build once, as the comparison reference.
if [ ! -d "$HOME/mbs/head_bin" ] && [ -d "$HOME/mbs/work/gpu/bin" ]; then
  cp -a "$HOME/mbs/work/gpu/bin" "$HOME/mbs/head_bin"
fi
bash "$here/wsl_build.sh" work gpu32ds 8 > "$HOME/mbs/work_build_gpu32ds.log" 2>&1 || { tail -30 "$HOME/mbs/work_build_gpu32ds.log"; exit 1; }
tail -1 "$HOME/mbs/work_build_gpu32ds.log"
fi
log="$HOME/mbs/runs/cmdlog_${name}${tag:+_$tag}.txt"
rm -f "$log"
MBSDEV_COMMAND_LOG="$log" MBS_E2E_TAG="cmdlog${tag:+_$tag}" bash "$here/e2e_fullauto.sh" "$name" work:gpu/bin/mbs_po_gpu_float_ds
echo "COMMAND_LOG $log $(grep -c '^#COMMAND' "$log") commands"
