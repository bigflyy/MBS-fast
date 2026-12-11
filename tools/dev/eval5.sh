#!/bin/bash
# Interleaved whole runs of one fullauto case on several variants. A variant is
# NAME=BUILD or NAME=BUILD:VAR=VALUE,VAR=VALUE (environment for that run only).
# Every round runs each variant once, in the given order; each result is
# compared with the first run of the first variant.
# Usage: eval5.sh PREFIX CASE REPEATS VARIANT...
# Output: one line per run (wall, CPU, RSS, requests, difference), then medians.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prefix="${1:?prefix}"; name="${2:?case}"; repeats="${3:?repeats}"; shift 3
bin=gpu/bin/mbs_po_gpu_float_ds
first=""
summary="$HOME/mbs/runs/eval5_${prefix}.tsv"
: > "$summary"
for i in $(seq 1 "$repeats"); do
  for variant in "$@"; do
    vname="${variant%%=*}"; rest="${variant#*=}"
    build="${rest%%:*}"; envs=""; [ "$rest" != "$build" ] && envs="${rest#*:}"
    tag="${prefix}_${vname}_r$i"
    envargs=(); IFS=',' read -ra pairs <<< "$envs"; for p in "${pairs[@]}"; do [ -n "$p" ] && envargs+=("$p"); done
    line=$(env "${envargs[@]}" MBS_E2E_TAG="$tag" bash "$here/e2e_fullauto.sh" "$name" "$build:$bin" | grep RUN_DONE)
    out="$HOME/mbs/runs/e2e_${name}__${build}__mbs_po_gpu_float_ds__$tag/out"
    [ -z "$first" ] && first="$out/mueller_fullauto.dat"
    diff=$(python3 "$here/compare_dat.py" "$first" "$out/mueller_fullauto.dat" 2>&1 | tail -1)
    req=$(python3 "$here/history_profile.py" "$out" | sed -n 's/^inside worker requests.*(\([0-9]*\) requests.*/\1/p')
    wall=$(sed -n 's/.*wall_s=\([0-9.]*\).*/\1/p' <<< "$line"); user=$(sed -n 's/.*user_s=\([0-9.]*\).*/\1/p' <<< "$line")
    rss=$(sed -n 's/.*maxrss_kb=\([0-9]*\).*/\1/p' <<< "$line"); code=$(sed -n 's/.*exit=\([0-9]*\).*/\1/p' <<< "$line")
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$vname" "$i" "$wall" "$user" "$rss" "$req" "$code" >> "$summary"
    echo "$vname r$i exit=$code wall=$wall user=$user rss_kb=$rss requests=$req | $diff"
  done
done
echo "== medians (wall s, user s) per variant"
python3 - "$summary" <<'PY'
import sys, statistics
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1]) if l.strip()]
names = []
for r in rows:
    if r[0] not in names:
        names.append(r[0])
for n in names:
    w = [float(r[2]) for r in rows if r[0] == n and r[2]]
    u = [float(r[3]) for r in rows if r[0] == n and r[3]]
    print("%-12s runs %d  wall median %.1f (%s)  user median %.1f"
          % (n, len(w), statistics.median(w), ", ".join("%.1f" % x for x in w), statistics.median(u)))
PY
