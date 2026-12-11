#!/bin/bash
# F10 third job (2026-12-11): whole fullauto runs, interleaved.
#   n4    current branch (~/mbs/cf), --threads 4 (how every earlier number was taken)
#   nauto current branch, no --threads (fullauto sizes its worker itself)
#   gw2   current branch, two GPU workers of 4 threads each (existing option)
#   up    upstream double-single (~/mbs/ref), --threads 4: same-time baseline for the report
# Usage: f10_job3.sh [AUTO_ROUNDS] [FIXED_ROUNDS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
auto_rounds="${1:-2}"; fixed_rounds="${2:-3}"
gw="MBS_E2E_THREADS=auto,MBS_E2E_EXTRA=--fullauto-gpu-workers 2 --fullauto-dispatch-threads 4"
echo "== fixed case (phi 16, depth 10), $fixed_rounds rounds"
bash "$here/eval5.sh" f10fix col5_e05_fixed "$fixed_rounds" n4=cf nauto=cf:MBS_E2E_THREADS=auto "gw2=cf:$gw"
echo "== automatic case, $auto_rounds rounds"
bash "$here/eval5.sh" f10auto col5_e05 "$auto_rounds" n4=cf nauto=cf:MBS_E2E_THREADS=auto "gw2=cf:$gw" up=ref
echo F10_JOB3_DONE
