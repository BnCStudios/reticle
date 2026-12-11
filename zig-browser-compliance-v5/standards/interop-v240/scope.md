# Native computed track-list values on non-grid nodes

Ordinary non-grid elements now serialize the computed value of
grid-template-columns and grid-template-rows through the existing pure
Zig track parser with the declaring node's actual font. Named boundaries,
repeat structure, percentage symbolism and minimum/maximum track types
survive serialization. Independent opposite-axis writes do not affect
the queried value; grid-template/grid shorthands and real-grid used
layout are explicitly held until they can be verified with actual
layout provenance.

Pinned Chromium agrees with native for all 56 assertions on the two
untouched non-grid computed WPT originals. All 106 related original
active-grid assertions remain uncredited, with actual layout held.
Nine independent controls match, four expected refusal controls hold.
360 previous gap-rule and 336 previous border-color native cases stayed
byte-identical. ReleaseSafe CSSOM tests 108/108.
Candidate pinned total: 2,989/40,514 (7.38%).

## Scoped pixelated sampling

A bounded typed CSS background geometry and opaque interior nearest sample
can consume a separately resolved, device-snapped tile. It holds partial
edge coverage, foreign/mismatched image dimensions, unsupported device
steps, and non-opaque samples. It does not itself snap layout coordinates,
enroll an image source, infer clipping, authorize draw order, or select a
default CSS filter. Nothing enables this route in the existing full page.

Pinned Chromium headless compares 22,608 sampled RGB pixels using
separate authored source PNGs and explicit image-rendering: pixelated at
DPR1, across cover/percent and light/dark cases. All native pixels match
the independent samples; exact default filtering still differs and
remains held. No historical deployed file or first-frame claim.

To reproduce, run verify-pixelated.py with the test Chromium binary and
separately pinned official source PNGs from interop-v236, producing four
temporary RGB oracle files (check their hashes using pixelated-output-pins.json).
Place them and both original PNGs next to pixelated-test.zig in scratch;
copy indexed_png.zig, background_geometry.zig and background_pixelated.zig
from the source directory into the same scratch; run Zig ReleaseSafe tests.
No upstream PNG or reference pixels are redistributed in this release.
