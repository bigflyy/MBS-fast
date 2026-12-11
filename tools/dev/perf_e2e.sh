#!/bin/bash
# Sample a whole fullauto run (controller and its persistent workers) with perf
# (user-space cpu-clock), then print the hottest symbols overall, per process,
# and for the controller process alone.
# Usage: perf_e2e.sh BUILD TAG [extra environment assignments...]
# Environment: MBS_PERF_CASE (default col5_e05), a case of e2e_fullauto.sh.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build="${1:?build}"; tag="${2:?tag}"; shift 2
case_name="${MBS_PERF_CASE:-col5_e05}"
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
env "$@" MBS_E2E_TAG="perf_$tag" bash "$here/e2e_fullauto.sh" "$case_name" "perfwrap_e2e:$bin" | head -3
echo "== by process"
"$perf" report -i "$data" --no-children -n --sort pid --stdio 2>/dev/null | grep -E '^ +[0-9]' | head -8
echo "== by library"
"$perf" report -i "$data" --no-children -n --sort dso --stdio 2>/dev/null | grep -E '^ +[0-9]' | head -8
echo "== by symbol, all processes"
"$perf" report -i "$data" --no-children -n --sort symbol --stdio 2>/dev/null | grep -E '^ +[0-9]' | sed 's/ \{3,\}/  /g' | cut -c1-160 | head -50
# The controller is the process that ran first (lowest pid in the recording).
controller=$("$perf" report -i "$data" --no-children -n --sort pid --stdio 2>/dev/null | grep -E '^ +[0-9]' \
  | sed -E 's/.* ([0-9]+):.*/\1/' | sort -n | head -1)
echo "== controller pid $controller, by symbol"
"$perf" report -i "$data" --no-children -n --pids "$controller" --sort symbol --stdio 2>/dev/null | grep -E '^ +[0-9]' \
  | sed 's/ \{3,\}/  /g' | cut -c1-160 | head -40
