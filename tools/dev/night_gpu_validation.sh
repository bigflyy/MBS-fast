#!/bin/bash
# One queue job: rebuild the double-single binary from the working tree, replay
# the main production block, then validate three more blocks against FP64.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MBS_JOBS="${MBS_JOBS:-4}" bash "$here/cycle_gpu.sh" gpu32ds gpu/bin/mbs_po_gpu_float_ds col107_off || exit 1
bash "$here/validate_gpu_blocks.sh" col107_bal plate40_gpu col100_back
echo "VALIDATION_DONE"
