#!/bin/bash
# F10 fourth job (2026-12-11): guarded side test (cheap value, old expression near
# the tolerance band edge) rebuilt in ~/mbs/tr; FP64 equality with ~/mbs/cf and
# interleaved timing.
# Usage: f10_job4.sh [ROUNDS]
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rounds="${1:-6}"
B="$HOME/mbs/blocks"
cmpdat() { python3 "$here/compare_dat.py" "$1" "$2" 2>&1 | tail -1; }
blk() { bash "$here/block.sh" "$@" | grep '^BLOCK'; }
hot() { sed -n 's/.*tracing=\([0-9.]*\) s, beam preparation=\([0-9.]*\) s.*/\1 \2/p' "$1/stdout.log" | tail -1; }

for t in gpu64 gpu32ds cpu; do
  bash "$here/wsl_build.sh" tr "$t" 8 > "$HOME/mbs/tr_build_$t.log" 2>&1 || { echo "BUILD_FAIL $t"; tail -20 "$HOME/mbs/tr_build_$t.log"; exit 1; }
  grep BUILD_OK "$HOME/mbs/tr_build_$t.log"
done

echo "== FP64 equality, guarded tr vs cf"
for spec in "gpu/bin/mbs_po_gpu_double col5_prod 4 2048" "gpu/bin/mbs_po_gpu_double col5_prod 1 512" \
            "gpu/bin/mbs_po_gpu_double drox_gpu 4 64" "gpu/bin/mbs_po_gpu_double col107_bal 4 256" \
            "cpu/bin/mbs_po_mpi plate40_cpu 4 64" "gpu/bin/mbs_po_gpu_float_ds col5_prod 1 512"; do
  set -- $spec; bin=$1; block=$2; th=$3; n=$4; name=$(basename "$bin"); tag="g${th}"
  for b in cf tr; do MBS_BLOCK_THREADS=$th MBS_BLOCK_N=$n MBS_BLOCK_TAG=$tag blk "$b" "$bin" "$block" 1; done
  for f in "$B/cf__${name}__${block}__${tag}/result/"*.dat; do
    g="${f/cf__/tr__}"
    echo "$name $block threads=$th $(basename "$f"): $(cmpdat "$f" "$g") | bytes equal: $(cmp -s "$f" "$g" && echo yes || echo no)"
  done
done

tsv="$HOME/mbs/runs/f10_timing4.tsv"; : > "$tsv"
for r in $(seq 1 "$rounds"); do
  if [ $((r % 2)) -eq 1 ]; then order=(cf tr); else order=(tr cf); fi
  for b in "${order[@]}"; do
    for block in col5_prod drox_gpu; do
      n=2048; [ "$block" = drox_gpu ] && n=256
      line=$(MBS_BLOCK_THREADS=2 MBS_BLOCK_N=$n MBS_BLOCK_TAG=f10v blk "$b" gpu/bin/mbs_po_gpu_float_ds "$block" 1)
      w=$(sed -n 's/.*wall_s=\([0-9.]*\).*/\1/p' <<< "$line")
      printf '%s\t%s\t%s\t%s %s\n' "$block" "$b" "$w" $(hot "$B/${b}__mbs_po_gpu_float_ds__${block}__f10v") | tee -a "$tsv"
    done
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
echo F10_JOB4_DONE
