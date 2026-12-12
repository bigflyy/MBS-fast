#!/bin/bash
# Stage H, job 6 (2026-12-12): the FP64 step of h_job5.sh, which did not start
# there (env cannot call the shell function lim). FP64, README column
# col5_e05, two GPU workers: shared request (default) vs MBS_FULLAUTO_PHI_SHARED=0.
# Per-candidate phi calibration statistics must agree to rounding where both
# runs scored the same candidate on the same depth and theta grid.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
export MBS_RUN_TIMEOUT=1800 MBS_E2E_THREADS=auto
for v in new old; do
  envs=(); [ "$v" = old ] && envs=(MBS_FULLAUTO_PHI_SHARED=0)
  env "${envs[@]}" MBS_E2E_TAG=h5f_$v timeout -k 10 1900 bash "$here/e2e_fullauto.sh" col5_e05 "ph:gpu/bin/mbs_po_gpu_double" | grep RUN_DONE
  python3 "$here/history_profile.py" ~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double__h5f_$v/out 2>/dev/null | grep -iE "phi|inside worker" | head -4 | sed 's/^/    /'
done
r=~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_double
python3 "$here/phi_stats_compare.py" ${r}__h5f_new/out ${r}__h5f_old/out | sed 's/^/  /'
echo "  answers new vs old (FP64): $(python3 "$here/compare_dat.py" ${r}__h5f_old/out/mueller_fullauto.dat ${r}__h5f_new/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo "  DS new r1 vs FP64 new: $(python3 "$here/compare_dat.py" ${r}__h5f_new/out/mueller_fullauto.dat ~/mbs/runs/e2e_col5_e05__ph__mbs_po_gpu_float_ds__h5_new_r1/out/mueller_fullauto.dat 2>&1 | tail -1)"
echo H_JOB6_DONE
