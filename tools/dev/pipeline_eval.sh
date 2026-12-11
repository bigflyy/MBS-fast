#!/bin/bash
# Rebuild the double-single CUDA build in ~/mbs/work and time the README column
# fullauto case (col5_e05) with several orientation-pipeline settings, each
# compared with the FP64 whole run of the same command.
# Usage: pipeline_eval.sh PREFIX [nobuild] [VARIANT...]
#   VARIANT - default (new defaults, nothing forced), pipeN (forced
#             --orientation-pipeline, MBSDEV_PIPELINE_PACKETS=N), plain
#             (MBSDEV_PIPELINE_PACKETS=1 and no forced pipeline)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prefix="${1:?prefix}"; shift
if [ "${1:-}" = nobuild ]; then shift; else
  bash "$here/wsl_build.sh" work gpu32ds 8 > "$HOME/mbs/work_build_gpu32ds.log" 2>&1 || { tail -30 "$HOME/mbs/work_build_gpu32ds.log"; exit 1; }
  tail -1 "$HOME/mbs/work_build_gpu32ds.log"
fi
[ $# -eq 0 ] && set -- default pipe8 pipe1
ref="$HOME/mbs/runs/e2e_col5_e05__ref__mbs_po_gpu_double/out/mueller_fullauto.dat"
for variant in "$@"; do
  unset MBSDEV_PIPELINE_PACKETS MBS_E2E_EXTRA
  case "$variant" in
    default) ;;
    pipe*) export MBSDEV_PIPELINE_PACKETS="${variant#pipe}" MBS_E2E_EXTRA=--orientation-pipeline ;;
    *) echo "unknown variant $variant" >&2; continue ;;
  esac
  tag="${prefix}_${variant}"
  echo "=== $variant (packets=${MBSDEV_PIPELINE_PACKETS:-default} extra=${MBS_E2E_EXTRA:-none})"
  MBS_E2E_TAG="$tag" bash "$here/e2e_fullauto.sh" col5_e05 work:gpu/bin/mbs_po_gpu_float_ds | head -8
  out="$HOME/mbs/runs/e2e_col5_e05__work__mbs_po_gpu_float_ds__$tag/out"
  printf 'vs FP64: '; python3 "$here/compare_dat.py" "$ref" "$out/mueller_fullauto.dat"
  python3 - "$out/fullauto_history.jsonl" <<'EOF'
import json, sys
for line in open(sys.argv[1]):
    e = json.loads(line)
    if e["event"] in ("kernel_selection", "physical_depth_selected", "calibration_selected") or (e["event"] == "parameter_snapshot" and e["data"].get("file") == "calibration.json"):
        d = e["data"].get("value", e["data"])
        keys = ("selected_pipeline", "selected_block", "reason", "target_depth", "selected_phi")
        print(" ", e["event"], {k: d[k] for k in keys if k in d})
    if e["event"] == "final_result" or e["event"] == "converged":
        print(" ", e["event"], json.dumps(e["data"])[:200])
EOF
  grep -h -o '"combined_error95":[0-9.e-]*' "$out/fullauto_status.json" 2>/dev/null | head -1
done
