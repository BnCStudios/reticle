# Road to 5%: the next design decision

The checkpoint goal is 2,026 unique passes out of the same 40,514 WPT
CSS variants. No fixture mutation, alternate denominator, or Chromium
rendering as native output counts. The goal is faithful screens and agent
geometry on original pages, not just accepting more declarations.

**Bottleneck evidence:** the full 4,716-pair HTML census showed thousands
of original documents stopping before pixels. Separately, 1,176 CSS2 XHTML
reftest source files link the same pinned Ahem stylesheet. This is a count
of source files using a shared ingredient, not projected passes. The
selected ordinary Grid, Flex gap-decoration and zoom families together
have at most 535 blocked pairs with historical Chromium-positive
comparisons. They won't reach 5% by themselves.

## Move 37 decision brief

Assumptions to challenge: a fixture may need a particular stylesheet and
font more than a new layout feature; expensive layout work may be blocked
at entry; merely accepting more CSS makes a diagnostic more important,
not a result more trustworthy. Banned shortcuts are stripping linked CSS,
substituting fonts, tuning expected outputs, installing Chromium as the
render backend, and counting an admitted or blank frame as a pass.

Five angles checked: **binding time** (seal resource bytes per navigation),
**representation** (keep typed track results and source-linked paint/hit
geometry), **agency** (independent families and holdouts), **contract**
(accepted original bytes still don't imply layout parity), and
**cross-domain** (a build-style input receipt for deterministic document
replay).

1. **Direct: ordinary Grid.** Read and store explicit tracks, measure and
   place definite tracks first, then add implicit sizing, spans, alignment
   and positioned descendants. Render and hit-test from the same
   geometry. Start with `grid-definition/fr-unit-with-percentage.html`,
   then the existing runnable alignment references. Do not mix Grid Lanes,
   subgrid, or responsive/intrinsic tracks into the first correctness claim.
2. **Upstream: standards admission.** Add CSS Syntax recovery for
   declarations that are demonstrably invalid, without dropping any
   valid unknown winner. Feed recovered HTML actual text/attribute spans
   and the native stylesheet compiler. Measure both test and reference,
   showing the gate that still blocks each original. Authored valid-but-
   unsupported controls must still refuse.
3. **Recommended Move 37: a resource-bound document receipt.** Start with
   a two-resource local case: the exact pinned Ahem CSS and font, plus the
   unchanged original XHTML test and reference at their manifest URLs.
   Validate type, origin, bytes, and load order ahead of time; render actual
   glyph advances and opacity/shape, without a substitute font or network
   fallback. Next add pinned `/css/support/grid.css` and the first ordinary
   Grid track fixtures. Then stage explicit/implicit alignment, positioned
   geometry, and Flex/Grid gap decoration painting from the respective
   finalized layout records. Prefer merging real features shared across
   whole test families over broad fixture-specific gates. Refuse when a
   source or resource is not proven; expand only after an original can
   render on unchanged bytes on both engines.

See [CSS Syntax parsing](https://www.w3.org/TR/css-syntax-3/#parsing),
[CSS Fonts](https://www.w3.org/TR/css-fonts-4/#font-family-prop),
[Grid layout algorithm](https://www.w3.org/TR/css-grid-2/#layout-algorithm),
and [gap decorations](https://www.w3.org/TR/css-gaps-1/).
This is a proposal for the next architectural step, not shipped capability
or claimed tally.
