# v249: stateful HTML decoding, Grid placement, and JavaScript arguments

The complete-input HTML decoder now accepts EUC-KR and ISO-2022-JP without
a production dependency. EUC-KR uses the pinned WHATWG index; ISO-2022-JP
shares the existing JIS table and keeps real ASCII, Roman, Katakana,
paired graphic and escape states. It follows the current standard's
restore-to-queue behavior on malformed designations. The offline corpus has
526,369 input vectors. Chromium matches all fatal outcomes and 525,843
replacement outputs; all 526 replacement differences separately match the
unchanged pinned WPT reference decoder helper. These are explicit spec
differences, not passed Chromium results. No web API or glyph paint claim.

To reproduce, generate `legacy-vectors.bin` with
`capture-legacy-reference.py CHROMIUM OUT`. Copy `legacy-byte-oracle.zig`
into a disposable copy of the native HTML source directory and run
`zig test -O ReleaseSafe legacy-byte-oracle.zig` from a directory
containing that binary witness. Verify the reported differences against
the unchanged official WPT source using `verify-iso-designations.py`.
The four loopback HTTP provenance/control pairs exercise the production
renderer with `legacy-http-replay.py`.

Grid computed CSSOM now uses the existing placement engine for definite
two-axis numeric placement, implicit tracks, and occupancy-aware auto-fit.
Four unchanged WPT files pass 77 assertions. The prior 162 Grid and 696
border/gap assertions retain their results. Native SVG intake preserves
scoped real fractional vertical SVG placement before projection: four
authored controls hit the pinned Chromium geometry while integral and
non-SVG guards still pass. No new mask or viewport clip admission.

The engine lazily materializes ordinary unmapped `arguments` objects
with actual properties, identity, descriptors, and iterator. Thirty-five
untouched Test262 originals newly pass; pinned existing diagnostic output
stays unchanged. Parameter aliasing remains held. JS also has one separately
reported spec-versus-Chromium callee assignment difference, not parity credit.

The instrumented Tailwind archive uses the measured 864px container,
six true 28px badge intrinsics, and live Grid tracks to match all 18
Chromium horizontal positions and widths. Code header style and actual
block height/paint remain unbound. No new native site frame is claimed.
