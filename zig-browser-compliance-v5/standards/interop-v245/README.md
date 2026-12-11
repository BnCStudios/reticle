# v245: computed Grid tracks, bounded source-crop sampling, and native constructors

The computed-style profile measures the authored preferred/min/max size of a
single definite empty Grid child, runs the shared native track sizing
kernel, and preserves explicit line names and empty auto-fit tracks.
Two untouched WPT files pass all 57 new assertions. The other four scoped
files retain 105 assertions; 696 older gap/border checks are unchanged.
This does not claim full Grid layout or paint.

The independent Zig RGB sampler accepts an explicit source rectangle
proven by the caller. Exact float32 placement, Q32 device stepping, and Q4
color weights are checked against 22,608 Chromium opaque interior pixels.
This is a detached kernel with no CSS paint caller. It refuses unknown
edges, clamped taps, transparent source, and nonfinite or invalid crops.
The renderer does not use these proofs to admit a page.

To reproduce the detached witness with exact source PNGs, run
`default-oracle.py --chromium SHELL --inputs ASSET_DIR --out ORACLE_DIR/results.json`,
then `verify-oracle.py --style-src STYLE_SRC --assets ASSET_DIR --oracles
ORACLE_DIR --zig ZIG`. Source PNG and raw witness content hashes are
checked before testing and the staged inputs are removed afterwards.
`alpha.py` and `stack.py` produce independent DPR1 clip controls.
`check-clip-order.py CAPTURE_DIR OUT.json` verifies fill, bitmap and inset
order with one shared coverage mask. This is Chromium reference evidence
only; no native partial antialiasing or author-mode admission is inferred.

The JS change implements actual same-realm Object, Array, Map, Set and weak
collection allocation for scoped subclass and Reflect.construct cases,
plus real Array species and Array.of constructors. General non-Array
species and unrelated cross-realm or exotic construction remain held.
Test262: 25 newly passing original IDs and 20 previously working originals
newly verified on both the prior and current builds. All 19,397 prior
raw modes stayed unchanged. The two JS comparison scripts accept local
pinned Chromium and corpus directories and a work directory containing
the two actual harness executables `baseline-harness` and `test262`.

The pinned suite counts are CSS 2,993/40,514 (7.39%), JavaScript
9,826/53,832 (18.25%), and HTML tree 1,956/1,973 (99.14%). Both suite
verification and 1/10 unchanged exact original first frames are narrower
than browser parity. The 2,067 known renderer outcomes remain unchanged.

A separate instrumented renderer replayed the exact Tailwind page with both
pinned stylesheets and four pinned fonts. It confirmed 18 actual computed
child roles in adjacent mode, with 24px and 40px gaps. The independent
component test matches all 18 pinned horizontal origins and widths.
The actual page still refuses with no published bytes: the used width,
whole-page plan capacity, and final paint have not been established
for this branch. The diagnostic is not the release renderer.
