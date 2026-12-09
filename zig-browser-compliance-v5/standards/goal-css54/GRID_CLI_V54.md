# Bounded explicit Grid, integrated into the Zig browser

The detached 1/64-pixel kernel now drives real Grid cascade, used box placement,
SVG paint and agent action rectangles. This implements a closed subset of the
[Grid spec](https://www.w3.org/TR/css-grid-2/#grid-layout-algorithm); it is not full Grid parity.

- Top-level block Grid with up to eight explicit tracks per axis. Definite px
  and percentage tracks; explicit `minmax(fixed,fr)`, and integer px row/column
  gutters. Fractions require exact existing layout precision.
- Uses the CSS content rectangle, not the border or padding rectangle, as
  the origin for grid areas. Auto-sized ordinary children stretch; explicitly
  sized children can be smaller than their area. Source-order sparse placement
  supports positive line numbers/spans, longhands and line shorthands.
- Grid descendants do not independently enter normal document flow. The
  resulting used boxes feed the existing painter, clipping and action map.
- Unsupported: automatic/intrinsic track sizing and bare fr's automatic minimum;
  named, implicit and repeated tracks; inline-grid, nested grids, subgrid and Grid
  Lanes; non-start track distribution, non-stretch item alignment including
  baselines, nonzero item margins, overlap, positioned grid descendants and
  writing modes outside the current profile. The stage refuses, rather than
  publishing guessed geometry.

## Evidence

- Three authored frames at 400, 520 and 800 px. Chromium and native every RGB
  pixel agreed, with asymmetric borders and padding, a flexible
  track beside a percentage track, and an in-flow grid button. The button's
  exact painted, action and Chromium bounding rectangles agreed and moved
  between widths; the ID was unchanged across snapshots of the same document.
- Six negative controls refuse atomically. These verify overlapping areas,
  implicit growth, dense placement, baseline alignment, absolute placement
  and a track type outside the implemented subset.
- 633 original eligible Grid/CSS Grid Lanes pairs were inventoried; 627 were
  not admitted, six compared through the real native renderer and pinned,
  normal-sandbox Chromium. Both honored the original expected relation in
  all six. These are six IDs absent from the 1,114 baseline, not 633 passes.
- ReleaseSafe merged layout units: 37/37. Dedicated Grid value syntax unit: 1/1.

`isolated-grid-wpt.json.gz` binds the source inventory, reference and isolated
runtime identity. `merged-controls.json` separately binds the authored cases
to the Grid + typography integration runtime. Use `prove-grid-cli.py`
from the workspace, with the normal pinned WPT, Chromium and local-font
prerequisites. Supply `--replay-id` repeatedly for targeted retesting of the
same original IDs, or omit it for the full eligible Grid preflight.
