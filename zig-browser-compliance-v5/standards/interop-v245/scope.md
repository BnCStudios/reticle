# Definite single-child Grid resolved tracks

Two untouched WPT originals and 57 new native assertions, preserving all
105 original assertions from the earlier empty/non-grid cohort. Occupancy
is an actual DOM-and-authored-CSS witness: one ordinary direct child with
empty contents, default auto placement, and measured preferred/minimum/
maximum content size. Chromium used geometry is never supplied to Zig.
Both axis sizes derive from authored values and bounds.

The native shared repeat/track geometry kernels perform expansion,
finite/minmax and flexible sizing. A sole unpositioned child contributes
only to the first occupied cell before auto-fit collapses empty tracks.
CSSOM retains zero slots and authored line boundaries. Empty-text child
automatic minimum and max-content are equal in this profile, so an
otherwise fractional valid fit-content cap cannot change its size.
Intrinsic text, multi-child placement, indefinite axes and unsupported
simultaneous bounded/flex growth remain held.

Pinned Chromium and pure Zig agree on 162/162 original assertions,
18 independent exact controls and six planned refusals. All 696 earlier
gap/border results are byte-identical. ReleaseSafe CSSOM: 110/110.
Candidate CSS 2,993/40,514 (7.39%). No new native first-frame, paint,
or full Grid layout claim.
