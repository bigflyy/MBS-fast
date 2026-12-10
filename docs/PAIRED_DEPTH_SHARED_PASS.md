# One diffraction pass for both depths of a paired request

A paired-depth request (`--max-reflections N --paired-depth M`, M < N) returns the Mueller matrix at both depths
on the same orientations. Fullauto uses such requests for its depth differences, and in saved production runs
they are most of the diffraction time.

## What was wasteful

The beams of the lower depth are a subset of the beams of the upper depth: those with at most M internal
reflections, plus the external (shadow) beam. The tracer nevertheless ran the complete diffraction twice: once
over all beams for depth N, and again over the subset for depth M.

Measured on the CPU plate block (ka=40 plate, depths 14 and 12, 211 x 32 directions, 32 orientations, 2 threads,
baseline binary): paired request 14.1 s of diffraction; depth 14 alone 6.9 s; depth 12 alone 3.0 s.

## What happens now (CPU backend)

For every orientation whose lower beam set is a filtered copy of the upper one (`PreparedOrientation::
lowerSharesUpper`, the normal case):

- coherent PO: the field of the lower beams is summed, its Mueller matrix goes to the lower depth, then the
  remaining beams are added to the same field and the complete field gives the upper depth;
- incoherent PO: the per-beam Mueller sums of the lower beams go to the lower depth and are added to the sum of
  the remaining beams for the upper depth.

`HandlerPO::HandleBeamsToLocal` takes a `PairedDepthSelect` argument (All, Lower, Extra) for this. The rule that
selects the lower beams is the one the tracer already used to build the lower set.

Orientations whose two depths need different pruning maxima are prepared separately, as before, and keep the
second pass. `MBS_PO_PAIRED_SEPARATE=1` restores two passes everywhere.

## Result

Same block, 4 threads: diffraction 6.5 s before, 4.3 s after. Both output files agree with the baseline to
1e-15 of M11 (the lower depth sums the same beams in the same order; the upper depth sums the same beams in a
different order).

## Not done yet

The CUDA paths still run two passes: `HandleOrientationsToLocalGpu` on the complete set and on the lower set, and
the resident tracer calls `HandleResidentConvexGpu` twice. The same idea applies there: pack the lower and the
remaining beams of an orientation as two consecutive ranges and let one kernel thread add both, writing the lower
Mueller matrix after the first range.
