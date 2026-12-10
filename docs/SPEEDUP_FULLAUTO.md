# Faster `--fullauto`: what changed, what was measured, what to use

Branch `speedup/fullauto` of this fork. The goal: shorter wall time of real `--fullauto` runs on consumer
NVIDIA cards and on CPUs, with fullauto's acceptance rules and decisions unchanged. Every numerical change was
checked against the double-precision (FP64) build on replayed production requests.

## Where the time went

Profiles of saved production fullauto runs (a ka=107 column on a CUDA FP64 build, a ka=40 plate and a ka=80
case on CPU builds) show 88-97% of the wall time inside the diffraction of worker requests, 2-9% in ray tracing,
and under 1% in the controller. Most of the diffraction time belongs to "paired-depth" requests, which return two
reflection depths on the same orientations. So the work went into the diffraction kernel and into how often it
runs; fullauto's statistics and decisions were left alone.

## Changes

1. **Fused double-single vertex phase** (CUDA, `double_single` profile, binary `mbs_po_gpu_float_ds`). The phase
   of every polygon vertex is formed from exact FMA products and exact TwoSum steps instead of the general
   two-word operators, and short edges use a cancellation-free half-angle formula. About 2.3x less kernel time
   and closer to FP64 than before. Details: [DS_FUSED_PHASE.md](DS_FUSED_PHASE.md).
2. **FP32 direction tables from the exact angles** (all FP32 CUDA profiles). The sine and cosine of each
   scattering direction are rounded once instead of being taken of an already rounded angle. Free at run time;
   brings the double-single profile 2-3x closer to FP64 on production blocks.
3. **One diffraction pass for both depths of a paired request** (CPU and CUDA). The lower-depth beams are a subset
   of the upper-depth beams; their field is now summed once, the lower-depth Mueller matrix is taken from the
   partial sum, and the remaining beams complete the upper depth. FP64 results equal the old two-pass results to
   rounding level. Details: [PAIRED_DEPTH_SHARED_PASS.md](PAIRED_DEPTH_SHARED_PASS.md).

Switches to get the old behaviour back: `make -C gpu float_ds_legacy` (previous double-single arithmetic, own
binary name), `MBS_PO_PAIRED_SEPARATE=1` (two passes for paired requests).

## Measured

All on one laptop: RTX 4070 Laptop GPU (8 GB), Ryzen 7 7840HS, WSL Ubuntu 24.04, CUDA 12.5, 4 threads. The PC
was shared with other work, so single timings carry a few percent of noise.

### Whole fullauto runs (same command, `--particle 1 5 2 --ri 1.3116 0 --wavelength-um 0.532 --fullauto 0.05`)

| Program | Wall time | Final matrix vs FP64 run, max abs(dMij)/M11 |
|---|---:|---:|
| upstream `mbs_po_gpu_double` (FP64) | 659 s | reference |
| upstream `mbs_po_gpu_float_ds` | 219 s | 5.1e-6 |
| this fork `mbs_po_gpu_float_ds` (changes 1) | 114 s | 4.5e-7 |
| this fork, changes 1+2 | 96 s | 3.0e-7 |
| this fork, changes 1+2+3 (branch head) | 81 s | 2.8e-7 |
| this fork, changes 1+2+3, `--orientation-pipeline` | 74 s | 2.8e-7 |

All runs converged with the same decisions (phi 16, depth 10, no pruning) and the same estimated error
(combined_error95 0.0454). Every double-single run made identical worker requests (425 requests, 136544
orientations), so the rows compare like with like: the branch head is 8.2x faster than the FP64 build and 2.7x
faster than upstream double-single on this run; with the pipeline 8.9x and 3.0x.

### Production blocks (single worker requests copied from real runs, replayed)

Kernel time, RTX 4070 Laptop:

| Block | FP64 | double-single upstream | double-single, this fork |
|---|---:|---:|---:|
| ka=107 column, depth 18, 64 orientations | 6222 ms | 1076 ms | 454-493 ms |
| same column, balanced pruning, depths 18/16, 256 orient. | 8406 ms | 1393 ms | 628 ms (before change 3) |
| ka=40 plate, depths 14/12, 512 orientations | 22907 ms | 3878 ms | 1586 ms (before change 3) |

Change 3 on the paired blocks, same binary with and without `MBS_PO_PAIRED_SEPARATE=1`:

| Block | Binary | Two passes | One pass |
|---|---|---:|---:|
| column, depths 18/16, 256 orientations | FP64 | 8931 ms | 4528 ms |
| plate, depths 14/12, 512 orientations | FP64 | 23647 ms | 14131 ms |
| column, depths 18/16, 64 orientations | double-single | 200 ms | 132 ms |
| plate, depths 14/12, 64 orientations | double-single | 209 ms | 161 ms |
| plate, depths 14/12, 32 orientations, CPU 4 threads | CPU | 6.5 s | 4.3 s |

Difference from the FP64 build, max abs(dMij)/M11 over all 16 elements:

| Block | double-single upstream | this fork |
|---|---:|---:|
| column, depth 18 | 5.6e-6 | 9.9e-7 |
| column, depths 18/16 (both outputs) | 2.4e-6 | 6.4e-7 / 6.9e-7 |
| plate, depths 14/12 (both outputs) | 2.0e-5 | 4.2e-7 / 4.3e-7 |
| 100 um column, backward cone | 1.6e-5 | 8.0e-6 |

The repository's phase-cancellation case (`tests/test_gpu_reduced_profiles.py`, an absorbing triangulated dust
particle) compared with FP64 instead of FP32: every FP32 build differs most at its 101 deg row, a deep minimum six
orders of magnitude below the forward peak (upstream double-single 6.2e-4, this fork 5.8e-4); the other nine rows
are within 5e-8 to 8e-6 for both.

## Recommendations

- **On GeForce and other consumer cards, run fullauto with `gpu/bin/mbs_po_gpu_float_ds`**, not
  `mbs_po_gpu_double`: 8.2x shorter whole runs here (8.9x with the pipeline). The answer stayed within 3e-7 of M11
  of the FP64 run in the whole runs, and within 4e-7 to 8e-6 on the replayed blocks (the largest at the backward
  cone of a 100 um column; a built-in droxtal gave 2.1e-6). Keep FP64 for data-centre cards with full FP64 rate, and for one check of
  any new particle type or a much larger size (`tools/dev/validate_gpu_blocks.sh` shows how).
- **Pass `--orientation-pipeline` on GPUs.** It overlaps CPU tracing with GPU diffraction (1.1-1.3x on the runs above,
  same answer, 0.25-0.5 GB more host memory). fullauto's own kernel calibration only tries it when it forecasts a
  long production phase.
- A resumed run must use the same binary: the fused kernel reports `vertex-phase-fused` in `--version`, so
  checkpoints of older double-single or reduced builds are not bridged to it.

## Not done

- The resident GPU tracer (`--po-trace-backend resident`) still runs two passes for paired requests.
- With the faster kernel, CPU ray tracing is now longer than GPU diffraction in a whole run (37 s and 34 s at the
  branch head). The next gains are there: more tracing threads, the pipeline by default on GPUs, or resident GPU tracing.
- Only one GPU model was measured. The relative gains should carry over to other consumer cards; absolute times
  will not.

## Tools

`tools/dev` holds the scripts used for every number above: `wsl_build.sh` (build a tree in WSL), `block.sh`
(replay a fixed production request), `compare_dat.py` (matrix differences), `validate_gpu_blocks.sh`,
`e2e_fullauto.sh` (whole fullauto runs on several builds), `history_profile.py` and `history_jobs.py` (where a
fullauto run spent its time; `MBSDEV_LOG_ALL=1` keeps every worker event in the history log).
