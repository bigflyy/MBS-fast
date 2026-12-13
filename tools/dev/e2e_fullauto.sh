#!/bin/bash
# End-to-end timing of one real --fullauto command on several builds, as one
# queue job. Every build gets the same command; a build is skipped when the
# first one did not finish inside the time limit.
#
# Usage: e2e_fullauto.sh CASE BUILD:BINARY [BUILD:BINARY...]
#   CASE - name in the case statement below
# Environment: MBS_RUN_TIMEOUT seconds per run (default 600), MBS_E2E_THREADS (default 4, or auto).
# Output per run: ~/mbs/runs/e2e_CASE__BUILD__BINARYNAME (see wsl_run.sh).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
name="${1:?case}"; shift
threads="${MBS_E2E_THREADS:-4}"
export MBS_RUN_TIMEOUT="${MBS_RUN_TIMEOUT:-600}"
export MBSDEV_LOG_ALL=1
common=(--method po --ri 1.3116 0 --wavelength-um 0.532 --threads "$threads" --close)
# MBS_E2E_THREADS=auto leaves --threads out: fullauto then sizes its workers itself
# (required by --fullauto-gpu-workers N with --fullauto-dispatch-threads).
[ "$threads" = auto ] && common=(--method po --ri 1.3116 0 --wavelength-um 0.532 --close)
case "$name" in
  # Small column, everything automatic, loose target: the shortest complete run.
  col2_e10)  args=(--particle 1 2 1 --fullauto 0.10) ;;
  col2_e05)  args=(--particle 1 2 1 --fullauto 0.05) ;;
  # README example at a looser target.
  col5_e05)  args=(--particle 1 5 2 --fullauto 0.05) ;;
  # Same with the azimuth count and depth that col5_e05 selects (phi 16, depth 10) fixed:
  # the timing-driven phi and depth choices cannot change the work between builds.
  col5_e05_fixed) args=(--particle 1 5 2 --fullauto 0.05 --phi-points 16 --max-reflections 10) ;;
  # Larger column, backward cone (the GPU use case of the README, scaled down).
  col20_back_e05) args=(--particle 1 20 10 --fullauto 0.05 --fullauto-theta-range 170 180) ;;
  # Built-in droxtal: many-facet particle, where fullauto may pick the packet-hybrid
  # GPU tracer (only tried with one worker per GPU).
  drox20_e10) args=(--particle 4 20 --fullauto 0.10) ;;
  # Cube from the repository's examples, Dmax 5 um: another shape than the hexagonal columns.
  cube5_e10) args=(--particle-file /mnt/c/MyProjects/RemoteProjects/mbs-fast-fullauto/examples/cube.particle --resize-dmax-um 5 --fullauto 0.10) ;;
  *) echo "unknown case $name" >&2; exit 2 ;;
esac
first=1
for pair in "$@"; do
  build="${pair%%:*}"; binary="${pair#*:}"
  backend=cpu; case "$binary" in gpu/*) backend=cuda ;; esac
  tag="e2e_${name}__${build}__$(basename "$binary")${MBS_E2E_TAG:+__$MBS_E2E_TAG}"
  # MBS_E2E_EXTRA: extra program arguments for every build (for example --orientation-pipeline).
  bash "$here/wsl_run.sh" "$build" "$binary" "$tag" "${common[@]}" --backend "$backend" "${args[@]}" ${MBS_E2E_EXTRA:-} | grep RUN_DONE
  run="$HOME/mbs/runs/$tag"
  python3 "$here/history_profile.py" "$run/out" 2>/dev/null | head -30
  if [ "$first" = 1 ] && grep -q "exit=124" "$run/summary.txt"; then
    echo "FIRST RUN HIT THE TIME LIMIT; skipping the other builds"; exit 3
  fi
  first=0
done
