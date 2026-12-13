#!/bin/bash
# Final report check (2026-12-13): the README column, upstream double-single
# (~/mbs/ref, frozen upstream binaries) against the final branch build
# (~/mbs/gc), 3 interleaved rounds, each program with its own default threads
# and workers. The log ends with R_JOB1_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
export MBS_E2E_THREADS=auto MBS_RUN_TIMEOUT=900
timeout -k 10 3600 bash "$here/eval5.sh" r1 col5_e05 3 up=ref new=gc
echo R_JOB1_DONE
