#!/bin/bash
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
python3 "$(dirname "$0")/stress_rows.py" "$HOME/mbs/work" "$HOME/mbs/ref/gpu/bin/mbs_po_gpu_double" \
  "$HOME/mbs/ref/gpu/bin/mbs_po_gpu_float_ds" "$HOME/mbs/work/gpu/bin/mbs_po_gpu_float_ds"
