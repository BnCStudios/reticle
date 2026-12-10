# Grid wave 2: real content alignment and visible leaf overflow

The grid kernel first resolves real tracks and authored gutters, then adds a
checked alignment offset to each track's position. End, center, between,
around and evenly influence both item placement and the area of a spanning
item; the individual sizes remain intact. The same completed inline tracks
measure auto row text. Distributed overflow follows safe start; unsafe
negative alignments and unrepresentable geometry still refuse.

Visible overflow is separately proved, on the ordinary static Grid route,
for independent empty fixed-size noninteractive paint leaves with no
transforms, opacity groups, clipping, or special stacking. Their area
placement, border boxes, viewport paint order and overflow extent survive
without stretching the grid container's in-flow height or moving its next
sibling. General overflow clipping, Grid stacking and negative signed
positions are still out of scope.

An exhaustive scan of the original 1,055 uncredited closed Grid inputs
found 21 dual-engine equality relationships and 1,034 native refusals.
All nine first-wave Grid IDs are included; the 12 additions are listed in
`second-wave-ids.txt`. Both engines satisfy each unchanged upstream
reftest relationship independently. This does not say the separate
entire-document screenshots use identical font rasterization.

The final release binary tightens the visible-overflow proof for the
zero-leaf case and repeats the entire 21-ID roster. `verify-wave2.py`
runs the actual CLI on the authored comparison set and independently
checks geometry and full raster equality with pinned Chromium.

Use the pinned earlier CSS census with `--include-plain
--font-plain-regular-only --ids-file all-grid-ids.txt` to replay the 21
exact originals against the same v86 score ledger. No runtime
dependencies are introduced.
