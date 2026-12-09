# Physical block aspect ratio

This is real style-to-layout support for authored CSS `aspect-ratio` in the
bounded normal-flow, non-replaced block profile. Supported ratios are
nonnegative exact decimal pairs (up to six fractional decimal digits within
the parser's bounded range), with optional `auto` before or after the pair;
a missing denominator is one, and a degenerate ratio behaves as auto.

The ratio determines auto height from used width, including definite percent
width or ordinary normal block fill when neither height nor a height clamp is
definite. A plain ratio uses the authored box-sizing basis; `auto <ratio>`
uses the content box even with border-box sizing. Width constraints transfer on
the preferred ratio, then vertical max/min bounds are applied, with min
winning conflicts. A fitted block's real content can raise automatic block
minimum; explicit smaller minimum or bounds requiring overflow are not
approximated. If enlarging a block could invalidate measured descendant
percentage heights, the snapshot refuses. The ratio alone does not overwrite
both definite dimensions. No changes to paint or interaction geometry APIs
are required: the existing compositor consumes the resolved common box.

Intentionally unsupported: nonintegral unclamped preferred height, reverse
height-to-auto-width transfer, positioned/inline/replaced/flex/grid ratios,
writing modes, page root/body ratios, overflow that needs independent clipping
or scrolling, arbitrary CSS number expressions, and percentage dependency
cycles. See [CSS Sizing 4 §§4.1–4.4](https://www.w3.org/TR/css-sizing-4/#aspect-ratio).

`aspect-ratio.patch` applies with `patch -p1 -F0` to the exact v54 source.
The exact WPT proof consumes the v54 original-static adapter, current
40,514-variant ledger, registered Noto regular and bold fonts, and the pinned
normal-sandbox Chromium oracle. Authored squares, asymmetric insets, clamps,
a real nested automatic minimum and a following sibling prove geometry, but
never enter the official numerator. Source files for all original tests and
references remain byte-for-byte identical to pinned upstream blobs, and each
endpoint keeps its original MIME. Earlier provenance is instructional only;
replay original IDs through the exact merged runtime before credit.

Standalone result: 183 enrolled originals, 161 unsupported at native
preflight, and all 22 compared originals passed the upstream relation in
both engines. All 22 are new native behavior against reconstructed v54 and
outside its verified ledger. Fifteen authored whole-frame controls matched
both engines, five atomic refusal controls held, and ReleaseSafe suites
passed 132 cascade, 37 layout and 109 intake tests. This is not the final
checkpoint total.
