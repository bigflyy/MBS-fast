#!/bin/bash
# Replay one fixed "production block": a stand-alone worker request copied from
# real fullauto runs (same options the controller sends to its workers), scaled
# down so it takes seconds. Used to time a build and to compare its numbers.
#
# Usage: block.sh BUILD BINARY BLOCK [REPEATS] [extra program arguments...]
#   BUILD   - build folder under ~/mbs (base, work, ...)
#   BINARY  - cpu/bin/mbs_po_mpi, gpu/bin/mbs_po_gpu_double, gpu/bin/mbs_po_gpu_float_ds
#   BLOCK   - one of the names in the case statement below
#   REPEATS - how many timed runs (default 1); the result of the last one is kept
# Output: ~/mbs/blocks/BUILD__BINARYNAME__BLOCK/{result.dat,stdout.log}
# Environment: MBS_BLOCK_N overrides the orientation count, MBS_BLOCK_THREADS the threads.
set -uo pipefail
build="${1:?build}"; binary="${2:?binary}"; block="${3:?block}"; repeats="${4:-1}"
shift 3; [ $# -gt 0 ] && shift
exe="$HOME/mbs/$build/$binary"
tag="${build}__$(basename "$binary")__${block}${MBS_BLOCK_TAG:+__$MBS_BLOCK_TAG}"
dir="$HOME/mbs/blocks/${tag:?}"
rm -rf "${dir:?}"; mkdir -p "$dir"
export LD_LIBRARY_PATH="/usr/local/cuda/lib64:/usr/lib/wsl/lib:${LD_LIBRARY_PATH:-}"
threads="${MBS_BLOCK_THREADS:-4}"
export OMP_NUM_THREADS="$threads"

# Angle grids used by the blocks: one angle per line, in degrees.
seq 0 1 180 > "$dir/theta181.csv"
LC_ALL=C awk 'BEGIN { for (i = 0; i <= 210; ++i) printf "%.6f\n", i * 180.0 / 210 }' > "$dir/theta211.csv"
LC_ALL=C awk 'BEGIN { for (i = 0; i <= 40; ++i) printf "%.6f\n", 170 + i * 0.25 }' > "$dir/theta_back41.csv"

common=(--method po --refractive-index 1.3116 0 --wavelength-um .532 --po-shadow-model projected
        --symmetry 2 6 --threads "$threads" --close --haar-alpha --mirror-gamma --profile-phases --no-text-reports)
case "$block" in
  # CUDA pilot block of the IITM ka=107 column run: no pruning, depth 18, 181 x 64 directions.
  col107_off)
    n="${MBS_BLOCK_N:-64}"
    args=(--particle 1 21.487407952358367 15.041185566650856 --k-eq 107.48603778055289 --backend cuda
          --cutoff-profile off --max-reflections 18 --sobol-seed "$n" 4003
          --theta-grid-file "$dir/theta181.csv" --phi-points 64) ;;
  # CUDA production block of the same run: balanced pruning, paired depth 16.
  col107_bal)
    n="${MBS_BLOCK_N:-256}"
    args=(--particle 1 21.487407952358367 15.041185566650856 --k-eq 107.48603778055289 --backend cuda
          --cutoff-profile balanced --max-reflections 18 --paired-depth 16 --sobol-seed "$n" 37
          --theta-grid-file "$dir/theta181.csv" --phi-points 64) ;;
  # Same column on the CPU backend, fewer orientations (CPU reference for the CUDA numbers).
  col107_off_cpu)
    n="${MBS_BLOCK_N:-8}"
    args=(--particle 1 21.487407952358367 15.041185566650856 --k-eq 107.48603778055289 --backend cpu
          --cutoff-profile off --max-reflections 18 --sobol-seed "$n" 4003
          --theta-grid-file "$dir/theta181.csv" --phi-points 64) ;;
  # CPU production block of the ka=40 plate run: depth 14 paired with 12, 211 x 32 directions.
  plate40_cpu)
    n="${MBS_BLOCK_N:-64}"
    args=(--particle 1 1 1 --k-eq 40 --backend cpu
          --cutoff-profile off --max-reflections 14 --paired-depth 12 --sobol-seed "$n" 1000000000
          --theta-grid-file "$dir/theta211.csv" --phi-points 32) ;;
  # The plate block at each of its two depths alone (cost of one diffraction pass).
  plate40_cpu_n14)
    n="${MBS_BLOCK_N:-64}"
    args=(--particle 1 1 1 --k-eq 40 --backend cpu
          --cutoff-profile off --max-reflections 14 --sobol-seed "$n" 1000000000
          --theta-grid-file "$dir/theta211.csv" --phi-points 32) ;;
  plate40_cpu_n12)
    n="${MBS_BLOCK_N:-64}"
    args=(--particle 1 1 1 --k-eq 40 --backend cpu
          --cutoff-profile off --max-reflections 12 --sobol-seed "$n" 1000000000
          --theta-grid-file "$dir/theta211.csv" --phi-points 32) ;;
  # Same plate block on CUDA.
  plate40_gpu)
    n="${MBS_BLOCK_N:-512}"
    args=(--particle 1 1 1 --k-eq 40 --backend cuda
          --cutoff-profile off --max-reflections 14 --paired-depth 12 --sobol-seed "$n" 1000000000
          --theta-grid-file "$dir/theta211.csv" --phi-points 32) ;;
  # Backward cone of a large column (README example size), CUDA.
  col100_back)
    n="${MBS_BLOCK_N:-16}"
    args=(--particle 1 100 50 --backend cuda
          --cutoff-profile balanced --max-reflections 10 --sobol-seed "$n" 53
          --theta-grid-file "$dir/theta_back41.csv" --phi-points 32) ;;
  # Built-in convex shapes whose beams can have more than 8 vertices (generic CUDA beams),
  # paired depths 8/6. Paired depth supports convex particles only.
  drox_gpu|bullet_gpu)
    n="${MBS_BLOCK_N:-64}"
    case "$block" in drox_gpu) shape=(--particle 4 20) ;; *) shape=(--particle 2 20 10) ;; esac
    # No symmetry assumption for these shapes.
    common=(--method po --refractive-index 1.3116 0 --wavelength-um .532 --po-shadow-model projected
            --symmetry 1 1 --threads "$threads" --close --haar-alpha --profile-phases --no-text-reports)
    args=("${shape[@]}" --backend cuda --cutoff-profile off --max-reflections 8 --paired-depth 6
          --sobol-seed "$n" 41 --theta-grid-file "$dir/theta181.csv" --phi-points 32) ;;
  # Production request of the README column fullauto run (col5_e05): depth 10 paired with 8,
  # balanced pruning, phi 16. The analytic-control files of the real request are left out
  # (they act after tracing and preparation).
  col5_prod)
    n="${MBS_BLOCK_N:-2048}"
    args=(--particle 1 5 2 --backend cuda --cutoff-profile balanced --max-reflections 10 --paired-depth 8
          --sobol-seed "$n" 11 --theta-grid-file "$dir/theta181.csv" --phi-points 16) ;;
  *) echo "unknown block $block" >&2; exit 2 ;;
esac

best=""
for run in $(seq 1 "$repeats"); do
  rm -rf "$dir/result" "$dir"/result*.dat "$dir"/result*.tsv
  start=$(date +%s.%N)
  "$exe" "${common[@]}" "${args[@]}" "$@" --output "$dir/result" > "$dir/stdout.log" 2>&1
  code=$?
  end=$(date +%s.%N)
  wall=$(LC_ALL=C awk -v a="$start" -v b="$end" 'BEGIN { printf "%.3f", b - a }')
  trace=$(sed -n 's/.*Phase 1 (tracing): \([0-9.]*\) s.*/\1/p' "$dir/stdout.log" | tail -1)
  diffr=$(sed -n 's/.*Phase 2 (diffraction[^)]*): \([0-9.]*\) s.*/\1/p' "$dir/stdout.log" | tail -1)
  beams=$(sed -n 's/^Kept output beams: //p' "$dir/stdout.log" | tail -1)
  echo "BLOCK tag=$tag run=$run exit=$code wall_s=$wall trace_s=${trace:-?} diffraction_s=${diffr:-?} beams=${beams:-?} n=$n threads=$threads"
  [ "$code" -ne 0 ] && { tail -5 "$dir/stdout.log"; exit "$code"; }
done
ls "$dir" | tr '\n' ' '; echo
