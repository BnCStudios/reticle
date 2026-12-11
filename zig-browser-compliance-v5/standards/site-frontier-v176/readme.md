# Checkpoint 176: nested responsive Grid in normal flow

A static nested Grid can now take its available inline size from its
actual normal-flow block owner. The bounded route uses the existing
equal zero-minimum track solver and preserves the parent's ordinary
flow, the child's margins, and paint ownership. It does not manufacture
a positioning context or admit shifted, transformed, or unproved
containing groups.

On the [homepage](https://www.mozilla.org/en-US/), the supplemental
script-off replay of unchanged HTML and CSS clears the original gallery
Grid's sizing admission. It next fails at a positioning scope and emits
no frame. The supplemental route uses the separately pinned publisher
JPEG from checkpoint 174, which is not part of the frozen ten input
inventory. This is not a loaded-image, gallery-tile, or whole-site claim.

The authored Chromium comparisons cover stacked, two-column, and
12-track span-six layouts, fractional widths, unequal children, a capped
parent, and normal-flow sibling collapse. The four out-of-scope controls
refuse without publishing output. These comparisons do not increase the
pinned standards counts.

The frozen 1280 × 800 scripts-off gate remains **1/10**. Both Bootstrap
PNGs are byte-identical to checkpoint 175, and all **2,067** historical
native outcomes are unchanged. The full native checks passed: 338 cascade,
353 intake, and 115 layout. Current pinned coverage is CSS 2,930/40,514
(7.23%), JS 9,250/53,832 (17.18%), and HTML tree 1,956/1,973 (99.14%).

The authored run matched Chromium pixel-for-pixel in 13 frames and
correctly left four unsupported frames unpublished.
