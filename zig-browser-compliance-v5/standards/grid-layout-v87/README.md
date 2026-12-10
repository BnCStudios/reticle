# Native placement and sizing of implicit Grid tracks

Unchanged Chromium is the reference, not the engine. The Grid layout path
now separates source declarations, canonical placement, completed inline
track sizing, and finally block measurement. Row/column sparse and dense
placement grow only the permitted axes and retain source indices. Used
implicit tracks cycle their authored auto-track pattern after the explicit
grid. The fixed auto-fill pattern accounts for every gap and the fixed
prefix/suffix, capped at 64 resolved tracks. Positive and negative line
numbers remain anchored to the explicit track list; negative indices into
an auto-repeated or pre-explicit track are still unproved.

For bounded nonspanning auto tracks, preferred sizes and proven native
leaf text lines provide contributions, and definite leftover space is
stretched equally in an eligible axis. Fixed-track intrinsic container
width uses the actual explicit and occupied implicit columns. A child
percentage in a fixed area uses the resolved grid area rather than the
page width. Plain fixed Grid template shorthand and the historical gap
aliases participate in normal cascade priority.

Auto-fit, named areas/lines, subgrid and Grid Lanes, pre-explicit track
growth, unresolved auto/flexible track interactions, intrinsic spanning
distribution, nonintegral geometry and general nested Grid are not
claimed. Unsupported shapes still refuse instead of falling back to
normal block layout.

`verify-grid.py` is the standalone authored full-frame pixel and Chromium
rectangle check. In the exact WPT census, each engine independently loads
the unchanged test and reference. A positive result means both satisfy
their exact upstream pixel relationship; it is not a claim that
independent document fonts match cross-engine pixels. The 13,046-case
catalog is regenerated with the pinned earlier census before selecting
the Grid family; only its exact original new unique IDs count. An
admission or refusal never enters the numerator.

Verified in this source build: 1,055 exact uncredited Grid cases audited,
9 dual-engine reftest relations verified, 16 authored full RGB comparisons,
6 authored refusal controls, 205 intake unit tests, 62 layout unit tests,
and 2,067 earlier render/refusal captures byte-identical to v86.

Reproduce the pinned discovery cohort, with the regular-only plain text
profile already used by the prior census:
```sh
python3 zig-browser-compliance-v5/standards/goal-css65/static-census.py \
  --workspace /path/to/pinned/workspace --catalog /path/to/static65.json \
  --native /path/to/renderer --prior ../goal-css86/release-css-all-v86.json \
  --include-plain --font-plain-regular-only --prefix css/css-grid/ \
  --output exact-grid.json.gz
```
The exact Grid roster can be replayed with `--ids-file exact-new-ids.txt`.
