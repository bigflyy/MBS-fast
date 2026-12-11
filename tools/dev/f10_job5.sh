#!/bin/bash
# F10 fifth job (2026-12-11): more interleaved automatic whole runs.
#   n4     current branch (~/mbs/cf), --threads 4
#   gw2    current branch, --fullauto-gpu-workers 2 --fullauto-dispatch-threads 4
#   gw2tr  same with the guarded clipping side test (~/mbs/tr)
#   up     upstream double-single (~/mbs/ref), --threads 4
# Usage: f10_job5.sh [ROUNDS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rounds="${1:-3}"
gw="MBS_E2E_THREADS=auto,MBS_E2E_EXTRA=--fullauto-gpu-workers 2 --fullauto-dispatch-threads 4"
bash "$here/eval5.sh" f10auto2 col5_e05 "$rounds" n4=cf "gw2=cf:$gw" "gw2tr=tr:$gw" up=ref
echo F10_JOB5_DONE
