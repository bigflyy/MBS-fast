#!/bin/bash
# F10 second job (2026-12-11): noise floor of FP64 block outputs, a third build
# ~/mbs/tr2 (branch-free side test) and interleaved timing of cf, tr, tr2.
# Usage: f10_job2.sh [ROUNDS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rounds="${1:-6}"
B="$HOME/mbs/blocks"
cmp() { python3 "$here/compare_dat.py" "$1" "$2" 2>&1 | tail -1; }
blk() { bash "$here/block.sh" "$@" | grep '^BLOCK'; }
hot() { sed -n 's/.*tracing=\([0-9.]*\) s, beam preparation=\([0-9.]*\) s.*/\1 \2/p' "$1/stdout.log" | tail -1; }

if [ ! -d "$HOME/mbs/tr2" ]; then cp -a "$HOME/mbs/tr" "$HOME/mbs/tr2"; fi
for t in gpu64 gpu32ds; do
  bash "$here/wsl_build.sh" tr2 "$t" 8 > "$HOME/mbs/tr2_build_$t.log" 2>&1 || { echo "BUILD_FAIL $t"; tail -20 "$HOME/mbs/tr2_build_$t.log"; exit 1; }
  grep BUILD_OK "$HOME/mbs/tr2_build_$t.log"
done

echo "== FP64 col5_prod: repeat runs (noise floor) and tr2"
for b in cf tr tr2; do MBS_BLOCK_TAG=f10r blk "$b" gpu/bin/mbs_po_gpu_double col5_prod 1; done
d() { echo "$B/${1}__mbs_po_gpu_double__col5_prod__${2}/result/result.dat"; }
echo "cf  run1 vs cf  run2: $(cmp "$(d cf f10)" "$(d cf f10r)")"
echo "tr  run1 vs tr  run2: $(cmp "$(d tr f10)" "$(d tr f10r)")"
echo "tr  vs tr2          : $(cmp "$(d tr f10)" "$(d tr2 f10r)")"
echo "cf  vs tr2          : $(cmp "$(d cf f10)" "$(d tr2 f10r)")"
echo "== FP64 col5_prod, 1 thread, cf vs tr (orientation order fixed)"
for b in cf tr; do MBS_BLOCK_THREADS=1 MBS_BLOCK_N=512 MBS_BLOCK_TAG=f10s blk "$b" gpu/bin/mbs_po_gpu_double col5_prod 1; done
echo "cf vs tr, 1 thread: $(cmp "$B/cf__mbs_po_gpu_double__col5_prod__f10s/result/result.dat" "$B/tr__mbs_po_gpu_double__col5_prod__f10s/result/result.dat")"

tsv="$HOME/mbs/runs/f10_timing.tsv"; : > "$tsv"
order=(cf tr tr2)
for r in $(seq 1 "$rounds"); do
  for k in 0 1 2; do
    b=${order[$(( (k + r) % 3 ))]}
    line=$(MBS_BLOCK_THREADS=2 MBS_BLOCK_N=2048 MBS_BLOCK_TAG=f10u blk "$b" gpu/bin/mbs_po_gpu_float_ds col5_prod 1)
    w=$(sed -n 's/.*wall_s=\([0-9.]*\).*/\1/p' <<< "$line")
    printf 'col5\t%s\t%s\t%s %s\n' "$b" "$w" $(hot "$B/${b}__mbs_po_gpu_float_ds__col5_prod__f10u") | tee -a "$tsv"
    line=$(MBS_BLOCK_THREADS=2 MBS_BLOCK_N=256 MBS_BLOCK_TAG=f10u blk "$b" gpu/bin/mbs_po_gpu_float_ds drox_gpu 1)
    w=$(sed -n 's/.*wall_s=\([0-9.]*\).*/\1/p' <<< "$line")
    printf 'drox\t%s\t%s\t%s %s\n' "$b" "$w" $(hot "$B/${b}__mbs_po_gpu_float_ds__drox_gpu__f10u") | tee -a "$tsv"
  done
done
echo "== medians: block build wall trace_cpu prep_cpu (n)"
python3 - "$tsv" <<'PY'
import sys, statistics, collections
rows = collections.defaultdict(list)
for line in open(sys.argv[1]):
    p = line.split()
    if len(p) >= 5:
        rows[(p[0], p[1])].append([float(x) for x in p[2:5]])
for key in sorted(rows):
    cols = list(zip(*rows[key]))
    print(key[0], key[1], " ".join("%.3f" % statistics.median(c) for c in cols), "(%d)" % len(rows[key]))
PY
echo F10_JOB2_DONE
