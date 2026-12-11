#!/bin/bash
# Copy the tree to ~/mbs/probes, build the given repository probe targets with
# the root Makefile and run the stand-alone ones.
# Usage: probes.sh [JOBS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
jobs="${1:-8}"
dest="$HOME/mbs/probes"
mkdir -p "$dest"
rsync -a --delete --exclude .git --exclude 'bin/' --exclude 'build/' --exclude 'tests/.build/' \
      --exclude 'tests/.adaptive/' --exclude '*.o' --exclude '*.d' "$here"/ "$dest"/
cd "$dest"
start=$(date +%s)
make -j"$jobs" bin/fullauto_preparation_probe bin/fullauto_short_packet_probe > probes_build.log 2>&1 \
  || { tail -40 probes_build.log; exit 1; }
echo "PROBES_BUILT seconds=$(( $(date +%s) - start ))"
rm -rf /tmp/mbs_prep_probe
./bin/fullauto_preparation_probe /tmp/mbs_prep_probe; echo "preparation_probe exit=$?"
