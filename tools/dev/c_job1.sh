#!/bin/bash
# Plan 02 stage C, job 1: narrower phi re-check (docs/PHI_SHARED_REQUEST.md,
# "Narrower phi re-check at the chosen depth").
#  - build ~/mbs/gc (CPU, double-single, FP64) from the working tree; ~/mbs/gb
#    stays the reference (change 12 + role-3 fallback)
#  - CLI tests, cutoff/staged probes (as t_job4.sh)
#  a) FP64 col5_e05: gb then gc, decisions and answers
#  b) double-single col5_e05, 5 interleaved rounds old=gb new=gc
#  c) double-single col2_e10 (another particle), 2 rounds old=gb new=gc
#     off=gc with MBS_FULLAUTO_PHI_RECHECK_NARROW=0 (the switch restores gb)
#  c2) double-single cube (examples/cube.particle, Dmax 5 um), 1 round old/new
#  d) the phi calibrations of every run above (phi_recheck.py)
# The log ends with C_JOB1_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for target in cpu gpu32ds gpu64; do
  timeout -k 10 1800 bash "$here/wsl_build.sh" gc "$target" 8 > ~/mbs/gc_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error" ~/mbs/gc_build_$target.log | head -20; exit 1; }
  tail -1 ~/mbs/gc_build_$target.log
done
echo "== CLI tests"
(cd ~/mbs/gc && timeout -k 10 600 bash tests/run_cli_tests.sh > ~/mbs/gc_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/gc_cli.log) fail=$(grep -c 'FAIL' ~/mbs/gc_cli.log)"
echo "== cutoff and staged probes"
root=~/mbs/gc; out=~/mbs/runs/c1_probes; rm -rf "$out"; mkdir -p "$out"
cpu_bin=$(ls $root/cpu/bin/* 2>/dev/null | head -1)
mapfile -t objects < <(find "$root/cpu/build/obj" -name '*.o' | grep -vE '/(main|FullAuto)\.o$')
for probe in staged_upgrade staged_cost cutoff_subset cutoff_control_subset; do
  timeout -k 10 600 /usr/bin/mpicxx -std=c++11 -O1 -fopenmp -DUSE_MPI -I"$root/src" -I"$root/src/cuda" \
    "$root/tests/fullauto_${probe}_probe.cpp" "${objects[@]}" -lm -lgomp -o "$out/${probe}_probe" 2> "$out/${probe}_build.log" \
    || { echo "  $probe: COMPILE FAILED"; tail -5 "$out/${probe}_build.log"; continue; }
  args=("$out/$probe"); [ "$probe" != staged_cost ] && args+=("$cpu_bin")
  timeout -k 10 900 "$out/${probe}_probe" "${args[@]}" > "$out/$probe.log" 2>&1; echo "  $probe exit=$? $(tail -n 1 "$out/$probe.log")"
done
export MBS_E2E_THREADS=auto
echo "== a) FP64 col5_e05, reference build then new build"
for build in gb gc; do
  MBS_RUN_TIMEOUT=1800 MBS_E2E_TAG=c1f timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "$build:gpu/bin/mbs_po_gpu_double" | grep -E "RUN_DONE"
done
f=~/mbs/runs/e2e_col5_e05__BUILD__mbs_po_gpu_double__c1f/out
python3 "$here/decision_spread.py" ${f/BUILD/gb} ${f/BUILD/gc}
echo "  answer gc vs gb (FP64): $(python3 "$here/compare_dat.py" ${f/BUILD/gb}/mueller_fullauto.dat ${f/BUILD/gc}/mueller_fullauto.dat 2>&1 | tail -1)"
echo "== b) double-single col5_e05, 5 interleaved rounds"
export MBS_RUN_TIMEOUT=900
timeout -k 10 3600 bash "$here/eval5.sh" c1 col5_e05 5 old=gb new=gc
echo "== c) double-single col2_e10, 2 interleaved rounds, plus the switch off"
timeout -k 10 3600 bash "$here/eval5.sh" c1b col2_e10 2 old=gb new=gc off=gc:MBS_FULLAUTO_PHI_RECHECK_NARROW=0
echo "== c2) double-single cube5_e10 (other shape), 1 round old=gb new=gc"
MBS_RUN_TIMEOUT=900 timeout -k 10 2000 bash "$here/eval5.sh" c1c cube5_e10 1 old=gb new=gc
echo "== d) phi calibrations"
mkdir -p ~/mbs/runs/c1_view
for d in ~/mbs/runs/e2e_*__c1f ~/mbs/runs/e2e_*__c1_* ~/mbs/runs/e2e_*__c1b_* ~/mbs/runs/e2e_*__c1c_*; do
  [ -d "$d/out" ] && ln -sfn "$d" ~/mbs/runs/c1_view/"$(basename "$d")"
done
python3 "$here/phi_recheck.py" ~/mbs/runs/c1_view
for d in ~/mbs/runs/c1_view/*; do
  python3 - "$d/out/fullauto_history.jsonl" "$(basename "$d")" <<'PY2'
import json, sys
parts = []
for line in open(sys.argv[1], errors="replace"):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    d = e.get("data") or {}
    if e.get("event") == "phi_recheck_candidates":
        parts.append("dropped %s (prev %s)" % (d.get("dropped_phi"), d.get("previous_phi")))
    elif e.get("event") == "shared_phi_training":
        parts.append("train d%s %s%s%s" % (d.get("depth"), d.get("rules"), " shared" if d.get("shared") else "",
                                           " riders" if d.get("smaller_rules_ride_along") else ""))
print("  %s: %s" % (sys.argv[2], "; ".join(parts)))
PY2
done
echo C_JOB1_DONE
