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

## Expected gain and risks

- Requests in a full phi selection: about 7 x 16 = 112 now; about 7 x 2 + 14 = 28 shared. A shared request costs
  one trace plus diffraction at the largest count, so the saving in time is smaller than in requests. Estimate:
  phi selection 22 s -> 8-12 s on the README run, 15-25% of the whole run. To be measured.
- The candidate's price comes from 2 timed scrambles instead of 8, which is noisier. fullauto's choice of phi can
  then differ on a busy machine; every choice still has to meet the same accuracy checks. This is the owner's
  call before the controller side is built (open question in the session's closing block).
- Phi values that are not powers of two (explicit `--phi-points`, limits) skip the shared path.
