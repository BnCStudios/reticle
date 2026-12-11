# Resolved native track CSSOM on genuine empty fixed-axis grids

Normal CSSOM retains a computed-but-unused track list for a non-grid.
For an explicitly childless grid with an actual definite sourced axis,
native layout repeat expansion and track measurement now drive the
resolved CSSOM result. Authored line boundaries survive fixed and auto
repeats and merge in order. Empty auto-fit retains zero-size CSSOM slots,
while paint continues using its original compact geometry path. The
CSSOM 1px term is the repeat-count floor, never a guessed axis size.
Typed integer calc() repeat counts resolve against the declaring
element's actual font context and preserve specified syntax elsewhere.

Pinned Chromium 158.0.8127.107 and the Zig probe agree on all 49
assertions and stable roundtrips across the two untouched active-empty
grid WPT originals. Both earlier non-grid originals repeat 56/56;
the 57 active with-content assertions remain explicitly held.
Nine independent authored controls match, four expected refusals hold.
All 696 previous sampled gap and border outputs are byte-identical.
ReleaseSafe CSSOM 109/109. No child intrinsic sizing, complete Grid
layout, or first-frame claim. Candidate CSS: 2,991/40,514 (7.38%).

## Sealed linked CSS for the bounded event runtime

The new opt-in loopback profile requires exact raw HTML and one exact
same-origin stylesheet pin. The Page retains one sealed stylesheet authority
through all activation candidates, which cannot make further requests
or replace that authority. Existing script-only, stable, static-capture
and navigation modes keep their original argument and fetch paths.
There is no startup JavaScript, external handler, module, import
map, CSS import transport, or WebGL admission. Refusals emit no frame.

CLI: `PORT --document-path PATH --captured-scripted HTTPS_ORIGIN HTML_SHA AUTHORED_CSS_HREF CSS_SHA [--activate REVISION ID]...`.
The authored loopback fixture proves pre-action and post-action style
paint, exactly one stylesheet fetch across activation, and zero output
on bad action, bad document or sheet digest, unrelated origin and startup
module. Running the unchanged Three.js archive reaches the closed startup
boundary after its one exact stylesheet is fetched and independently
authenticated. It does not run the module or produce a frame. The
original scripts-off frame count remains 1/10 and replay retention 2,067.

## Narrow device-space opaque Q4 interpolation

A bounded independent Zig sampling primitive takes a device
tile and actual raster span start, not a CSS layout rect. It uses its
verified scanline phase and holds edge-clamp and partial-alpha scope.
Three distinct authored high-contrast controls match all 16,875
Chromium samples. It is not wired into page rendering and does not
authorize a universal default filter, source-cropped cover, rounded
edge or page claims. Reference behavior informed by the pinned
[Chromium dependency manifest](https://github.com/chromium/chromium/blob/158.0.8127.107/DEPS)
and [its Skia coordinate mapping](https://github.com/google/skia/blob/398bc27b7debbe2a494698fd090be72a86f4eaa2/src/core/SkBitmapProcState_matrixProcs.cpp).
