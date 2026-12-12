# Native card contours: isolated Chrome comparison

No production entry imports this experiment. No HTML, CSS, site, or standards
credit. Specifically, this does **not** render the original React page. This
is a bridge between an independent rounded-corner scanner and the existing
runtime's rectangular blur, not an implementation of the browser paint order.

## Reproduce from the checkout root

Use Zig 0.17.1. The test compares SHA-256 of **entire** row-major 760 × 480
RGB or A8 apertures, not cropped corners or sampled pixels. Regenerating the
comparison file separately needs Pillow, Playwright, and the normal-sandbox
pinned Chrome for Testing Headless Shell 158.0.8127.107. It runs offline,
scripts off, DPR 1. Keep stdout separate from the checked-in digest file.

    d=zig-browser-compliance-v5/standards/native-card-contours
    zig test -O ReleaseSafe -fstrip -fno-llvm -fno-lld --dep exterior_shadow -Mroot="$d/test.zig" -Mexterior_shadow=zig-browser-styled-runtime-v3/src/exterior_shadow.zig
    python3 "$d/reference.py" "$CHROMIUM" > "$TMPDIR/native-card-fresh.sha256"
    diff -u "$d/chrome.sha256" "$TMPDIR/native-card-fresh.sha256"

9 independent mask readbacks plus 14 composite readbacks match. The card
is at (40,64.265625), size 610 × 363, radius 16. Test code supplies the
already snapped geometry, not a general conversion from fractional layout.
RGB controls exercise two painted bands over a flat background, opaque white
or transparent foreground, both shadow orders, each shadow alone, and neither.
Alpha controls omit the bands/paper and exercise both orders and single shadows.
Alpha alone cannot distinguish the two orders here; the RGB apertures do differ.

The scanner keeps the weighted control in source space until normalization,
uses a Q16 inward triangle for wide wedges, and prevents derivative skipping at
the terminal curve. A rounded zero-blur spread and a rectangular blurred caster
intersect their respective clip-outs before tint. The seam inset is explicit
for this opaque control only. All masks, prior colors and output are calculated
in Zig; Chrome data are only expected digests, never inputs to the calculation.
The scanner preflights before changing the supplied aperture, with at most
512 spans per side (50 KiB total edge storage). The composite test allocates
three A8 planes and one RGB plane (2,188,800 bytes).

The 2048px aperture and 96px radius bounds are resource limits, not claims
of accuracy. No production threshold was selected. Unscored adverse probes:
white fills at (40,64), height 37, radius 16 and widths 32, 33, 34, 64, 65
still differ in 24 alpha bytes each (maximum 1). An independent width sweep
also shows the operation order on tile-local coordinates can change a Q8
cell at a joint. Do not enable the host paint, exclusion or general rounded
paths from this fixture. The renderer must establish surface ownership,
tile/clip origins, dispatch and source-bound paint order independently.

Algorithm context at Skia 398bc27b7debbe2a494698fd090be72a86f4eaa2:
[conic weights](https://github.com/google/skia/blob/398bc27b7debbe2a494698fd090be72a86f4eaa2/src/core/SkGeometry.cpp#L1302-L1358),
[edge steps](https://github.com/google/skia/blob/398bc27b7debbe2a494698fd090be72a86f4eaa2/src/core/SkAnalyticEdge.cpp#L421-L480),
[wide wedges](https://github.com/google/skia/blob/398bc27b7debbe2a494698fd090be72a86f4eaa2/src/core/SkScan_AAAPath.cpp#L573-L624)
and [terminal conditions](https://github.com/google/skia/blob/398bc27b7debbe2a494698fd090be72a86f4eaa2/src/core/SkScan_AAAPath.cpp#L976-L1000).
This is a behavioral comparison, not instrumentation of the pinned shell.
