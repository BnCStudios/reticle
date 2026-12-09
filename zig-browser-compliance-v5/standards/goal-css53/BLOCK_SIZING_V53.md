# Normal block used height and min/max-height

Base: the exact checkpoint 52 source archive, SHA-256
`fdb1d65b9b87a1320ddfcb72765c47b41bdad0c34bb67aa7cb84d6644b0f58e3`.
The detachable height patch touches `zig-browser-layout/layout.zig`,
`zig-browser-style/src/cascade.zig`, and
`zig-browser-css-intake/src/intake.zig`.

- A block's preferred height and its minimum and maximum survive the
  cascade independently. Normal-flow percentages use a definite parent
  content-box block size after actual box sizing and clamping. If the
  parent is indefinite, the child's preferred height acts as auto,
  minimum as zero, and maximum as unbounded. A min-height floor on an
  auto-height parent does not manufacture a definite child basis.
- Min constraints apply after max, including when min exceeds max.
  An empty min-height-positive box separates adjacent sibling margins.
  In the supported nested profile, a binding min-height traps the last
  child's bottom strut; when it does not bind the strut joins the parent's
  following gap. Positive and negative extrema stay independent.
- Whitespace-only anonymous runs between block siblings in collapsing
  modes do not create an inline line or change the group's text owner.
  Significant or preserved text mixed with nested blocks is still refused.
- No new runtime dependencies. Absolute/flex/control percentage height
  and constraints, overflow, intrinsic keyword sizing, fractional
  authored block-height coordinates, escaping top margin struts, and
  authored root-height and viewport-quirks interactions are out of scope.
  The parser retains a typed subset and does not guess these behavior paths.

Primary references: [CSS 2.2 visual formatting and height](https://www.w3.org/TR/CSS22/visudet.html#the-height-property),
[CSS 2.2 margin collapse](https://www.w3.org/TR/CSS22/box.html#collapsing-margins),
and [CSS Sizing 3 percentage sizing](https://www.w3.org/TR/css-sizing-3/#percentage-sizing).
Current Chromium and original WPT behaviors are independent oracles.

The authored comparators use 800×600 ordinary loopback pages and compare
the full native frame against pinned Chromium. They do not count toward
the WPT numerator. The exact WPT replay selects unchanged archived test
and reference files from the 4,716 pinned eligible inventory by original
height property syntax; output contains every one of the 340 selected
dispositions. Native rendering must satisfy the actual upstream relation
before Chromium is used to verify it. Prior credits are deduplicated
against the v52 ledger. No Chromium DOM or paint output feeds Zig layout.

## Verified with the final tranche

- Native styled browser SHA-256
  `9d1e1b824a6bc27cf65ae491f34200f76a86294fece7870338ed7d19d400abf6`.
- 13/13 authored controls match Chromium pixel for pixel.
- Three exact distinct WPT variants are new against v52, and the same
  three pass in the ordinary and HTML-recovery entry profiles
  (not six WPT credits):
  `css/CSS2/normal-flow/margin-collapse-min-height-001.html`,
  `css/CSS2/normal-flow/margin-collapse-min-height-003.html`, and
  `css/CSS2/normal-flow/min-height-separates-margin.html`.
- 122 ReleaseSafe cascade, 26 layout, 107 intake, and 10 separate CLI
  tests passed. The freestanding AArch64 layout verification passed.
