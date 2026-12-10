# Pinned real-site replay

The same ten original documents and original Chromium PNGs remain pinned
at 1280×800. The desktop native gate receives only exact archived top-level
bytes, which is not a live-page fidelity comparison. No replacement page,
external script, or substituted sheet is involved.

The two linked Dashboard checks instead serve the identical captured
document and its two exact CSS payloads, in authored order. Script-disabled
Chromium runs offline and reproduces the prior saved 1280×800 and separate
390×800 PNG digests. The narrower replay is a responsive benchmark for
the same archive, not part of an original ten-site mobile capture.

The independent Three.js replay uses a body restored from official
upstream commit 9bf6d406a111e04d3cd7bb0bf772e5f575842420, byte-identical
to the prior historical stylesheet pin. The scripts-off background is
opaque black and must match Chromium at all pixels if a frame is present.
This is not evidence of WebGL or live-page parity.

The exact archived Share/Export controls consume three active Bootstrap
button-group rules. Export has margin-left −1px through a compound
negative selector and overlaps Share's border box by exactly one CSS
pixel. The inside edges are square and outside corners round. The
Chromium-only reference measurements are repeatable at both widths,
without executing the page's code. None of these authored probes count
as new official conformance cases.

Reproduction uses the original ten-site v23 driver, the v82
Dashboard-pair driver, the v84 narrow Dashboard driver, and the v83 exact
recovered Three.js replay. No raw site assets or output images in this
checkpoint.

Pinned navigation measurements confirm actual nav-link computed
transparency and weights at both viewports. A separate authored CSSOM
witness proves the background:0 0 shorthand actively resets all
background subproperties (including any prior gradient), and that a
valid later color declaration still wins. Three zeros are invalid.
Empty var() substitution for font weight at computed-value time
uses the inherited value, not a prior lower-priority declaration.
These are Chromium observations, not claimed native changes or WPT
credit.

The exact Bootstrap close-icon rule references one 16 × 16 SVG path and
a theme-dependent filter. The actual archived button has no box at
1280 px, and is hidden and translated outside the narrow viewport.
Both actual snapshots compute an identity filter. Separate style-only
diagnostics reveal the same control locally, without public script
execution; removing the icon affects 136 pixels. The Bootstrap white
class and dark theme attribute then compute a nonidentity color filter,
changing those same pixels. This is not a native coverage claim or
a replacement render of the archived page.

Stock Chromium computes the standard text-decoration color on the
actual Add a new report link, with an underline and gray glyphs. The
link is inside the desktop viewport and outside the narrow one.
A separate authored control demonstrates that the prefixed spelling
is unsupported in stock Chromium while the standard property can
change underline color without coloring the glyphs.

The next desktop sticky header is real, not an absent selector.
At scroll zero the relative-only diagnostic retains the exact first
pixels in both pinned viewports. A separate 1280 × 500 diagnostic with
the same exact response bodies can scroll to 64 px: sticky stays at
y=0 while the relative diagnostic scrolls out to y=-64. No universal
equivalence or native sticky support is claimed.

## Final integrated result

Renderer SHA-256 ab4e60b457d34d7de0f0e15c02a9911ac9a1baf09e17ae523f366edcefcb91d1
was verified before and after the four checks. The original ten
top-level-only cases are unchanged, ten UnsupportedExternalStylesheet
refusals, zero native content frames. The exact 1280 × 800 linked
Dashboard moves from rule 589 to 1033 (byte 144071, UnsupportedValue),
with 75 → 104 rules admitted and 505 → 920 proved absent. The separate
390 × 800 replay moves 382 → 691 (byte 118880, UnsupportedValue),
69 → 90 admitted and 304 → 592 proved absent. The corresponding
desktop and narrow blockers are the sticky header position and the
responsive offcanvas stylesheet rule. Both return zero frame bytes.
Restored Three.js matches the exact historical scripts-off black pixels;
it is not a meaningful content render. No images are distributed.
