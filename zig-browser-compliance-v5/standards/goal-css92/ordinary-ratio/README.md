# v92 ordinary preferred-aspect-ratio sizing

Horizontal ordinary blocks handle either determining axis. Definite used
block size (including a locally resolvable percentage) transfers to auto
inline preferred size on the selected content or border box. Explicit inline
and block limits remain independent. Auto inline minima incorporate actual
outer widths of independently definite direct in-flow children; cyclic
percentages, recursive unknowns, unproved width overflow, fractional
geometry and orthogonal writing modes remain refused. An indefinite
percentage block size can fall back to auto and receive a ratio-derived
height from the inline size. Existing Flex, Grid, and positioned phases are
unchanged in this patch.

Primary basis: CSS Box Sizing Level 4 sections 4.2, 4.3, and 4.4.
Original stock CSS reftests and linked reference bytes are checked against
their pinned WPT Git blobs and rendered independently in both engines.
No runtime executes fixtures. Test and reference must have exact RGB
equality within each engine, not pixel identity across engine font systems.

* WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, 57 eligible stock
  closed ordinary block aspect-ratio reftests considered, 13 new exact
  credited originals (each had a v91 native refusal), with the denominator
  still 40,514. See `new-ids.txt`.
* 10 authored full native/Chromium RGB matches with pinned Chromium measured
  rectangles, plus 4 atomic refusal controls. 73 layout and 217 existing
  intake ReleaseSafe tests passed.
* Default opt-out differential replay: 2,067 documents byte-identical
  (1,852 frames and 215 refusals).
* v91 recovery `084ee7104387748e81a7ea0070c3c22072468922`.
* Isolated renderer SHA `62c3316b09b81075f2c0ed7f28da8586f46164ba21d7e76307f192e84ca91671`.
* Chromium Headless Shell 158.0.8127.107 executable SHA
  `b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`.
