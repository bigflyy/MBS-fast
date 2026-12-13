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

7. **Idle OpenMP threads of CUDA workers sleep** (`OMP_WAIT_POLICY=PASSIVE` in the worker environment, unless
   the user set it). A whole-run perf profile showed the three idle OpenMP threads of a CUDA worker spinning
   about 14 s each in a 67 s run, a third of all worker CPU, while the pipeline's own tracing threads did the
   work. Set in the forked worker only: run signatures, checkpoints and results are unchanged.
8. **Paired depth: lower-depth beam lists without copies.** The lower-depth list of a paired request was a copy
   of the prepared upper beams up to the lower depth, unused whenever the shared pass of change 3 ran. It is
   now filled only before a separate lower pass (a CUDA batch the paired kernel declines, forced two passes, the
   hybrid producer); requests in which no shared pass can run still copy during the parallel preparation.
9. **CUDA device properties cached per process.** A persistent worker re-read every device's properties on
   each request; the GPU check now costs about 0.16 ms per request after the first.

10. **Two GPU workers by default where the machine has room** (fifth session). Without
   `--fullauto-gpu-workers`, CUDA PO fullauto starts two worker processes per GPU when each gets 4 or more
   physical cores (at most 8 threads) and a host memory budget of 2 GiB or more, and every selected GPU is in the
   shared compute mode with 7.5 GiB or more, half of it free at the start. One worker traces while the other's
   diffraction runs, and the many small calibration requests overlap. Any thread, placement or memory option,
   `--fullauto-gpus auto`, and bullets, droxtals and joined rosettes (their GPU tracing paths need one worker per
   GPU) keep one worker. The decision is written to the result folder (`gpu_workers_auto_v1.txt`, report
   `gpu_workers_decision.json`) and repeated on resume and compatible resume. Every request is the same job
   either way; only its placement changes.

11. **One worker request for all phi candidates** (sixth and seventh sessions). Choosing the azimuth count traced
   the same 8 validation and up to 8 training scrambles again for each candidate (1, 2, 4, ..., 64): about half
   of all worker time on the README column. The worker's azimuths are `p * 2pi/N` with no offset, so a smaller
   power-of-two grid is every k-th point of a larger one. A new worker option `--phi-subrules N1,N2,...` makes
   one request at the largest candidate also write each smaller rule's output from the same cells, equal to a
   separate request at N up to rounding (FP64 within 1.1e-15 of M11, double-single within 9.8e-7). Fullauto
   prices each candidate on two standalone requests of its own (validation scrambles 0 and 1, time x 4, the
   owner's choice, as upstream's tiled rosette path does) and takes the other six validation scrambles and the
   training scrambles from shared requests. Every candidate's data, fit and score are the same as before up to
   rounding; only its price comes from 2 timed requests instead of 8. Design and checks:
   `docs/PHI_SHARED_REQUEST.md`.

12. **Rows that need more samples grow together** (eighth session). A theta row that grows to 512
   orientations per seed switches to the cutoff-corrected estimator (pruned "balanced" child plus a small
   unpruned correction). The first time that happens at a depth pair, the scheduling forecast had no timing for
   a balanced child there, so the round was "unpriced", and an unpriced round grows only one row and times it.
   On the README column three backward rows (177.9, 178.9 and 180 deg) all failed the prefix-stability check
   in the same round, yet were grown in three separate rounds, each re-tracing 8 x 512 orientations; FP64 runs
   spent 12 such rounds. The forecast now prices a balanced child from the unpruned physical command at the same
   depths, an upper bound because pruning only removes beams (only when balanced correction is on, which
   implies an unpruned physical command; `FullAutoWork.inc`). The accuracy checks are unchanged; which rows grow
   in which round changes, so the final answer is another valid sampling path (6.5e-5 of M11 from the old one
   on the README column, where one row now ends with 256 instead of 512 orientations at one level).

13. **Narrower phi re-check** (ninth session). After the depth is chosen, fullauto re-chooses phi at that depth
   among previous, previous/2, previous*2 and the minimum (about 8.5 s of a 31 s README run). previous*2 is now
   left out when the calibration just before ruled it out by its score floor: in 139 saved runs it came back
   to win once, in a near tie, and doubling phi costs relatively more at the deeper depth. With it gone the
   shared batch runs at previous phi instead of previous*2, one timing pair less, and the training of previous
   also serves previous/2 and the minimum. It comes back if no kept candidate gives a resolved winner, and a
   joined rosette keeps its tiled path. Only the startup re-check narrows; later re-calibrations search all
   four. Design, data and review: `docs/PHI_SHARED_REQUEST.md`, "Narrower phi re-check".

Switches to get the old behaviour back: `make -C gpu float_ds_legacy` (previous double-single arithmetic, own
binary name), `MBS_PO_PAIRED_SEPARATE=1` (two passes for paired requests), `MBS_PO_PAIRED_EAGER_COPY=1` (copy the lower-depth
lists during preparation), `OMP_WAIT_POLICY=ACTIVE` (spinning OpenMP threads in CUDA workers), `--fullauto-gpu-workers 1` (one worker per
GPU), `MBS_FULLAUTO_PHI_SHARED=0` (one request per phi candidate and scramble; a run keeps the setting it started
with), `MBS_FULLAUTO_PHI_RECHECK_NARROW=0` (all four candidates at the phi re-check; also kept per run). There is no switch to force the plain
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

### Changes 7-9 (third session, 2026-12-11 morning)

"Head" is 9b158ae (changes 1-6, built from a clean export), "new" adds changes 7-9. Runs alternated head, new.

Where the remaining time of a whole run goes (head, automatic command above, 67 s; `tools/dev/perf_e2e.sh`,
`tools/dev/gaps.py`, `MBSDEV_TIMELINE` marks with `tools/dev/timeline.py`): worker time outside processing 6 s,
about 11 ms per request spread over ten steps of 0.3-3 ms each (start-up, analytic control setup, output,
statistics, memory trim); controller pauses between rounds 4 s, mostly integrity checks of stored results (the
controller's main thread used 2.6 s of CPU in the whole run). CPU: about 40% of all samples were threads
waiting by spinning (the worker's main thread in the CUDA driver, its OpenMP threads in libgomp).

Same command with phi and depth fixed (equal work, 187 identical requests in every run):

| Session | PC | head wall (CPU) | new wall (CPU) |
|---|---|---:|---:|
| 4 rounds, OpenMP and copy-free separated | moderately busy | 22.3 s (82 s) | 19.3 s (43 s) |
| 5 rounds | busy | 33.0 s (129 s) | 26.7 s (63 s) |
| 3 rounds | quiet | 19.2 s (63 s) | 19.0 s (40 s) |

In the separating rounds, head with only `OMP_WAIT_POLICY=PASSIVE` took 20.8 s (46 s CPU), and new with the old
eager copy 18.7 s (41 s CPU): the OpenMP change gives the gain; change 8 is not visible in whole runs. The wall
time gain depends on what else runs on the machine: none on an idle laptop, 13-19% while other jobs ran; CPU
use drops by 40-55% in every case, which leaves cores to other work.

Automatic command (busy PC, 3 rounds): head 84.7, 59.5, 80.8 s (median 80.8 s, CPU 308 s); new 53.7, 48.4,
53.8 s (median 53.7 s, CPU 132 s). All six runs converged at depth 10 with combined_error95 0.0454.

Change 8 on replayed blocks, same binary with and without `MBS_PO_PAIRED_EAGER_COPY=1`: preparation CPU of the
README column's paired production block (depths 10/8, 2048 orientations) 1.24 -> 0.95 s, ka=107 column (18/16)
0.29 -> 0.22 s, ka=40 plate (14/12) 1.26 -> 1.03 s. FP64 outputs equal within 3e-16 of M11 (a droxtal, whose
batches all fall back to the separate pass, 2.5e-16; the CPU plate block 1e-15).

FP64 check of changes 7-9: the fixed command on the FP64 build, previous branch vs new, agrees to 4.3e-16 of
M11. Double-single vs FP64 on the blocks is unchanged (6.4e-7 column, 4.2e-7 plate, 2.1e-6 droxtal). The
double-single whole runs with fixed phi and depth end in one of two sampling outcomes 2.7e-3 of M11 apart (head
and new alike); the one that matches the FP64 run's path agrees with it to 2.7e-7.

Not changed, after measuring: CUDA blocking synchronisation (`MBSDEV_GPU_SYNC=blocking`, a development switch)
saved little CPU beyond the OpenMP change and no wall time. Caching the analytic facet control between requests
(about 1 s per run) and the controller's round validation were left alone: the first is numerically sensitive,
the second is integrity checking by design.

### Fourth session (2026-12-11 afternoon): same-time baseline, two GPU workers, clipping

Automatic command above, five interleaved rounds (`tools/dev/f10_job3.sh`, `f10_job5.sh`; busy PC with other
projects' jobs; `eval5.sh` runs every variant once per round):

| Variant | Runs | Median |
|---|---|---:|
| upstream double-single (`~/mbs/ref`, b7bccc0), `--threads 4` | 177, 118, 125, 120, 117 s | 120 s |
| this branch (1ba5976), `--threads 4` | 117, 68, 75, 51, 51 s | 68 s |
| this branch, no `--threads` (fullauto picks 8 for one worker), 2 rounds | 100, 82 s | 91 s |
| this branch, `--fullauto-gpu-workers 2 --fullauto-dispatch-threads 4` | 66, 44, 106, 41, 38 s | 44 s |

Answers: branch runs agree with each other to 2-3e-8 of M11 when they take the same path (two runs took the other
known sampling path, 6.5e-3 and 1.2e-2 away, inside the target); upstream double-single differs by 5e-6, its kernel
error. The earlier "219 s" for upstream double-single was one run of the first night and is not reproduced in
same-time rounds; the fair factor is 1.7-2.3x for one worker and about 2.7x with two.

Fixed command (phi 16, depth 10), 3 rounds: one worker 4 threads 25.1 s, one worker 8 threads 26.6 s, two
workers 24.4 s. Two workers help the automatic run, whose many small calibration requests leave the GPU idle,
and hardly the fixed run; more threads in one worker help neither. So whole runs are limited by per-request serial
work, not by tracing throughput.

Where a whole automatic run's worker time goes (`tools/dev/history_profile.py`, stages by first event, one-worker
branch runs of the rounds above, 46-48 s worker time in 51-53 s runs): phi selection 22-23 s (142-150 requests,
each phi candidate retraces the same orientations), production 11-12 s (152 requests), theta pilot 4.6 s, depth
search 3.6 s, startup tuning 3.4-4.5 s. Upstream double-single: phi selection 62 of 116 s. Choosing phi is the
largest remaining cost of a run of this size.

Clipping side test (plan task F10): the hot loop of `Scattering::Intersect` (perf annotate) is
`PreparedClippingEdge::Contains`. Computing its side value as q.(normal x edge) with the cross product prepared
per edge, and falling back to the old expression within 1/16 of the 2^-40 tolerance limit (so every decision is
the old one), passed the unit test extended with 720 thousand points at the tolerance limit. Interleaved blocks:
col5_prod trace CPU 1.39 -> 1.12 s in one 6-round job on a loaded PC, no change in two others (0.78 vs 0.81 s,
2.63 vs 2.71 s); droxtal no change. Dropped (`tools/dev/f10_side_test_dropped.patch`). A lesson for later
changes in this header: both the plain and the guarded form moved FP64 block outputs by the same 1.4e-13 to 4e-12
of M11 (noise floor 4e-16; a rebuild with the committed header matched the reference to 4e-16), so the cause was
not the side decisions but how the compiler contracted the surrounding inlined clipping arithmetic into FMAs. FP64
"equal to rounding" checks catch this; unit tests of the decisions alone do not.

### Fifth session (2026-12-11 evening): two GPU workers by default (change 10)

Same automatic command, no thread option given, so each build uses its own default. Interleaved rounds
(`tools/dev/g_job2.sh` on the laptop; the same three variants on a desktop with an RTX 3090 Ti and 16 physical
cores):

| Machine | Previous default (one worker) | New default (two workers) | New build, `--fullauto-gpu-workers 1` |
|---|---|---|---|
| RTX 4070 Laptop, 8 cores, 2 x 4 threads, 5 rounds | 74, 66, 68, 76, 78 s (median 73.8) | 52, 47, 57, 49, 65 s (median 52.3) | 69, 62, 76, 64, 71 s (median 68.9) |
| RTX 3090 Ti, 16 cores, 2 x 8 threads, 4 rounds | 30.0, 30.0, 30.1, 29.5 s | 21.0, 20.8, 20.8, 20.8 s | 29.9, 29.8, 29.7, 29.5 s |
| RTX 3090 Ti, phi 16 and depth 10 fixed, 3 rounds | 10.8, 10.7, 11.0 s | 7.2, 7.3, 7.4 s | 10.9, 11.0, 10.8 s |

The new default was faster in every round on both machines: 29% less wall time on the laptop, 31-32% on the
desktop. CPU time rose 9% on the laptop and fell 6-9% on the desktop. The desktop runs shared its CPU
with another long CPU job of about 5 cores.

Answers. FP64 build, fixed command: two workers against the previous build on the laptop 4.4e-16 of M11, one
against two workers on the desktop 4.3e-16, with the same error estimate. Double-single: automatic runs agree to
1.5e-8 to 8e-8 when they take the same path. In the fixed command on the desktop, every one-worker double-single
run (fourteen, with 4, 8 or 16 threads, two GPU memory shares and two host budgets) and one run with two workers of
4 threads took one path, and every run with two workers of 8 threads (five) took the other, 2.7e-3 of M11 away (estimated errors 3.57% and 3.55% of a 5%
target). The first difference is in the control-weight fit of the phi calibration: data that differ by about
1e-8 land on the two sides of its accept rule for a few rows. The FP64 run takes the two-worker path (2.6e-7 from
it, 2.7e-3 from the one-worker double-single path), so the new default is the one that agrees with FP64 there.
This is the double-single rounding meeting a discrete rule, like the two sampling paths seen between identical
one-worker runs before; each path meets the target.

Checks of the rule (`tools/dev/g_job1.sh`): two workers chosen with no option; one worker with
`--fullauto-gpu-workers 1` and with `--threads 4`; a checkpointed run started again in the same folder reused its
saved decision and recomputed nothing; a droxtal kept one worker. Droxtal timing (`--particle 4 20 --fullauto 0.10`)
was inconclusive: every variant, forced two workers included, exceeded 15 minutes. Not run: compatible resume
and the restart after a depth promotion (both read the saved decision; checked by reading only).

### Seventh session (2026-12-12): one request for all phi candidates (change 11)

Same automatic command (README column at 5%), one binary, the new default against `MBS_FULLAUTO_PHI_SHARED=0`,
two GPU workers, 5 interleaved rounds on the laptop (`tools/dev/h_job8.sh`):

| | One request per candidate | Shared requests (change 11) |
|---|---|---|
| Whole run, double-single | 48.2, 44.0, 42.3, 43.3, 46.8 s (median 44.0) | 48.8, 36.0, 34.5, 40.0, 35.5 s (median 36.0) |
| Worker time choosing phi | 37.7-48.2 s, 142-150 requests | 17.4-24.4 s, 62-70 requests |
| Requests in the run | 417-425 | 355-363 |

18% less wall time at the median, faster in 4 of 5 rounds (the first round equal). FP64, one run each: 273.8 ->
254.9 s, phi selection worker time 268 -> 122 s, and the final answer equal to 5.0e-16 of M11 (same decisions).
Every candidate scored by both paths has the same validation statistics: FP64 within 3.2e-15, double-single
within 4.8e-7. The price from two timed requests is noisier than from eight: one FP64 run chose phi 16 instead of
4 at the first calibration (phi 4 timed 2.43 s against 1.90 s in the other runs) and took another path, within
the target.

### Eighth session (2026-12-13): where the GPU waits, rows growing together (change 12)

GPU busy share sampled with `nvidia-smi` every 100 ms during two whole runs of the README column
(`tools/dev/t_job1.sh`, `gpu_busy.py`): 59-63% of a 38 s run. Phi selection and depth search 70-75%, theta pilot
87-93%, production only 34-40%. Production had 3.8 s with no request running (controller work between rounds) and
spent half its worker time on three single-row rounds (change 12). If the GPU never waited, the same work would
take about 21 s.

Change 12, same command, previous build against new, two GPU workers (`tools/dev/t_job3.sh`):

| | Previous build | Change 12 |
|---|---|---|
| Double-single, 5 interleaved rounds | 36.2, 35.3, 34.6, 35.2, 32.1 s (median 35.2) | 32.5, 28.5, 30.9, 30.7, 31.2 s (median 30.9) |
| Production rounds / requests (double-single) | 6 / 363 | 4 / 315 |
| FP64, one run each | 207.8 s, 18 rounds, 691 requests | 194.6 s, 8 rounds, 523 requests |

12% less wall time at the median, faster in all 5 rounds. Both builds made the same decisions until the first
row reached the correction threshold; from there the previous build grew one row per round (FP64: 22 s of
rounds), the new one all of them at once (6 s). The new answers repeat each other to 1e-8 (double-single GPU
spread) and differ from the previous build's by 6.5e-5 of M11, in FP64 and double-single alike: a different
sampling path, far inside the 5% target. The previous build's runs also agree with each other to 5e-8.

After change 12 the GPU is still busy 63% of a run (`t_job4.sh`), but the idle time is spread thin: four GPU
workers with 2 threads each instead of two with 4 gave 31.3 against 32.3 s median over 4 interleaved rounds, with
26% more CPU time (`t_job5.sh`), inside the noise. The default stays at two workers.

### Ninth session (2026-12-13): narrower phi re-check (change 13)

Same command, change-12 build against new, two GPU workers (`tools/dev/c_job1.sh`):

| | Change 12 | Change 13 |
|---|---|---|
| Double-single, 5 interleaved rounds | 31.3, 30.7, 31.1, 30.8, 30.8 s (median 30.8) | 27.8, 27.2, 27.6, 29.4, 28.6 s (median 27.8) |
| Requests (double-single) | 315 (one run 323) | 305 (two runs 353, 329) |
| FP64, one run each | 193.9 s | 195.5 s, same decisions, answer equal to 4.9e-16 |
| Cube (`examples/cube.particle`, Dmax 5 um, 10%), one run each | 13.2 s | 12.5 s, answer equal to 2e-8 |

10% less wall time at the median, faster in all 5 rounds. The rule fired in every double-single README run and
in the cube run; phi 16 won the re-check in all ten README runs, old and new. In FP64 it did not fire (phi 8 was
scored at the first depth, not ruled out), so that run checks that nothing else changed. Three new README runs
repeat the old answer to 4e-8; two took another production path (two more rows grown at the lower levels, the
control weights equal to 3e-6, as close as the old runs' among themselves) and differ by 2.5e-3 of M11, inside the
5% target, still faster than any old run. On the small column col2_e10 the rule did not fire; its 9-12 s runs
switch between two paths in old, new and switch-off runs alike.

Final check against upstream in the same rounds (`tools/dev/r_job1.sh`, 2026-12-13 midday, other jobs running on
the laptop, each program with its own defaults): upstream double-single 147.9, 152.3, 148.7 s (median 148.7 s, CPU
534 s), this branch 34.9, 47.1, 38.7 s (median 38.7 s, CPU 153 s): 3.8x in wall time, 3.5x in CPU time. Two branch
runs are within 6.5e-5 of M11 of upstream, one took another valid path (6.5e-3), as one upstream run did (3e-3).
The owner stopped the speed-up here (the levers left are a few percent each); summary in REPORT_2026-12-11.md.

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
- **Two GPU workers are the default where the machine has room** (change 10). Leave `--threads` out to get
  them; any thread option keeps one worker. `gpu_workers_decision.json` in the result folder says what was chosen
  and why. Give `--fullauto-gpu-workers 1` on a GPU that other jobs also use: the rule checks free memory at the
  start, not later load.
- **Phi selection shares its requests by default** (change 11). `calibration.json` says `shared_phi_request`;
  the history log has `shared_phi_calibration` and `shared_phi_training` lines with the prices used.
- **For reproducible timings, fix phi and depth** (`--phi-points`, `--max-reflections`) once a first run has
  chosen them: fullauto's automatic depth and phi choices use single request timings and can change between
  identical runs on a busy machine, with or without these changes. A fixed depth also changes the error budget:
  the automatic depth search reserves a quarter of the target for the depth error (`FullAuto.cpp` line 1296), and
  with `--max-reflections` given that quarter goes to sampling, so the fixed run needs fewer orientations. Compare
  fixed runs with fixed runs only.
- A resumed run must use the same binary: the fused kernel reports `vertex-phase-fused` in `--version`, so
  checkpoints of older double-single or reduced builds are not bridged to it.

## Not done

- The resident GPU tracer (`--po-trace-backend resident`) still runs two passes for paired requests.
- CPU ray tracing runs alongside the GPU inside each request, but whole runs did not get faster with 8 tracing
  threads instead of 4 (fourth session); per-request serial work limits them, which two GPU workers overlap. Measured and rejected: a larger prepared-beam reuse cache (one prepared orientation of the
  README column at depth 10-12 is about 360 KB; an 8 GB cache made preparation 3x slower and would also make
  repeated phi candidates look cheaper than they are). Not tried: resident GPU tracing with analytic controls
  (fullauto's trace tuning skips GPU tracing whenever analytic controls are on), copy-free lower-depth beam
  lists for paired requests (about 6% of the preparation CPU of a paired request), more tracing threads.
- The narrow-packet trial of fullauto (512/1024-orientation packets for requests of 2048 or more orientations
  with few angle rows) is retired: the worker-side cap of change 4 gives every request 8 packets, and the trial's
  2048-orientation pilots could no longer differ.
- Changes 1-9 were measured on one GPU model (RTX 4070 Laptop); change 10 also on an RTX 3090 Ti. The relative
  gains should carry over to other consumer cards; absolute times will not.
- Two GPU workers stay off for bullets, droxtals and joined rosettes, whose GPU tracing paths need one worker; a
  droxtal comparison did not finish in 15 minutes per run.

## Tools

`tools/dev` holds the scripts used for every number above: `wsl_build.sh` (build a tree in WSL), `block.sh`
(replay a fixed production request), `compare_dat.py` (matrix differences), `validate_gpu_blocks.sh`,
`e2e_fullauto.sh` (whole fullauto runs on several builds), `history_profile.py` and `history_jobs.py` (where a
fullauto run spent its time; `MBSDEV_LOG_ALL=1` keeps every worker event in the history log). Second session:
`cmdlog_run.sh` (`MBSDEV_COMMAND_LOG`: every worker command with its trace/preparation CPU and cache counters),
`perf_block.sh` and `perf_e2e.sh` (perf profiles of a replayed request or a whole run), `eval4.sh` (whole runs of
two builds, alternating), `probes.sh` (builds and runs repository probe tests). Third session: `gaps.py` (controller pauses and worker time
outside processing, from the history log), `MBSDEV_TIMELINE=FILE` with `timeline.py` (time between fixed points
of every worker request), `eval5.sh` (alternating whole runs of several build and environment variants). Fourth
session: `f10_job*.sh` (the queue jobs behind the fourth-session numbers), `MBS_E2E_THREADS=auto` in
`e2e_fullauto.sh` (leave `--threads` out, as two GPU workers require). Fifth session: `g_job1.sh` and `g_job2.sh`
(rule checks, FP64 check, default-against-default rounds), `history_diff.py` (decisions that differ between two
result folders), `job_compare.py`, `job_unmatched.py` and `control_columns.py` (request-by-request comparison of
two runs kept with `--fullauto-storage legacy`).
