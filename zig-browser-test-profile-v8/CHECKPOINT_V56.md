# Checkpoint 56: intrinsic Grid and Flexbox, real wrapping, and inert HTML templates

**1,370 / 40,514 CSS variants (3.38%)**, up **50**, with **656** more for 5%.

The denominator is the same **40,514 original pinned WPT CSS variants**, not
just the tests admitted by the renderer. There were **zero lost predecessor
passes**: 679 exact native framebuffer relations, 640 CSSOM/color fixtures and
one stock physical-unit fixture. The full unchanged Test262 checkpoint stays
at **5,384 / 53,832 (10.00%)**. No dependency or wire protocol was added.

## Changes that affect rendered pages

- **Grid** now places items before sizing explicit tracks. A bare `fr` or
  `minmax(auto, fr)` can honor a measured singleton automatic minimum; fixed
  minimums and multi-track cases are distinguished. Bounded numeric `repeat()`
  and negative explicit grid lines are supported. Seven authored scenes match
  Chromium byte for byte and assert geometry, including a button hit rectangle.
- **Flexbox** resolves measured automatic inline minimums for the admitted
  horizontal non-replaced leaves and reflows text at the final width before
  cross sizing, baseline alignment and placement. Overflow is computed per
  axis, with the current [CSS Overflow editor’s draft](https://drafts.csswg.org/css-overflow-3/#overflow-properties)
  and pinned Chromium preserving `clip` on a single axis. Thirteen authored
  controls matched exact Chromium RGB; they are not counted as WPT passes.
- **Text** supports the inherited `overflow-wrap` / `word-wrap` alias, forced
  line breaks in the admitted inline profile, and shaped emergency wraps.
  `anywhere` affects min-content; `break-word` does not. Ten additional
  authored geometry/layout controls are kept separate from WPT.
- **CSSOM** handles additional typed border, scroll margin and padding, color,
  clip, hyphenation, name, font variant and decoration syntax. Those passes
  verify CSS declaration semantics, **not** paint support.

## HTML

A corrected template fragment insertion mode, preserved decoded whitespace and
an opt-in inert template-contents snapshot brought a supplemental original
cohort to **50 / 53** agreeing with both Chromium and upstream (three reference
disagreements, no Zig-versus-both differences). The exact SHA-checked union of
the frozen document, frozen fragment and supplementary profiles is
**1,326 / 1,973 (67.21%)** of the pinned **HTML tree-construction records**;
this is not the percentage of the HTML standard or of pages renderable.
All 110 frozen full-document template comparisons stayed green separately.

## Evidence and boundaries

- [Exact CSS ledger](../zig-browser-compliance-v5/standards/goal-css56/release-css-progress.json)
  records unique original IDs, overlapping lanes and content hashes for proofs.
- [Wide census](../zig-browser-compliance-v5/standards/goal-css56/WIDE_CENSUS_V56.md)
  accounts for 26,553 CSS reftest variants. 12,537 script-free equality leaf
  pairs met the bounded census profile. Admission, mismatch and inconclusive
  outcomes do not contribute to the score.
- `zig build test-cssom-retention` in this test-profile directory compiles the
  real Zig probes and runs all 640 predecessor CSSOM and CSS Color fixtures.
  Pass `-Dwpt-git=...`, `-Dwpt-source=...`, and `-Dcss-sealed-inventory=...`.
  Browser fixtures use the unchanged WPT revision
  `87fa1c988337be8a0629c8f78d7a89c8d29d8c32` and Chromium Headless Shell
  `158.0.8127.107`.
- ReleaseSafe units: **135 cascade, 109 intake, 44 layout, 46 HTML oracle,
  43 specified CSSOM and 54 computed CSSOM**.
- Not yet supported: arbitrary Grid implicit/auto-repeated tracks, absolute
  Grid children, subgrid, general nested intrinsic sizing or general clipping
  and scrolling. No claim of general-site or full browser parity.
