# Checkpoint 57: columns, positioned layout, stronger selectors, and CSS value semantics

**1,910 / 40,514 original WPT CSS variants (4.71%)**, up **540**.
All **1,370** previous pass IDs were independently retained. The next
milestone is **2,026** unique passes (5%); **116** remain.

## Real browser behavior

- Positioning now handles nested relative offsets without moving the
  normal-flow cursor, as well as bounded absolute fit-content, stretch, inset
  percentages, auto margins, containing block and paint-index remapping.
  [Positioned layout notes](../zig-browser-compliance-v5/standards/goal-css57/POSITIONED_V57.md) and **19** authored exact
  Chromium RGB/bounds comparisons.
- Horizontal multicolumn layout now measures lines at the actual column width,
  fragments them through fixed-height columns, balances bounded content,
  respects forced column breaks and paints an independent column rule.
  Plain continuation boxes have multiple physical paint rectangles and one
  logical ID. Actionable split links remain explicitly unsupported rather than
  receiving a misleading union hit rectangle. [Multicol notes](../zig-browser-compliance-v5/standards/goal-css57/CSS_MULTICOL_V57.md)
  and **9** authored exact whole-frame comparisons.
- Selectors resolve complex lists inside `:is()`, `:where()` and `:not()`,
  bounded anchored `:has()` and filtered structural indices. Anonymous body
  text and admitted spans share actual line layout; mixed font sizes, inline
  controls and arbitrary nested layout are not inferred. **9** authored
  Chromium relationship comparisons are separate from score credit.
- Typed media arithmetic and nested conditions select actual stylesheet rules.
  Certified `@supports` separates activation, known rejection and unproven
  grammar; a missing capability cannot flip a negated condition.
  [Conditional rules notes](../zig-browser-compliance-v5/standards/goal-css57/CONDITIONAL_V57.md) and **27** authored exact
  Chromium frame comparisons.
- Color mixing and relative color evaluation preserve typed intermediate
  channels, and inherited background `currentColor` is rebound at the
  receiving element. [Color notes](../zig-browser-compliance-v5/standards/goal-css57/COLOR_V57.md). Arbitrary translucent
  or extended-gamut framebuffer output is not claimed.
- Specified and computed CSSOM gained real typed grid, counter, border
  spacing, timing, motion, view-transition and text-fit behavior. See
  [CSSOM notes](../zig-browser-compliance-v5/standards/goal-css57/CSSOM_V57.md). CSSOM results are not paint claims.
  No new runtime dependency was added.

## Accounting across the fixed inventory

The expanded [stock static census](../zig-browser-compliance-v5/standards/goal-css57/STATIC_CENSUS_V57.md) accounts for
**13,046** bounded original test/reference pairs
within the full suite. It screened **12,340** previously
uncredited pairs on the final binary, producing **475** newly
verified original static relationships. **174** of these
were also measured to pass on the unchanged v56 engine under the same
pinned font profile. They are coverage discoveries, not fixes. The other
**301** were refused on v56 under that same profile
and now pass both engines.
The static pass counts include **99** media/conditional cases.

The exact new typed WPT witnesses add **45**
specified, **14** computed and
**6** CSS Color testharness variants after deduplication.
Refusals, timeouts, unexecuted tests and authored controls do not add to the count.
See the [sealed ledger](../zig-browser-compliance-v5/standards/goal-css57/release-css-progress.json) and
[coverage breakdown](../zig-browser-compliance-v5/standards/goal-css57/coverage-summary.json) for the expanded render
dispositions and proof hashes.

The prior **1,370** comprise **706** original rendered relationships,
**493** specified CSSOM, **149** computed CSSOM, **21** original color
variants and **one** stock absolute-length harness variant (all seven
assertions freshly passed in both engines). Retention used archived
reference relationships for the 706 old raster checks; every newly
credited case had a pinned Chromium witness. The exact test profile
`zig build test-cssom-retention` compiles probes and replays the
prior 663 value variants. ReleaseSafe units: **148** cascade,
**122** intake, **50** layout,
**46** HTML tree, **48** specified and
**60** computed; the suites share some imported tests,
so the separate totals are not additive. The intake object built for
AArch64 freestanding.

HTML remains **1,326 / 1,973 (67.21%)** on the pinned HTML tree-construction
records; JS remains **5,384 / 53,832 (10.00%)** of the pinned Test262
language files. Neither inventory represents whole web-platform compliance.
No changed live-site or JavaScript benchmark is claimed.

WPT: `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; Chromium Headless Shell:
`158.0.8127.107`. Final renderer SHA-256:
`d26c6ff98bee92b1e35d6c9d14bc841998bccf08899ec1f45374ac9d0bf4d673`.
