# Direct column spanners and measured column sets

The native Zig fragmenter now gives a certified `column-span: all` block
the multicol container's complete content width. It closes the preceding
column set at its measured balanced height, places the spanning block,
and resumes a separate set below its used extent. Each band's column rules
use that band's own offset and block height.

The implementation keeps the [spanner rules](https://drafts.csswg.org/css-multicol/#column-span)
separate from [column filling](https://drafts.csswg.org/css-multicol/#column-fill).
Direct adjacent spanner margins collapse; margins do not pass into and
through a real column set. A prefix before a spanner balances even when
`column-fill:auto` is authored. A fitting fixed-height prefix leaves the
remaining block-axis capacity for its trailing set. With an unconstrained
sequential trailing set there is only one occupied column, but it retains
the authored column width and pitch. At a fixed capacity, a sliceable block
can continue into additional real columns without truncating its paint.

The admitted first-frame lane is direct in-flow spanners, integer-pixel
column bands, simple positive margins, and certified homogeneous tight-cell
text when involved. It refuses nested spanners, insufficient capacity to
place a spanner, mixed anonymous inline column runs, fractional paint bands
or fractional tight-cell ink, and positional/floating spanners. It does not
claim page fragmentation, arbitrary out-of-flow content, or the full CSS
Multicolumn inventory.

The exact-source comparison seals Git blobs from WPT revision
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, verifies the pinned Chromium
headless binary and Ahem bytes, uses local-only resource routes, and checks
each recorded equality/mismatch relationship in both engines. Test and
reference bytes are not modified. Authored full-frame RGB comparisons
are separate from CSS WPT credit. The full pinned CSS denominator remains
40,514.

`replay_multicol.py` provides the complete executable comparison and
`spanner_controls.py` the authored cases. Baseline native preflight closed
344 originals; the final expanded replay prioritizes 38 spanner-related
cases identified from those real baseline outcomes.
