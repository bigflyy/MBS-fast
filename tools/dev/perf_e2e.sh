#!/bin/bash
# Sample a whole col5_e05 fullauto run (controller and its persistent workers)
# with perf (user-space cpu-clock), then print the hottest symbols overall and
# per process.
# Usage: perf_e2e.sh BUILD TAG [extra environment assignments...]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build="${1:?build}"; tag="${2:?tag}"; shift 2
perf="$HOME/mbs/perf_pkg/perf"
mkdir -p "$HOME/mbs/perf"
data="$HOME/mbs/perf/e2e_$tag.data"
bin=gpu/bin/mbs_po_gpu_float_ds
wrapdir="$HOME/mbs/perfwrap_e2e_$tag"
rm -rf "$wrapdir"; mkdir -p "$wrapdir/gpu/bin"
# The controller re-executes its own binary for workers (fork+exec of argv[0]
# path), so the wrapper must not be what workers run: record the controller
# process tree instead (perf follows forked children).
cat > "$wrapdir/$bin" <<EOF
#!/bin/bash
exec "$perf" record -q -F 499 -e cpu-clock:u -o "$data" -- "$HOME/mbs/$build/$bin" "\$@"
EOF
chmod +x "$wrapdir/$bin"
ln -sfn "$wrapdir" "$HOME/mbs/perfwrap_e2e"
env "$@" MBS_E2E_TAG="perf_$tag" bash "$here/e2e_fullauto.sh" col5_e05 "perfwrap_e2e:$bin" | head -3
"$perf" report -i "$data" --no-children -n --sort comm --stdio 2>/dev/null | grep -E '^ +[0-9]' | head -8
"$perf" report -i "$data" --no-children -n --sort dso --stdio 2>/dev/null | grep -E '^ +[0-9]' | head -8
"$perf" report -i "$data" --no-children -n --sort symbol --stdio 2>/dev/null | grep -E '^ +[0-9]' | sed 's/ \{3,\}/  /g' | cut -c1-160 | head -60
