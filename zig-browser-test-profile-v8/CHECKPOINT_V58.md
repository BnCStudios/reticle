# Checkpoint 58: guarded first-letter rendering, floats, block overflow, and alpha backgrounds

**2,052 / 40,514 original WPT CSS variants (5.06%)**, up **142**
from checkpoint 57, with **all 1,910** previously verified variants retained.
This clears the 5% checkpoint of 2,026 original variants. It does not imply
5% of all CSS behavior, full site coverage, or full Chromium parity.
The next whole-suite milestone is 4,052 verified variants (10%).

## What changed

- **First-letter styling in actual layout and paint.** Authored Unicode
  punctuation can join a differently sized first-letter run, sharing a
  measured line baseline. The renderer uses exact glyph bounds and advances
  for the supported pinned fonts. The kerning, script and bidi guards refuse
  cases that need unimplemented behavior. See
  [first-letter scope](../zig-browser-compliance-v5/standards/goal-css58/FIRST_LETTER_V58.md).
- **Scoped physical floats and clearance.** Neighboring empty floats use
  actual exclusion geometry. The original multicolumn Ahem starter now has
  both unmodified test and reference rendered under the exact font profile.
  This does not admit general floats combined with multicolumn, positioned,
  inline, decoration or clip paths.
- **Visible empty-child block overflow.** A child can paint beyond a fixed
  parent's bottom and extend document scroll reach without moving its
  following normal-flow sibling. That scope excludes floats, clearance,
  translucent/positioned/fragmented combinations and general clipping.
- **Translucent solid backgrounds.** Alpha is applied to the ordinary
  background paint, not the entire node. Combining translucent fills with
  element group opacity remains deliberately unsupported. No partial text
  or border alpha, wide gamut, or gradient claims.
- **Typed CSSOM.** Shape coordinates, time values, tree counting and
  subgrid line-name grammar are verified through native specified/computed
  probes; this does not claim clipping, animation or Grid playback/layout.
  See [CSSOM evidence](../zig-browser-compliance-v5/standards/goal-css58/CSSOM_V58.md).

## Proof

The [exact CSS ledger](../zig-browser-compliance-v5/standards/goal-css58/release-css-progress.json)
records original cases and binary/proof hashes. The targeted render profiles
retain original WPT MIME, file bytes, reference graphs and font-role bindings.
Fresh Chromium verifies each new relationship. Old rendering retention
uses historical reference evidence with fresh exact native replays.

New targeted render counts: ahem-discovery: 1, alpha: 12, first-letter: 98, floats: 1, visible-overflow: 13.
New whole original CSSOM assertions: **9 specified +8 computed** variants.
ReleaseSafe **127 intake and 53 layout** tests passed. Unlike the 12,340-case
checkpoint 57 sweep, this run deliberately targeted the individually tested
new families and the entire predecessor pass roster. Unsupported or unrun
cases and authored controls do not enter the numerator.

HTML stays **1,326 / 1,973 (67.21%)** on pinned tree construction and
JavaScript stays **5,384 / 53,832 (10.00%)** of pinned Test262 language
files. No new claim for browser JavaScript APIs, normal live-site rendering,
or split-link hit testing. No runtime dependency added.

WPT revision `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; pinned Chromium
Headless Shell `158.0.8127.107`; renderer SHA-256
`cd48af49aba23e02866db7f355453e7a7640e1d470b19924ca865141ee4493a9`.
