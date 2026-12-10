#!/bin/bash
# Freeze the baseline binaries and their block results as fixed references:
#   ~/mbs/ref/{cpu,gpu}/bin/*      copies of the binaries built in ~/mbs/base
#   ~/mbs/blocks/ref__NAME__BLOCK  copies of ~/mbs/blocks/base__NAME__BLOCK
# Existing reference binaries are never overwritten, so a later rebuild of
# ~/mbs/base from a changed tree cannot silently replace the baseline.
set -euo pipefail
mkdir -p "$HOME/mbs/ref/cpu/bin" "$HOME/mbs/ref/gpu/bin"
for side in cpu gpu; do
  for file in "$HOME/mbs/base/$side/bin/"*; do
    [ -f "$file" ] || continue
    dest="$HOME/mbs/ref/$side/bin/$(basename "$file")"
    if [ -e "$dest" ]; then echo "kept   $dest"; else cp -p "$file" "$dest"; echo "frozen $dest"; fi
  done
done
for dir in "$HOME/mbs/blocks/"base__*; do
  [ -d "$dir" ] || continue
  dest="$HOME/mbs/blocks/ref__${dir##*/base__}"
  if [ -e "$dest" ]; then echo "kept   $dest"; else cp -rp "$dir" "$dest"; echo "frozen $dest"; fi
done
ls -la "$HOME/mbs/ref/cpu/bin" "$HOME/mbs/ref/gpu/bin"
