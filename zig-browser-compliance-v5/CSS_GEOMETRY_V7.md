# Chromium paired CSS box observations

This lane adds 24 unique controls-only scenarios beyond the 100 CSS-R
selector visibility fixtures. It does not replace CSS-R and does not claim
paint, font, color-space, or generic layout conformance.

With the native ReleaseSafe CSS intake and a pinned local Chromium:

    python3 -B -m unittest test_chromium_css_geometry
    python3 -B chromium_css_geometry.py --chromium "$bin" --expected-version 158.0.8127.107 --zig ../zig-browser-css-intake/zig-out/bin/zig-css-intake --output css-geometry.json

The actual browser sees each authored fixture in a 640×480 iframe. The
report contains the exact native and browser inputs, including browser
reset, measured viewport, all computed display values and element
rectangles, plus the native ordered visible-control projection. The
same authored CSS and markup reach both engines. The compositor lane
uses a flex-column browser reset to make the project's declared
8px outer inset, 4px default padding, 16px line height and 6px gap
explicit. The ordinary-block cases intentionally do not apply that gap.
Neither mode adjusts measured coordinates after the fact. Unsupported Zig
values are differences when Chromium produced an observation. Missing or
invalid browser evidence is not_run, not fail/pass; other oracles never
substitute. Colors use equivalent RGB channel tuples; a zero-width border
does not enter the comparison, but its raw browser color is preserved.

Initial actual run: 18 match, 6 differences, none unrun. The measured
differences include signed margins, fractional pixels, percentage widths,
the default-padding longhand interaction, and two ordinary-flow cases
where Zig retains its compositor's 6px gap. These are fixture-level
measurements of visible control boxes, not proof of pixel parity.

The bounded per-side compositor padding fix closes CSS-G022: same x/y/width
(8, 8, 624), native height 16 becomes 24 and matches Chromium under the
disclosed compositor reset. Authored zero is still an override. The old
report is archived alongside the new; the new 19 match / 5 differ / 0
unrun report reproduced byte-for-byte. Remaining cases are the three
unsupported CSS dimensions/margins and both ordinary-flow gap differences.
All 100 original CSS-R Chromium comparisons remained passing after the
fix. Native CSS-C retained 90 passes and 10 documented gaps; all 100
integration tests passed after rebuilding the styled executable.
