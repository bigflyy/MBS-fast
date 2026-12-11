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

4. **Orientation pipeline that actually overlaps** (CUDA). With `--orientation-pipeline` a producer thread
   prepares orientation packets while the GPU diffracts the previous one. A persistent worker remembers its
   memory profile and started every request with packets of up to 256 orientations, so a typical 512-orientation
   request was two packets and the GPU waited for almost all of the tracing (21 s of 49 s in a whole run). A
   packet is now capped at 1/8 of the request (at least 32 orientations); the memory bound is unchanged.
5. **The orientation pipeline is the CUDA default.** Kernel calibration still times the plain layout and can
   select it; before, it had already measured the pipeline as faster and numerically valid (differences 1e-8 to
   1.6e-7 of M11 against its own budget of 4.9e-5) but kept the plain default whenever its 0.6 s soft budget
   ran out, which is what happened in short runs. A resumed run keeps the layout saved in its checkpoint.
6. **Paired depth: one forward-extinction pass.** The optical-theorem extinction of the lower depth is summed in
   the same pass as the upper depth (same terms, same order); the extinction values are bit-identical to the
   old separate pass in both FP64 and double-single.

Switches to get the old behaviour back: `make -C gpu float_ds_legacy` (previous double-single arithmetic, own
binary name), `MBS_PO_PAIRED_SEPARATE=1` (two passes for paired requests). There is no switch to force the plain
layout in fullauto; calibration picks it when its time budget allows the comparison and the plain layout is at
least 3% faster.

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

### Changes 4-6 (second session, 2026-12-11)

Measured on the same laptop while other sessions' jobs ran beside it, so single runs vary by up to 30%; the
tables give every run. "Head" is the branch head 0856da6 (changes 1-3), "new" adds changes 4-6.

Same fullauto command as above, every run that made the usual decisions (depth 10, phi 16, 425 requests):

| Program | Runs (wall time) | Median | Final matrix vs FP64 run |
|---|---|---:|---:|
| head | 80.9, 92.6, 80.7, 84.5 s | 82.7 s | 2.8e-7 to 2.9e-7 |
| new | 73.0, 59.0, 68.4 s | 68.4 s | 2.7e-7 |
| head with `--orientation-pipeline` (old packets) | 73.8 s (previous session) | | 2.8e-7 |
| new, packets capped at 1/8 or 1/16, pipeline forced | 62.0, 69.2 s | | 2.7e-7 |

The same command with phi and depth fixed (`--phi-points 16 --max-reflections 10`), so that both programs do
the same work; runs alternated head, new:

| Pair | head | new | Change |
|---|---:|---:|---:|
| 1 | 50.7 s | 38.3 s | -24% |
| 2 | 45.4 s | 43.7 s | -4% |
| 3 | 32.3 s | 28.1 s | -13% |

FP64 build, same automatic command: upstream `mbs_po_gpu_double` 658.7 s, this fork with changes 3-6 328.7 s
(one run each); the final matrices agree to 3.7e-14 of M11, so both runs made the same decisions.

Peak host memory went down (0.80-1.26 GB head, 0.69-0.94 GB new): smaller packets hold fewer prepared beams.
With the pipeline a worker keeps its 4 tracing threads busy while the GPU works, so it uses about 4 cores on
average (2.4 before) and briefly up to 5 under `--threads 4`.

**Timing-driven decisions.** fullauto chooses the depth ("lowest forecast cost among passing candidates") and
phi from single measured request times. On this busy laptop these choices sometimes changed between identical
runs, in both programs: 2 of the 6 head runs of that day chose depth 12 or a different phi (131 and 133 s,
both in the busiest hour), and 3 of the 6 runs of the new program (81, 96 and 141 s). Each such run still met
the requested accuracy with its own error estimate; its answer differs from the FP64 run by 2e-3 to 1.2e-2 of
M11, within that estimate. With the pipeline the measured cost of depth 12 comes closer to depth 10 (median
ratio 1.3 against 1.6 for the head; the ranges overlap), so a noisy timing can flip that choice somewhat more
easily. The decision rules themselves are unchanged. Fixing phi and depth on the command line removes the
depth and phi flips; in the fixed runs above both programs still produced one of two slightly different
results (186 or 187 requests, 2.7e-3 of M11 apart; 1.7e-7 within one outcome).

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
- **The orientation pipeline is now on by default for CUDA fullauto runs** (change 5); passing
  `--orientation-pipeline` only fixes it so calibration does not consider the plain layout. With the packet cap
  (change 4) it overlaps CPU tracing with GPU diffraction: median 83 s -> 68 s on the README column, 4-24% with
  phi and depth fixed, less host memory than before. Builds of the previous branch head and of upstream should
  still be given `--orientation-pipeline` by hand.
- **For reproducible timings, fix phi and depth** (`--phi-points`, `--max-reflections`) once a first run has
  chosen them: fullauto's automatic depth and phi choices use single request timings and can change between
  identical runs on a busy machine, with or without these changes.
- A resumed run must use the same binary: the fused kernel reports `vertex-phase-fused` in `--version`, so
  checkpoints of older double-single or reduced builds are not bridged to it.

## Not done

- The resident GPU tracer (`--po-trace-backend resident`) still runs two passes for paired requests.
- CPU ray tracing still sets the pace with 4 threads: in the pipelined runs the GPU waits for prepared beams for
  part of every request. Measured and rejected: a larger prepared-beam reuse cache (one prepared orientation of the
  README column at depth 10-12 is about 360 KB; an 8 GB cache made preparation 3x slower and would also make
  repeated phi candidates look cheaper than they are). Not tried: resident GPU tracing with analytic controls
  (fullauto's trace tuning skips GPU tracing whenever analytic controls are on), copy-free lower-depth beam
  lists for paired requests (about 6% of the preparation CPU of a paired request), more tracing threads.
- The narrow-packet trial of fullauto (512/1024-orientation packets for requests of 2048 or more orientations
  with few angle rows) is retired: the worker-side cap of change 4 gives every request 8 packets, and the trial's
  2048-orientation pilots could no longer differ.
- Only one GPU model was measured. The relative gains should carry over to other consumer cards; absolute times
  will not.

## Tools

`tools/dev` holds the scripts used for every number above: `wsl_build.sh` (build a tree in WSL), `block.sh`
(replay a fixed production request), `compare_dat.py` (matrix differences), `validate_gpu_blocks.sh`,
`e2e_fullauto.sh` (whole fullauto runs on several builds), `history_profile.py` and `history_jobs.py` (where a
fullauto run spent its time; `MBSDEV_LOG_ALL=1` keeps every worker event in the history log). Second session:
`cmdlog_run.sh` (`MBSDEV_COMMAND_LOG`: every worker command with its trace/preparation CPU and cache counters),
`perf_block.sh` and `perf_e2e.sh` (perf profiles of a replayed request or a whole run), `eval4.sh` (whole runs of
two builds, alternating), `probes.sh` (builds and runs repository probe tests).
