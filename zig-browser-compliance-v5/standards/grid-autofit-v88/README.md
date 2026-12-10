# Grid sizing and placement: actual auto-fit collapse

Grid placement now resolves signed CSS lines against the *expanded*
explicit track count before the auto-fit visual collapse. A negative
line preceding that explicit grid really creates a leading implicit
track. Its sizing pattern cycles backward from the explicit start;
the trailing implicit pattern still cycles forward. Sizing then
compacts only the unoccupied auto-fit tracks. Every track spanned by
an in-flow item stays live. This preserves the line identities while
shrinking the used track and gutter geometry and makes the remaining
flex tracks share the measured available space.

Definite same-unit minmax caps participate in a bounded equal-growth
phase and freeze when they reach their caps. For auto-fit intrinsic
widths, a definite pixel max-width can provide the first repeat
measurement. With a measured min- or max-content width, a second
placement and sizing check must agree on used tracks, item spans, and
positions before the renderer publishes the result. The new proof
refuses unresolved, basis-dependent reconfiguration.

The structural bounds remain conservative: symbolic line names,
out-of-flow grid items, unsupported fractional placement, and
mixed flexible/finite-cap growth with unproved distribution are
outside the new scope. Auto-fill still preserves its empty explicit
tracks. No runtime dependency is introduced.

Discovery starts from the complete pinned cohort of 1,034 uncredited
closed Grid cases and counts only unchanged upstream test/reference
relationships that independently pass both the pinned Chromium and
native Zig renderers. The six new exact IDs are in `exact-new-ids.txt`.
The separate `grid-27-roster.txt` also includes all 21 prior exact Grid
passes. The final safety build replays that roster rather than
promoting newly admitted or blank screens.

Reproduce the layout observations with `verify-grid88.py`. To replay the
27 exact originals, use the previous static census with the pre-Grid
v86 score ledger, the pinned existing 13,046-leaf catalog, and
`--include-plain --font-plain-regular-only --ids-file grid-27-roster.txt`.

The final safe binary passed all 27 exact Grid relationships against
pinned Chromium, 12 authored full-frame RGB/geometry comparisons, and
six fail-closed controls. It retained all 2,067 prior checked captures
byte-for-byte (1,852 frames and 215 intentional refusals). ReleaseSafe
verification: 207 intake tests, 68 layout tests, and 2 Grid grammar tests.
