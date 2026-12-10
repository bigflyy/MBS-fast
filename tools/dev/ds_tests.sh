#!/bin/bash
# The repository's own double-single checks, run on the work build, as one queue job:
# 1. tests/test_double_single_cuda.cu: the general two-word operators on the GPU.
# 2. tests/test_gpu_reduced_profiles.py: phase cancellation on an absorbing triangulated
#    particle, with the FP64 binary as reference and each double-single binary as candidate
#    (upstream frozen copy and this fork). The test's own limit is 3e-5 of M11.
set -uo pipefail
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
work="$HOME/mbs/work"
tmp="$(mktemp -d)"
echo "== test_double_single_cuda"
/usr/local/cuda/bin/nvcc -O2 -std=c++14 -arch=sm_89 -I"$work/src/cuda" "$work/tests/test_double_single_cuda.cu" -o "$tmp/ds_cuda" && "$tmp/ds_cuda"
echo "exit=$?"
for candidate in "$HOME/mbs/ref/gpu/bin/mbs_po_gpu_float_ds" "$work/gpu/bin/mbs_po_gpu_float_ds"; do
  echo "== test_gpu_reduced_profiles: reference FP64, candidate $candidate"
  timeout 600 python3 "$work/tests/test_gpu_reduced_profiles.py" \
    --reference "$HOME/mbs/ref/gpu/bin/mbs_po_gpu_double" --candidate "$candidate" 2>&1 | tail -4
  echo "exit=${PIPESTATUS[0]}"
done
rm -rf "$tmp"
