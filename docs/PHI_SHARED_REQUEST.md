# One request for all phi candidates (design, 2026-12-11)

Goal: cut the time fullauto spends choosing the azimuth count (phi). On the README column at 5% this is about
half of all worker time (22-23 s of 46-48 s, 142-150 of about 420 requests), because each of up to seven
candidates (1, 2, 4, ..., 64) traces the same 8 training and 8 validation scrambles again.

## What makes it possible

- The worker's azimuths are `p * 2pi/N`, p = 0..N-1, with no offset (`Handler.h` line 22). For power-of-two
  counts the grid of N is every (64/N)-th point of the grid of 64, and the angles are bit-identical: dividing
  2pi/N by a power of two and multiplying by it again is exact. The FP32 direction tables are built from these
  doubles, so they match too.
- The worker keeps one Mueller cell per (phi, theta) and averages over phi only when it writes its output
  (`TracerPOTotal.cpp` about lines 7661, 7712, 7737, 7783; the analytic control cells the same way). A rule N
  that divides the request's count is the average over every k-th cell, k = count/N, taken in the same order as a
  request at N would take it.
- Upstream already shares work between phi rules for joined rosettes (`FullAutoTiledPhi.inc`), through a trace
  cache. That code also sets the precedent for pricing the candidates (below).

## Worker side

- New option `--phi-subrules N1,N2,...`: each a power of two dividing `--phi-points`. Besides its normal result
  the request writes `result/phi_N/result.dat` and `result/phi_N/result_analytic_facets.tsv` for each N, in the
  same formats, from the same cells.
- Only the output paths the phi calibration uses need it: unpaired requests, with and without analytic controls,
  mirrored gamma included. Any other path refuses the option with a clear message.
- Acceptance: for every N, the subrule output of a request at 64 against a separate request at N, same seed:
  FP64 equal to rounding (about 1e-15 of M11); double-single within its usual spread.

## Controller side (`Calibrate`, `FullAuto.cpp` about line 3043)

- Used when two or more candidates are tried, phi is not fixed, and the tiled rosette path is not used.
- Pricing, as upstream's tiled path does it: for each candidate, 2 of the 8 validation scrambles run as normal
  requests (cold, standalone); their time x 4 is the candidate's `seconds` in the score. The other 6 validation
  scrambles and the 8 training scrambles run once each at the largest candidate with `--phi-subrules`, and are
  split into one Job per candidate.
- Split Jobs carry their own cache identity, marked as derived from a shared request, so caching, checkpoints and
  resume treat them like any other job, and a shared request is never mistaken for a standalone one.
- The pilot refinement loop (a candidate whose interval is unresolved doubles its count) keeps using standalone
  requests: it is rare and per candidate.
- A switch brings the old behaviour back (environment `MBS_FULLAUTO_PHI_SHARED=0` or a `--fullauto-...` option).

## Decided and found after the design review (2026-12-11)

- Owner's choice for pricing: "Time 2 own runs" (each candidate's validation scrambles 0 and 1 run standalone; time
  x 4 is its cost), as upstream's tiled path does.
- Independent design review (Opus), checked against the code:
  - A split must be a job folder of its own: stored jobs are validated by `folder/result/result.dat`,
    `result_analytic_facets.tsv`, `stdout.log` and a metadata line with `seconds > 0` and checksums
    (`ValidateStoredJob`, FullAuto.cpp about line 661). Plan: a derived job per candidate whose source manifest
    names the shared request; the shared request's receipt also covers the subrule files; split identities are
    derived from the shared identity and the rule, so a resume can split again.
  - The split's `seconds` must be defined, or later angular assembly and working rechecks that reuse the split
    (`SameSampling`, `ForecastFullGridCost`) would price phi=N with the time of the request at 64. Plan: the
    candidate's standalone time per scramble.
  - The score-floor screen is on by default for coherent runs (`MBS_FULLAUTO_PHI_SCORE_FLOOR`, FullAuto.cpp line
    1164); its branch re-runs training standalone. The shared path must use its own training there.
  - Raw-phi reuse (`FullAutoRawPhi.inc`) checks seeds 0 and 1 against direct requests, so the standalone timing
    scrambles are validation seeds 0 and 1.
  - Two GPU workers are the default now: a timing request beside a request at 64 would look slower than it is.
    The timing pairs run as their own batch, before the shared requests.
  - The worker kernel layout depends on orientations x directions (`GpuDiffraction.cu` about lines 6457, 6891), so
    FP64 subrule outputs are equal to rounding, not bit-equal; the acceptance bound is set from a measurement.
  - Each subrule also needs its own `result_integrals.tsv`, which the completion receipt hashes.
- Gain estimate corrected: the score floor already skips training for screened candidates, and 30-40 of the
  measured requests (pilot refinement, raw-phi checks, a second calibration after a mirror check, working
  rechecks) are not touched. Phi selection 22 s -> about 10-14 s on the README run, to be measured. (Measured
  2026-12-12: see "Whole runs, measured".)

## Worker side, built and measured (2026-12-11, plan H2/H3)

- `--phi-subrules N1,N2,...` (hidden worker option; `src/PhiSubrules.h` parses it): each N below `--phi-points P`
  with P/N a power of two. RunConfig refuses it without seeded Haar Sobol PO and an explicit `--phi-points`, and
  with paired depth, orientation prefixes, analytic backscatter, facet samples, azimuth Gaussian, no-shadow
  output, FFT, the Haar mirror and rotation audits, the automatic theta grid and multigrid. The worker refuses MPI
  and FFT again at run time, and main.cpp fails a request whose path did not write the subrules.
- `TraceWeightedOrientations` copies the mirrored cells before the facet correction, then per rule takes every
  (P/N)-th cell, repeats the facet correction and summary with the same expressions (division by N inside each
  term, same order), and writes through `WriteMatricesToFile` with the sphere set to N azimuths. The extra writes
  print nothing to the log and leave the request's integral summary alone (`m_quietIntegralLog`).
- Files: `OUTPUT/phi_N/BASE.dat`, `BASE_analytic_facets.tsv` (with controls), `BASE_integrals.tsv`.
- Acceptance, `tests/test_phi_subrules.py` (job `tools/dev/h_job1.sh`, RTX 4070 Laptop, column 1 2 1, 512
  orientations, depth 8, 37 theta rows, P=64, rules 1..32, cases coherent, absorbing with facet controls, mirror
  gamma with controls, incoherent):
  - CPU (4 threads): all 16 elements and Mij/M11 within 6.7e-16 of M11, integrals within 7.5e-15; passes the
    script's 1e-12 bound. CLI tests: 271 pass, none fail.
  - FP64 GPU: all 16 elements and Mij/M11 within 1.1e-15 of M11, facet summaries within 6.7e-16, integrals within
    1.5e-14 (the largest in the error-estimate column, itself a small relative number).
  - Double-single GPU: within 6.4e-7 of M11 (facet summaries 3.5e-7). The request's own output at 64 against a
    plain request at 64 differs by 1.2-1.9e-8 (the run-to-run spread of this path); both are far below the
    5.6e-6 distance of double-single from FP64.
  - Cost: one shared request costs about one request at 64 (DS 1.1-1.7 s, FP64 2.5-2.7 s); the seven separate
    requests cost 3.4-8.3x as much in total.
- Review (fresh Opus, Codex held by the Mon-Wed reserve): no path found where a subrule differs from a request
  at N beyond rounding. Fixed after it: the writer exchanged M with `std::swap`, which deep-copies `Arr2D` three
  times and could leave M freed if an allocation failed; it now uses `Arr2D::Swap` (pointer exchange, cannot
  throw). The snapshot of the cells stays one copy of M ((P+1) x rows x 128 bytes; 2.4 MB at P=64 and 181 rows).
  The GPU checks now have bounds (FP64 1e-13, double-single 2e-5), and P=48 (rules 3..24) and the resident GPU
  tracing path run end to end (job `tools/dev/h_job3.sh`). Job 3 results, all passing: CPU P=64 matrices within
  3.2e-15 (all columns 7.5e-15), CPU P=48 rules 3..24 within 7.8e-16; FP64 GPU matrices within 1.1e-15 (all
  columns 2.2e-14); double-single matrices within 6.6e-7 (all columns 2.6e-6, in the integral error-estimate
  column); double-single with `--po-trace-backend resident` matrices within 5.4e-7. CLI tests 271 pass.
- For the controller (H4): the memory worker's stream output estimate must include the subrule files, and the
  subrule files are not covered by the job's completion receipt yet.
- H4 idea from reading upstream's tiled path (`FullAutoTiledPhi.inc`): it keeps each candidate's jobs in memory
  (`PhiPilotTable`), never as job folders; Calibrate already reads them through `prepared`. The shared requests
  themselves are ordinary jobs with folders and identities (their command carries `--phi-subrules`), so a resume
  finds them and the split can be redone from their files. That may replace the split job folders planned above;
  to be checked against the later users of calibration jobs (`SameSampling`, `ForecastFullGridCost`, raw-phi
  reuse) before building. Read so far: `SameSampling` (FullAuto.cpp about line 1897) matches on phi, kernel,
  mirror, controls and execution hash, and the cache is indexed by count, seed, depth and offset. A shared request
  enters it as a correct phi=64 job whose time is close to a plain request at 64 (measured above). In-memory
  splits would not enter it, so later stages at the chosen phi (angular assembly through `SamplingCandidates`,
  `ForecastFullGridCost`) could no longer reuse the calibration jobs of that phi and might send extra requests.
  H4 choice: in-memory splits (simple, as upstream's tiled path) if H5 shows few extra requests; otherwise
  cached split jobs.

## Controller side, built (2026-12-12, plan H4)

- Choice: in-memory splits, as upstream's tiled path does, not cached split jobs. Checked against the later users
  of calibration jobs:
  - The training and validation seeds (FullAuto.cpp line 71) are used only inside `Calibrate` and its helpers
    (tiled and raw phi); production, depth search, theta pilot, mirror and tuning use their own seeds, and
    `ExecuteCorrected` corrects production seeds only unless `phiCutoffPilot`. So `SameSampling`,
    `SamplingCandidates` and `ForecastFullGridCost` meet calibration jobs only in a later `Calibrate`.
  - A later `Calibrate` runs at another depth or mirror setting in practice. Measured on a branch-head README run
    (gauto_gwdef_r1): the first calibration at depth 6 with 65 theta rows, the working recheck at depth 10 with 201
    rows; nothing could be reused between them. A mirror recalibration flips `mirror`, which `SameSampling`
    checks.
  - Raw-phi reuse (`RememberRawPhi`) records validation jobs only when controls are on, and is read only when they
    have been switched off (analytic fallback, an error path). Prepared tables skip it, as in the tiled path, so
    the fallback's calibration runs its own requests.
  - The shared requests are ordinary cached jobs (their command carries `--phi-subrules`), so a resume finds them
    and splits them again from their verified files.
- Code: `src/FullAutoSharedPhi.inc` (`CanSharePhi`, `BuildSharedPhi`, `SharedPhiBatch`, `SplitPhiSubrule`,
  `SharedPhiTraining`), used by `Calibrate` when the tiled path and raw-phi reuse are not, and two or more
  candidates are tried. Both fill the same `PhiPilotTable`. Order: one `DirectStage` batch at the largest
  candidate with `--phi-subrules` for validation scrambles 2..7 (plus training 0..7 when every candidate is
  fitted); then per candidate validation scrambles 0 and 1 as one standalone `Stage` (its own batch, so no timed
  request runs beside a request at the largest candidate); then the split.
- Price: the candidate's two standalone times x 4 (`standaloneSeconds`), as the tiled path, and its setup is the
  larger setup of those two requests. The shared batch runs first because it builds the analytic mean cache, which
  the first candidate's training did on the old path; with timing first, phi=1 was charged that one-off setup
  (col2 run of job 4: score 0.254 on 0.215 s, the others about 0.001 setup). A split's `seconds` is the
  candidate's time / 8 and its setup the timed setup, never those of the request at the largest candidate.
- Training (review finding, 2026-12-12): without the score floor every candidate is fitted, so all training is
  shared up front. With the floor (the default for coherent runs) training is planned when a candidate needs it
  (`SharedPhiTraining`): the set that may still train is that candidate and every later one the floor cannot yet
  rule out against the current best (all later ones before any score exists; a superset, since the best only
  falls). One shared batch at the set's largest rule costs about that rule's standalone price; training alone
  costs the candidate's price now and at least the cheapest other's later if any other trains. The batch is
  shared only when it is not dearer than that. Which requests supply the scrambles changes; no decision does.
  Measured why: up-front training lost one round of job 5 (a working recheck with 64 as the largest candidate ran
  all training at 64: 14.2 s shared batch, 50.1 s run), and training the first candidate always alone (job 7)
  cost about 4 s of median wall against up-front training (41.0 vs 37.1 s, old path 46.6 and 46.5 s).
- Score floor log: `training_skipped` is true only when no training requests ran for that candidate;
  `control_fit_skipped` is always true there.
- Receipt: `CompleteNative` lists `result/phi_N/result.dat`, `result_integrals.tsv` and (with controls)
  `result_analytic_facets.tsv` in `integral_outputs.fnv`; `SplitPhiSubrule` reads a rule only after checking it
  is listed there with a matching hash. Memory mode: the staging estimate grows by one output set per rule.
- Refused (old path, logged as `phi_shared_decision`): fixed phi, GO, cutoff-corrected phi pilots, worker options
  the worker refuses with `--phi-subrules`, and trace backends other than cpu and resident (not checked with
  subrules).
- Switch: `MBS_FULLAUTO_PHI_SHARED=0`. A run keeps the setting it started with (`phi_shared_request_v1.txt`,
  "1" or "0"); without that file the default is on, and off on a compatible resume (an older run). On adds the
  fingerprint line `phi-shared-request-v1`; the variable itself is left out of the environment fingerprint, so
  starting again with or without it does not refuse the resume (review finding: a compatible resume of a run
  started by this binary was refused).
- Dispatch never switches a subrule request to packet tracing (`PacketTracingCandidate`); that tracer was not
  checked with subrules (review finding: calibration pilots of 8192+ orientations on 8 or fewer theta rows could
  get it after `CanSharePhi`). Logs: `shared_phi_calibration`, `calibration.json` field `shared_phi_request`.
- Reviewed by Codex (gpt-6.2-sol high; the budget check refused gpt-6.2-astra), 2026-12-12. Held and fixed: the
  switch broke a compatible resume; the cold analytic setup was charged to the first timed candidate; dispatch could
  give a subrule request packet tracing; `training_skipped` overstated; up-front training can cost more than the
  old per-candidate training (all fixed as described above). Its idea of making the timing pair the only source of
  a candidate's price is what the fix does. The comparison script now fails on no match or a missing statistic.

## Whole runs, measured (2026-12-12, plan H5)

RTX 4070 Laptop (busy shared PC), README column at 5% (`--particle 1 5 2 --fullauto 0.05`), two GPU workers by
default, one binary (~/mbs/ph) with the shared path (default) against `MBS_FULLAUTO_PHI_SHARED=0`, rounds
interleaved (tools/dev/eval5.sh). Final code = job 8 (tools/dev/h_job8.sh).

| Build of the controller | Shared median wall | Old median wall | Phi selection, worker s (shared / old) | Requests |
|---|---|---|---|---|
| job 5: training up front, timing before the shared batch | 37.1 s (4 of 5 faster) | 46.5 s | 12.8-21.1 / 39.6-45.1 | 331 / 425 |
| job 7: first candidate always trains alone | 41.0 s (4 of 5) | 46.6 s | 19.1-23.7 / 38.1-45.4 | 347 / 425 |
| job 8 (final): training shared when priced cheaper | 36.0 s (4 of 5, r1 equal) | 44.0 s | 17.4-24.4 / 37.7-48.2 | 355-363 / 417-425 |

- Final: whole run 44.0 -> 36.0 s median double-single (18% less); worker time in phi selection about halved.
  Answers of all ten runs within 4.1e-8 of M11 of each other (same decisions).
- Equality (data, not timing): every phi candidate scored by both paths on the same depth and grid has the same
  validation statistics (`tools/dev/phi_stats_compare.py`): FP64 within 1.0e-15 to 3.2e-15 (jobs 6, 7, 8);
  double-single within 2.7e-7 to 4.8e-7. FP64 whole runs with the same decisions: final answers equal to 5.0e-16
  (job 6 shared vs old; job 7 shared vs job 6 old).
- FP64 timing (one run each): 273.8 -> 254.9 s (job 6); phi selection worker time 268 -> 122 s.
- Worker subrules on the GPU pipeline path (`--orientation-pipeline`, the CUDA default inside fullauto; job 5):
  FP64 within 7.3e-15 of M11 (matrices 7.8e-16), double-single within 9.8e-7. CPU fullauto run (job 4) and a
  resume of a stopped legacy-storage run (job 5: the second run sent no timing or shared requests and split the
  14 shared requests from verified files) pass. CLI tests 271 pass.
- Seen, and expected from the owner's pricing choice: the price from 2 timed requests is noisier. In job 8's FP64
  run phi=4 timed 2.43 s against 1.90 s in the other runs, so phi=16 won at depth 6 (score 6.71 vs 6.91) and the
  run took another path (answer 2% of M11 from job 6's, both within the 5% target).
- Seen on the old path, not caused by this change: job 7's FP64 old-path run allocated more samples to its lower
  levels than job 6's identical run ([8192, 1024, 2048] vs [8192, 512, 512] per seed), hovered just above the
  target and stopped at the 32-round limit (exit 3). The multilevel allocation is timing-driven (docs/IDEAS.md,
  "Decide from work units or robust rates").

## Expected gain and risks

- Requests in a full phi selection: about 7 x 16 = 112 now; about 7 x 2 + 14 = 28 shared. A shared request costs
  one trace plus diffraction at the largest count, so the saving in time is smaller than in requests. Estimate:
  phi selection 22 s -> 8-12 s on the README run, 15-25% of the whole run. To be measured.
- The candidate's price comes from 2 timed scrambles instead of 8, which is noisier. fullauto's choice of phi can
  then differ on a busy machine; every choice still has to meet the same accuracy checks. This is the owner's
  call before the controller side is built (open question in the session's closing block).
- Phi values that are not powers of two (explicit `--phi-points`, limits) skip the shared path.

## Narrower phi re-check at the chosen depth (2026-12-13, plan 02 stage C)

Owner's pick, 2026-12-13: "Cheaper phi re-check". Every accuracy check stays; a run may settle on another phi.

### What the re-check costs now

After the depth is chosen, `Calibrate(x, working=true)` re-chooses phi at that depth on the working theta grid
(FullAutoAdaptive.inc about line 816, right after the first calibration in the same startup block). Candidates:
previous, previous/2, previous*2 and minPhi; previous is scored first, so the score floor can skip the others'
training. README column, gb build (runs t5_def_r1/r2, t3_new_r3), depth 10, 201 rows, candidates {1, 8, 16, 32}:

| Step | Requests | Wall |
|---|---|---|
| Shared validation batch at phi 32 (scrambles 2-7) | 6 x ~1.0 s, 2 at a time | 3.0-3.1 s |
| Timing pairs (scrambles 0, 1) phi 1 / 8 / 16 / 32 | 2 each: 0.22 / 0.28 / 0.55 / 1.07 s | 2.2-2.4 s |
| Training phi 16, alone (sharing at phi 32 priced dearer) | 8 | 2.1-2.2 s |
| Training phi 8, alone | 8 | 1.1-1.4 s |
| phi 1 and phi 32: ruled out by the score floor, no training | 0 | 0 |

About 8.5 s of a 31 s run. The first calibration (depth 6, 65 rows, all seven candidates) is about 5 s.

### What the saved runs say (tools/dev/phi_recheck.py, 139 runs with a re-check in WSL ~/mbs/runs)

- The re-check changed the winner in 17 of 139 runs: 32->16 nine times, 4->2 four (FP64), 64->32 three, 16->32
  once. So it does useful work, and nearly always toward previous/2.
- previous*2 was ruled out by the score floor at the first depth in 129 runs. At the re-check the floor ruled it
  out again in 128; once (f10auto_nauto_r1) it was scored and won a near tie: 8 / 16 / 32 scored 5.9 / 6.2 / 5.9.
- previous/2 is not safe to drop the same way: ruled out at the first depth twice, and once (h5_new_r1) it won the
  re-check.
- minPhi (1) is always scored at the first depth (it is the first candidate, so nothing can floor it there). At the
  re-check the floor ruled it out in 133 of 139 runs and it never won; it costs only its timing pair (0.22 s).
- Why previous*2 does not come back: doubling phi costs relatively more at the deeper depth. Price ratio
  phi(2p)/phi(p) where both were scored at both depths (128 pairs, col5 and the droxtal): median 1.26 at the first
  depth, 1.75 at the re-check depth, higher at the re-check in 115 of 128.
- A safety net stays: during production the late phi rescue (FullAutoWorkingPhi.inc, TryWorkingPhi) can still
  raise phi when the chosen rule is exceptionally noisy.

### The rule (after the Codex design review)

1. Drop previous*2 from the startup re-check when the calibration just before it ruled previous*2 out by the
   score floor. Evidence, in memory only: every non-working Calibrate that ran with the score floor keeps the
   candidates the floor ruled out (bound and incumbent), the chosen phi, mirror and controls. Any Calibrate
   consumes it; a working Calibrate uses it only when its previous phi is that chosen phi and mirror and controls
   are unchanged; the adaptive startup block clears it right after its re-check (also when the re-check is
   skipped because the grid did not grow enough). So later re-calibrations (mirror failure in a round, cutoff
   audit failure, analytic-control fallback) keep all four candidates. A restored adaptive checkpoint skips the
   startup block and a depth promotion builds a new engine, so no file is needed. previous/2, previous and minPhi
   stay.
2. Safety net: the dropped rule is evaluated after all when the kept candidates give no resolved winner, or all
   of them fail the analytic-mean screen (standalone validation and training, as the old non-shared path).
3. A joined rosette's tiled phi path needs three candidates: the drop is skipped when it would turn that path off.
4. Switch MBS_FULLAUTO_PHI_RECHECK_NARROW=0 restores the four candidates. Kept per run like the shared-phi switch:
   receipt phi_recheck_narrow_v1.txt, default on for a new run with the score floor, off for a compatible resume
   of an older run (no receipt), the variable itself out of the environment fingerprint, fingerprint line
   `phi-recheck-narrow-v1` when on. The receipt is a plain file written during Init, before configuration.txt
   can exist (as gpu_workers_auto_v1.txt), so no interruption leaves a run without it. Logged: `phi_recheck_candidates` (dropped rule and its evidence),
   `phi_recheck_restored`; calibration.json gets `recheck_dropped_phi` and `recheck_dropped_phi_restored`.

Codex review (gpt-6.2-astra high, saved C:\Users\User\.claude\tools\codex-review\data\reviews\20261213-070308-mbs-fast-fullauto.md),
each finding checked against the code:

- Held, fixed: the first draft's fingerprint line plus the raw variable in the environment fingerprint would have
  refused compatible resumes of runs that already had the coherent planning receipt, and an explicit =1 vs the
  default (now the receipt pattern above).
- Held, fixed: with the startup re-check skipped, the evidence stayed in the engine and a later cutoff-failure
  Calibrate could have narrowed its search (now cleared after the startup block).
- Held for the method, not the numbers: tools/dev/phi_recheck.py paired the last first-type and last working
  calibration and broke ties toward the smaller phi. Recounted from the controller's own calibration.json
  snapshots (first startup re-check and the calibration right before it): the same 139 runs, 17 winner changes,
  previous*2 floored first in 129 and back as winner once. The script now counts that way.
- Taken as a risk, with rule 2 as the answer: the first depth's floor is no bound on the working grid's score;
  a particle whose noise only shows on the denser grid could need previous*2. The data say 1 in 129, a tie; the
  late phi rescue in production stays.
- Taken: the training "riders" (draft rule 2) dropped. It saved about 1.2 s only when previous*2 survived the first
  floor (about 7% of the saved runs), and riders that the floor screens later are paid for for nothing.
- Taken: measure on another shape too (job c_job1: a cube from examples/cube.particle; the droxtal runs need
  over 850 s on the laptop).

Not taken: skipping the re-check (17 of 139 winners changed, mostly a noisy depth-6 pick of 32 corrected to 16);
dropping minPhi without floor evidence (0.22 s, and no evidence at the first depth); cheaper pricing than 2 own
timed requests (the owner's choice of 2026-12-11).

### Expected gain (README column, previous phi 16)

- Shared batch at phi 16 instead of 32 (6 x ~0.55 s instead of ~1.0 s: about -1.3 s), no phi-32 timing pair
  (-1.07 s), and training 16 shared with 8 and 1 (the batch top is now 16, so SharedPhiTraining's existing price
  test shares it: about -1.2 s). About -3.5 s of 31 s (11%). To be measured (plan 02 C3).

### Measured (2026-12-13, tools/dev/c_job1.sh, change-12 build ~/mbs/gb against ~/mbs/gc)

- README column, double-single, 5 interleaved rounds: median 30.8 -> 27.8 s, faster in all 5; the rule fired in
  all 5 (32 dropped, training of 16 shared with 8 and 1); phi 16 won every re-check, old and new. Three new runs
  repeat the old answer to 4e-8; two took another production path (2 more rows grown at the lower levels) and
  differ by 2.5e-3 of M11, inside the target.
- FP64 README: the rule did not fire (phi 8 scored at the first depth); same decisions, answer equal to 4.9e-16.
- Cube (examples/cube.particle, Dmax 5 um, 10%): fired, 13.2 -> 12.5 s, answer equal to 2e-8.
- col2_e10: did not fire; old, new and switch-off runs share the same two paths. CLI tests 271 pass; the
  cutoff/staged probes pass.

### Code review (Codex gpt-6.2-sol high, saved C:\Users\User\.claude\tools\codex-review\data\reviews\20261213-073323-mbs-fast-fullauto.md)

- Held, fixed: the receipt was written after configuration.txt (Run), so an interrupted checkpointed run, or a
  memory-storage run before its first export, could restart without it and be refused (or a compatible restart
  infer the wrong setting). Now written during Init as a plain file. The shared-phi receipt
  (phi_shared_request_v1.txt) has the same order; not changed here (noted in HANDOFF.md).
- Rejected: "the late phi rescue covers only some poor choices" repeats the risk stated above.
- Taken: the fallback that brings previous*2 back had never run; c_job2.sh forces it in a patched test build.
