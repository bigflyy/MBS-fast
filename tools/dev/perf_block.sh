#!/bin/bash
# Sample one block replay with perf (user-space cpu-clock) and print the hottest
# functions. perf comes from the Ubuntu package unpacked in ~/mbs/perf_pkg (no root).
# Usage: perf_block.sh BUILD BINARY BLOCK [TAG]
# Output: ~/mbs/perf/TAG.data and TAG.txt (report by symbol), printed head.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build="${1:?build}"; binary="${2:?binary}"; block="${3:?block}"; tag="${4:-${build}_${block}}"
perf="$HOME/mbs/perf_pkg/perf"
mkdir -p "$HOME/mbs/perf"
out="$HOME/mbs/perf/$tag"
exe="$HOME/mbs/$build/$binary"
# Wrap the program: block.sh runs "$exe", so point it at a wrapper that records.
wrap="$HOME/mbs/perf/wrap_$tag.sh"
cat > "$wrap" <<EOF
#!/bin/bash
exec "$perf" record -q -F 1999 -e cpu-clock:u -o "$out.data" -- "$exe" "\$@"
EOF
chmod +x "$wrap"
mkdir -p "$HOME/mbs/perfwrap/$(dirname "$binary")"
ln -sf "$wrap" "$HOME/mbs/perfwrap/$binary"
bash "$here/block.sh" perfwrap "$binary" "$block" 1
"$perf" report -i "$out.data" --no-children --sort symbol --stdio 2>/dev/null | grep -v '^$' > "$out.txt"
"$perf" report -i "$out.data" --no-children --sort dso --stdio 2>/dev/null | grep '%' | head -8
grep '%' "$out.txt" | grep -v '^ *|' | grep -v -- '--' | head -45
