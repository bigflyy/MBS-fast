#!/bin/bash
# Plan 02, job 4: role-3 (staged balanced child) pricing fallback, then where the
# GPU waits on the change-12 build.
#  - rebuild ~/mbs/gb (CPU, double-single, FP64), CLI tests
#  - cutoff/staged probes of tests/run_fullauto_staged_upgrade_tests.sh (the
#    script needs ripgrep, which WSL lacks: same compile line with find)
#  - GPU busy share during 2 whole runs of col5_e05 (gpu_busy.py)
# The log ends with T_JOB4_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for target in cpu gpu32ds gpu64; do
  timeout -k 10 1800 bash "$here/wsl_build.sh" gb "$target" 8 > ~/mbs/gb_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error" ~/mbs/gb_build_$target.log | head -20; exit 1; }
  tail -1 ~/mbs/gb_build_$target.log
done
echo "== CLI tests"
(cd ~/mbs/gb && timeout -k 10 600 bash tests/run_cli_tests.sh > ~/mbs/gb_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/gb_cli.log) fail=$(grep -c 'FAIL' ~/mbs/gb_cli.log)"
echo "== cutoff and staged probes"
root=~/mbs/gb; out=~/mbs/runs/t4_probes; rm -rf "$out"; mkdir -p "$out"
cpu_bin=$(ls $root/cpu/bin/* 2>/dev/null | head -1)
mapfile -t objects < <(find "$root/cpu/build/obj" -name '*.o' | grep -vE '/(main|FullAuto)\.o$')
for probe in staged_upgrade staged_cost cutoff_subset cutoff_control_subset; do
  timeout -k 10 600 /usr/bin/mpicxx -std=c++11 -O1 -fopenmp -DUSE_MPI -I"$root/src" -I"$root/src/cuda" \
    "$root/tests/fullauto_${probe}_probe.cpp" "${objects[@]}" -lm -lgomp -o "$out/${probe}_probe" 2> "$out/${probe}_build.log" \
    || { echo "  $probe: COMPILE FAILED"; tail -5 "$out/${probe}_build.log"; continue; }
  args=("$out/$probe"); [ "$probe" != staged_cost ] && args+=("$cpu_bin")
  timeout -k 10 900 "$out/${probe}_probe" "${args[@]}" > "$out/$probe.log" 2>&1; echo "  $probe exit=$? $(tail -n 1 "$out/$probe.log")"
done
echo "== GPU busy, 2 runs on gb"
export MBS_E2E_THREADS=auto MBS_RUN_TIMEOUT=600
smi=/usr/lib/wsl/lib/nvidia-smi
for i in 1 2; do
  tag="t4_r$i"; samples="$HOME/mbs/runs/gpu_busy_$tag.csv"
  "$smi" --query-gpu=timestamp,utilization.gpu,memory.used --format=csv,noheader,nounits -lms 100 > "$samples" &
  sampler=$!
  MBS_E2E_TAG="$tag" timeout -k 10 700 bash "$here/e2e_fullauto.sh" col5_e05 "gb:gpu/bin/mbs_po_gpu_float_ds" | grep -E "RUN_DONE"
  kill "$sampler" 2>/dev/null; wait "$sampler" 2>/dev/null
  python3 "$here/gpu_busy.py" "$samples" "$HOME/mbs/runs/e2e_col5_e05__gb__mbs_po_gpu_float_ds__$tag/out"
done
echo T_JOB4_DONE
