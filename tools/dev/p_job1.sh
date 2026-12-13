#!/bin/bash
# Pull request check (2026-12-13): the port branch pr/fullauto-calibration
# (upstream main + the four calibration changes) built as ~/mbs/pr, upstream
# main unchanged built as ~/mbs/um.
#  - builds (pr: CPU, double-single, FP64; um: double-single), CLI tests on pr,
#    cutoff/staged probes on pr
#  a) FP64 col5_e05 on pr, answer against the fork's final FP64 run (gc, c1f)
#  b) double-single col5_e05, 3 interleaved rounds um vs pr
# Usage: p_job1.sh PR_SOURCE UM_SOURCE. The log ends with P_JOB1_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pr_src="${1:?port branch source}"; um_src="${2:?upstream main source}"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
build() { # name source target
  local dest="$HOME/mbs/$1"; mkdir -p "$dest"
  rsync -a --delete --exclude .git --exclude 'bin/' --exclude 'build/' --exclude 'tests/.build/' --exclude 'tests/.adaptive/' "$2"/ "$dest"/
  local start=$(date +%s)
  case "$3" in
    cpu)     (cd "$dest" && make -C cpu -j8 GIT_DESCRIBE="$1") ;;
    gpu64)   (cd "$dest" && make -C gpu fp64 GPU_ARCH=89 -j8 GIT_DESCRIBE="$1") ;;
    gpu32ds) (cd "$dest" && make -C gpu fp32_ds GPU_ARCH=89 -j8 GIT_DESCRIBE="$1") ;;
  esac > ~/mbs/${1}_build_$3.log 2>&1 && echo "BUILD_OK $1 $3 $(( $(date +%s) - start )) s" || { echo "BUILD FAILED $1 $3"; grep -E "error" ~/mbs/${1}_build_$3.log | head -20; exit 1; }
}
for t in cpu gpu32ds gpu64; do timeout -k 10 1800 bash -c "$(declare -f build); build pr '$pr_src' $t" || exit 1; done
timeout -k 10 1800 bash -c "$(declare -f build); build um '$um_src' gpu32ds" || exit 1
echo "== CLI tests (pr)"
(cd ~/mbs/pr && timeout -k 10 600 bash tests/run_cli_tests.sh > ~/mbs/pr_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/pr_cli.log) fail=$(grep -c 'FAIL' ~/mbs/pr_cli.log)"
echo "== cutoff and staged probes (pr)"
root=~/mbs/pr; out=~/mbs/runs/p1_probes; rm -rf "$out"; mkdir -p "$out"
cpu_bin=$(ls $root/cpu/bin/* 2>/dev/null | head -1)
mapfile -t objects < <(find "$root/cpu/build/obj" -name '*.o' | grep -vE '/(main|FullAuto)\.o$')
for probe in staged_upgrade staged_cost cutoff_subset cutoff_control_subset; do
  [ -f "$root/tests/fullauto_${probe}_probe.cpp" ] || { echo "  $probe: not in this tree"; continue; }
  timeout -k 10 600 /usr/bin/mpicxx -std=c++11 -O1 -fopenmp -DUSE_MPI -I"$root/src" -I"$root/src/cuda" \
    "$root/tests/fullauto_${probe}_probe.cpp" "${objects[@]}" -lm -lgomp -o "$out/${probe}_probe" 2> "$out/${probe}_build.log" \
    || { echo "  $probe: COMPILE FAILED"; tail -5 "$out/${probe}_build.log"; continue; }
  args=("$out/$probe"); [ "$probe" != staged_cost ] && args+=("$cpu_bin")
  timeout -k 10 900 "$out/${probe}_probe" "${args[@]}" > "$out/$probe.log" 2>&1; echo "  $probe exit=$? $(tail -n 1 "$out/$probe.log")"
done
export MBS_E2E_THREADS=auto
echo "== a) FP64 col5_e05 on pr"
MBS_RUN_TIMEOUT=1800 MBS_E2E_TAG=p1f timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "pr:gpu/bin/mbs_po_gpu_double" | grep RUN_DONE
f=~/mbs/runs/e2e_col5_e05__pr__mbs_po_gpu_double__p1f/out
python3 "$here/decision_spread.py" ~/mbs/runs/e2e_col5_e05__gc__mbs_po_gpu_double__c1f/out "$f"
echo "  answer pr vs fork gc (FP64): $(python3 "$here/compare_dat.py" ~/mbs/runs/e2e_col5_e05__gc__mbs_po_gpu_double__c1f/out/mueller_fullauto.dat "$f/mueller_fullauto.dat" 2>&1 | tail -1)"
echo "== b) double-single col5_e05, 3 interleaved rounds, upstream main vs port"
MBS_RUN_TIMEOUT=900 timeout -k 10 3000 bash "$here/eval5.sh" p1 col5_e05 3 um=um pr=pr
for d in ~/mbs/runs/e2e_col5_e05__pr__mbs_po_gpu_float_ds__p1_pr_r1 ~/mbs/runs/e2e_col5_e05__pr__mbs_po_gpu_double__p1f; do
  echo "  $(basename $d): $(grep -c '"event":"phi_recheck_candidates"' $d/out/fullauto_history.jsonl) re-check narrowed, $(grep -c '"event":"shared_phi_calibration"' $d/out/fullauto_history.jsonl) shared phi batches"
done
echo P_JOB1_DONE
