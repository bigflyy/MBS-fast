#!/bin/bash
# Copy the Windows working tree into a WSL build folder and build it there.
# Usage: wsl_build.sh NAME TARGET [JOBS]
#   NAME   - build folder name under ~/mbs (for example base, work)
#   TARGET - cpu, gpu64 or gpu32ds
#   JOBS   - parallel compile jobs (default 6)
# The source is taken from the folder this script lives in (two levels up).
set -euo pipefail
name="${1:?build folder name}"
target="${2:?cpu, gpu64 or gpu32ds}"
jobs="${3:-6}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dest="$HOME/mbs/${name:?}"
mkdir -p "$dest"
rsync -a --delete --exclude .git --exclude 'bin/' --exclude 'build/' \
      --exclude 'tests/.build/' --exclude 'tests/.adaptive/' "$here"/ "$dest"/
describe="$(git -C "$here" describe --tags --always --dirty --long 2>/dev/null || echo unknown)"
cd "$dest"
start=$(date +%s)
case "$target" in
  cpu)     make -C cpu -j"$jobs" GIT_DESCRIBE="$describe" ;;
  gpu64)   make -C gpu fp64 GPU_ARCH="${GPU_ARCH:-89}" -j"$jobs" GIT_DESCRIBE="$describe" ;;
  gpu32ds) make -C gpu fp32_ds GPU_ARCH="${GPU_ARCH:-89}" -j"$jobs" GIT_DESCRIBE="$describe" ;;
  gpu32c)  make -C gpu fp32_consumer GPU_ARCH="${GPU_ARCH:-89}" -j"$jobs" GIT_DESCRIBE="$describe" ;;
  *) echo "unknown target $target" >&2; exit 2 ;;
esac
echo "BUILD_OK name=$name target=$target describe=$describe seconds=$(( $(date +%s) - start ))"
