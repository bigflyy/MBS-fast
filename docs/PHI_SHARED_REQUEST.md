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
  rechecks) are not touched. Phi selection 22 s -> about 10-14 s on the README run, to be measured.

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

## Expected gain and risks

- Requests in a full phi selection: about 7 x 16 = 112 now; about 7 x 2 + 14 = 28 shared. A shared request costs
  one trace plus diffraction at the largest count, so the saving in time is smaller than in requests. Estimate:
  phi selection 22 s -> 8-12 s on the README run, 15-25% of the whole run. To be measured.
- The candidate's price comes from 2 timed scrambles instead of 8, which is noisier. fullauto's choice of phi can
  then differ on a busy machine; every choice still has to meet the same accuracy checks. This is the owner's
  call before the controller side is built (open question in the session's closing block).
- Phi values that are not powers of two (explicit `--phi-points`, limits) skip the shared path.
