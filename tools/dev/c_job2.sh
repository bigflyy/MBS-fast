#!/bin/bash
# Plan 02 stage C, job 2: after the code review.
#  - rebuild ~/mbs/gc (CPU, double-single, FP64) with the receipt written in Init
#  - CLI tests
#  a) the fallback that brings previous*2 back, forced: ~/mbs/gcx is a copy of gc
#     whose condition is patched to always restore; one col5_e05 run must log
#     phi_recheck_restored, score the restored phi and finish (exit 0)
#  b) receipt and resume: legacy storage with --checkpoint, col2_e10. First run
#     with MBS_FULLAUTO_PHI_RECHECK_NARROW=0, stopped after 8 s; second run, same
#     command without the variable, must resume and finish; third run with the
#     variable at 1 must be refused (resume identity changed)
#  c) one double-single col5_e05 run on the rebuilt gc (the rule still fires)
# The log ends with C_JOB2_DONE.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for target in cpu gpu32ds gpu64; do
  timeout -k 10 1800 bash "$here/wsl_build.sh" gc "$target" 8 > ~/mbs/gc_build_$target.log 2>&1 || { echo "BUILD FAILED $target"; grep -E "error" ~/mbs/gc_build_$target.log | head -20; exit 1; }
  tail -1 ~/mbs/gc_build_$target.log
done
echo "== CLI tests"
(cd ~/mbs/gc && timeout -k 10 600 bash tests/run_cli_tests.sh > ~/mbs/gc_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/gc_cli.log) fail=$(grep -c 'FAIL' ~/mbs/gc_cli.log)"
events() { # history file, event names (regex)
  python3 - "$1" "$2" <<'PY'
import json, re, sys
for line in open(sys.argv[1], errors="replace"):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    if re.fullmatch(sys.argv[2], e.get("event", "")):
        d = e.get("data") or {}
        keep = {k: d[k] for k in ("phi", "depth", "dropped_phi", "best_resolved", "projected_seconds", "score_lower_bound",
                                  "working_recheck", "candidate_resolved") if k in d}
        print("    %s %s" % (e["event"], json.dumps(keep)))
PY
}
echo "== a) forced fallback (test build gcx, not for use)"
rm -rf ~/mbs/gcx; cp -a ~/mbs/gc ~/mbs/gcx
before=$(grep -c '||(bestResolved&&meanRejected<phiCandidates.size()))break;' ~/mbs/gcx/src/FullAuto.cpp)
sed -i 's/||(bestResolved\&\&meanRejected<phiCandidates.size()))break;/)break;/' ~/mbs/gcx/src/FullAuto.cpp
echo "  patched lines: $before -> $(grep -c '||(bestResolved&&meanRejected<phiCandidates.size()))break;' ~/mbs/gcx/src/FullAuto.cpp)"
(cd ~/mbs/gcx && timeout -k 10 1200 make -C gpu fp32_ds GPU_ARCH=89 -j8 GIT_DESCRIBE=gcx-forced-restore > ~/mbs/gcx_build.log 2>&1) \
  && echo "  gcx built" || { echo "  gcx BUILD FAILED"; tail -5 ~/mbs/gcx_build.log; }
export MBS_E2E_THREADS=auto MBS_RUN_TIMEOUT=900
MBS_E2E_TAG=c2x timeout -k 10 1000 bash "$here/e2e_fullauto.sh" col5_e05 "gcx:gpu/bin/mbs_po_gpu_float_ds" | grep RUN_DONE
events ~/mbs/runs/e2e_col5_e05__gcx__mbs_po_gpu_float_ds__c2x/out/fullauto_history.jsonl 'phi_recheck_candidates|phi_recheck_restored|phi_candidate|phi_score_floor'
python3 - ~/mbs/runs/e2e_col5_e05__gcx__mbs_po_gpu_float_ds__c2x/out/calibration.json <<'PY'
import json, sys
c = json.load(open(sys.argv[1]))
print("  calibration.json: selected_phi %s, recheck_dropped_phi %s, restored %s" % (c["selected_phi"], c.get("recheck_dropped_phi"), c.get("recheck_dropped_phi_restored")))
PY
echo "== b) receipt and resume (legacy storage, --checkpoint, col2_e10)"
run=~/mbs/runs/c2_resume; rm -rf "$run"; mkdir -p "$run"
cmd=(~/mbs/gc/gpu/bin/mbs_po_gpu_float_ds --method po --ri 1.3116 0 --wavelength-um 0.532 --close --backend cuda --particle 1 2 1 --fullauto 0.10 --fullauto-storage legacy --checkpoint --output "$run/out")
MBS_FULLAUTO_PHI_RECHECK_NARROW=0 timeout -s KILL 8 "${cmd[@]}" > "$run/first.log" 2>&1; echo "  first (switch 0, stopped at 8 s) exit=$?"
echo "  receipt: $(cat "$run/out/phi_recheck_narrow_v1.txt" 2>&1) configuration.txt: $([ -f "$run/out/configuration.txt" ] && echo present || echo absent)"
timeout -k 10 900 "${cmd[@]}" > "$run/second.log" 2>&1; echo "  second (no variable) exit=$? $(tail -1 "$run/second.log" | cut -c1-160)"
MBS_FULLAUTO_PHI_RECHECK_NARROW=1 timeout -k 10 300 "${cmd[@]}" > "$run/third.log" 2>&1; echo "  third (switch 1) exit=$? $(grep -m1 -oE 'resume inputs[^;]*|changed[^;]*' "$run/third.log" | head -1)"
echo "== c) double-single col5_e05 on the rebuilt gc"
MBS_E2E_TAG=c2 timeout -k 10 1000 bash "$here/e2e_fullauto.sh" col5_e05 "gc:gpu/bin/mbs_po_gpu_float_ds" | grep RUN_DONE
events ~/mbs/runs/e2e_col5_e05__gc__mbs_po_gpu_float_ds__c2/out/fullauto_history.jsonl 'phi_recheck_candidates|phi_recheck_restored'
echo "  receipt: $(cat ~/mbs/runs/e2e_col5_e05__gc__mbs_po_gpu_float_ds__c2/out/phi_recheck_narrow_v1.txt 2>&1)"
echo C_JOB2_DONE
