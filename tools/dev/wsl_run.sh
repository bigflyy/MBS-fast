#!/bin/bash
# Run one MBS-fast command from a WSL build folder and record time and memory.
# Usage: wsl_run.sh BUILD BINARY TAG [arguments of the program...]
#   BUILD  - build folder name under ~/mbs (base, work, ...)
#   BINARY - path inside the build folder (cpu/bin/mbs_po_mpi, gpu/bin/...)
#   TAG    - name of the output folder under ~/mbs/runs (removed first)
# The program gets "--output ~/mbs/runs/TAG/out" appended.
set -uo pipefail
build="${1:?build}"; binary="${2:?binary}"; tag="${3:?tag}"; shift 3
run="$HOME/mbs/runs/${tag:?}"
rm -rf "${run:?}"; mkdir -p "$run"
exe="$HOME/mbs/$build/$binary"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
cd "$run"
start=$(date +%s.%N)
# MBS_RUN_TIMEOUT (seconds) stops a run that takes too long; exit code 124 then.
limit=()
[ -n "${MBS_RUN_TIMEOUT:-}" ] && limit=(timeout -k 10 "$MBS_RUN_TIMEOUT")
/usr/bin/time -v -o "$run/time.txt" "${limit[@]}" "$exe" "$@" --output "$run/out" > "$run/stdout.log" 2>&1
code=$?
# Workers of a stopped controller must not outlive it (only this build's binary).
[ "$code" -eq 124 ] && pkill -f "^$exe " 2>/dev/null
end=$(date +%s.%N)
wall=$(LC_ALL=C awk -v a="$start" -v b="$end" 'BEGIN { printf "%.2f", b - a }')
user=$(sed -n 's/^\tUser time (seconds): //p' "$run/time.txt")
sys=$(sed -n 's/^\tSystem time (seconds): //p' "$run/time.txt")
rss=$(sed -n 's/^\tMaximum resident set size (kbytes): //p' "$run/time.txt")
echo "RUN_DONE tag=$tag build=$build exit=$code wall_s=$wall user_s=$user sys_s=$sys maxrss_kb=$rss"
echo "RUN_DONE tag=$tag build=$build exit=$code wall_s=$wall user_s=$user sys_s=$sys maxrss_kb=$rss" > "$run/summary.txt"
tail -4 "$run/stdout.log"
