# Grid explicit fractional tracks and auto minimums

The bounded pure Zig Grid path now distinguishes a fixed minimum
(`minmax(0, 1fr)`) from an authored automatic minimum (`1fr` or
`minmax(auto, 1fr)`). It assigns in-flow items to explicit track cells,
computes a singleton item's minimum outer contribution using the same
glyph advances and soft-wrap opportunities as line layout or its
definite preferred size/explicit pixel minimum, and then resolves the
remaining `fr` space. Measured content is never substituted for an
explicit fixed track minimum. An item spanning multiple tracks that
include a flexible track does not get a content-based automatic minimum;
the adapter rejects nonzero spanning contributions that would require the
unimplemented distribution algorithm.

Numeric `repeat()` expands fixed-count track lists up to the existing
eight-track parser bound. Negative numeric lines resolve against the
explicit grid, never creating new tracks. Invalid or unsupported
geometries leave outputs untouched. The supported writing mode and
paint/action ordering are unchanged.

Validation:
- Layout 41/41 ReleaseSafe tests; style cascade 133/133 ReleaseSafe tests.
- Seven synthetic Chromium comparisons checked identical used rectangles
  and whole-frame RGB; one verifies an unchanged button action rectangle,
  one fetched the pinned WPT Ahem face and painted actual glyphs. Four
  unsupported cases refuse without frame output.
- Original pinned Grid preflight: 633 WPT variants. Eleven pass in both
  engines; six already counted at checkpoint 55, five additional. The
  other 622 were fenced, not treated as verified. Credits: four
  `grid-repeat-integer-00{1,2,3,4}` variants and
  `grid-flexible-track-fractional-flex-factor.html`.

Not covered: indefinite flexible axes, safe rounding for fractional
paint coordinates, arbitrary auto/min-content/max-content tracks,
scroll-container minimums, replaced elements, full spanning distribution,
full wrapping-dependent block contributions, implicit/named lines,
automatic repeat, subgrid, overlapping areas and absolute-positioned
grid children. CSS Grid §6.6, §7.2, §8.3 and §12 remain the reference.
