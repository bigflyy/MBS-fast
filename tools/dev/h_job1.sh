#!/bin/bash
# Stage H, job 1 (2026-12-11): the --phi-subrules worker option (plan H2, H3).
#   a) CPU build into ~/mbs/ph and the CLI validation tests
#   b) CPU: one request at 64 with --phi-subrules 1..32 against separate requests
#      at each rule, same seed (tests/test_phi_subrules.py, tolerance 1e-12 of M11)
#   c) GPU builds (double-single, FP64) into ~/mbs/ph and the same comparison,
#      differences recorded (the kernel layout depends on the direction count)
# Every step has its own time limit; the log ends with H_JOB1_DONE.
# Argument "cpu": steps a) and b) only.
set -uo pipefail
only="${1:-all}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
lim() { timeout -k 10 "$@"; }
lim 1200 bash "$here/wsl_build.sh" ph cpu 8 > ~/mbs/ph_build_cpu.log 2>&1 || { echo "CPU BUILD FAILED"; tail -30 ~/mbs/ph_build_cpu.log; exit 1; }
tail -1 ~/mbs/ph_build_cpu.log
echo "== a) CLI tests"
(cd ~/mbs/ph && lim 600 bash tests/run_cli_tests.sh > ~/mbs/ph_cli.log 2>&1); echo "  exit=$? pass=$(grep -c '^PASS' ~/mbs/ph_cli.log) fail=$(grep -c 'FAIL' ~/mbs/ph_cli.log)"
grep 'FAIL' ~/mbs/ph_cli.log | head -20
grep 'phi subrule' ~/mbs/ph_cli.log | head -30
echo "== b) CPU subrules vs separate requests"
rm -rf ~/mbs/runs/phi_sub_cpu
lim 2400 python3 ~/mbs/ph/tests/test_phi_subrules.py --binary ~/mbs/ph/cpu/bin/mbs_po_mpi \
  --output ~/mbs/runs/phi_sub_cpu --backend cpu --threads 4 > ~/mbs/runs/phi_sub_cpu.log 2>&1
echo "  exit=$? $(tail -1 ~/mbs/runs/phi_sub_cpu.log)"
if [ "$only" = cpu ]; then grep -E "all16|integrals\"|facet_summary" ~/mbs/runs/phi_sub_cpu/comparison.json | sort | uniq -c | sort -rn | head -12; echo H_JOB1_DONE; exit 0; fi
lim 1800 bash "$here/wsl_build.sh" ph gpu32ds 8 > ~/mbs/ph_build_gpu32ds.log 2>&1 || { echo "DS BUILD FAILED"; tail -30 ~/mbs/ph_build_gpu32ds.log; exit 1; }
lim 1800 bash "$here/wsl_build.sh" ph gpu64 8 > ~/mbs/ph_build_gpu64.log 2>&1 || { echo "FP64 BUILD FAILED"; tail -30 ~/mbs/ph_build_gpu64.log; exit 1; }
tail -1 ~/mbs/ph_build_gpu32ds.log; tail -1 ~/mbs/ph_build_gpu64.log
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
for kind in ds:mbs_po_gpu_float_ds f64:mbs_po_gpu_double; do
  tag="${kind%%:*}"; bin="${kind#*:}"
  echo "== c) GPU $tag subrules vs separate requests"
  rm -rf ~/mbs/runs/phi_sub_$tag
  lim 2400 python3 ~/mbs/ph/tests/test_phi_subrules.py --binary ~/mbs/ph/gpu/bin/$bin \
    --output ~/mbs/runs/phi_sub_$tag --backend cuda --threads 4 > ~/mbs/runs/phi_sub_$tag.log 2>&1
  echo "  exit=$? $(tail -1 ~/mbs/runs/phi_sub_$tag.log)"
done
python3 - <<'PY'
import json, os
for tag in ("cpu", "ds", "f64"):
    p = os.path.expanduser(f"~/mbs/runs/phi_sub_{tag}/comparison.json")
    if not os.path.exists(p):
        print(tag, "no comparison.json"); continue
    d = json.load(open(p))
    for r in d["results"]:
        worst = max((max(c["all16_and_ratios"], c["integrals"], c.get("facet_summary", 0.0)), c["rule"]) for c in r["comparisons"])
        s = r["seconds"]
        print(f"{tag:4} {r['case']:20} worst={worst[0]:.3g} (rule {worst[1]}) shared={s['shared']:.2f}s "
              f"phi64={s['phi64']:.2f}s separate_all/shared={r['separate_all_rules_over_shared']:.2f}")
PY
echo H_JOB1_DONE
