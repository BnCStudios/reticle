# Checkpoint 23: computed font-relative layout and SVG parsing

The pure-Zig cascade now computes the font-size winner before resolving
font-relative dimensions. The three independent bases are:
* Ordinary `em` resolves from the element's computed font size.
* `em` or a percentage on `font-size` uses the parent; ordinary `rem`
  uses the root. The root's own `font-size: …rem` uses the initial font.
* Relative viewport media thresholds continue to use the initial font,
  even when the author sizes the root differently.

Length values retain their units until the winning declarations compute.
The inherited value is absolute, including for explicit geometry
inheritance. CSS variables, importance, signed horizontal margins and
the supported box edges pass through the same computation. CSS Values
[font-relative lengths](https://www.w3.org/TR/css-values-4/#font-relative-lengths)
and [CSS Fonts](https://www.w3.org/TR/css-fonts-4/#font-size-prop) define
the relevant semantics. Empty ordinary boxes no longer manufacture a text
line; small boxes now paint even when narrower or shorter than a glyph.

A 58-case paint differential went from **0 to 58 matches** against pinned
Chromium (all 58 explicitly rejected by v22). Three cases project static
declarations from Git-verified WPT fixtures, not complete upstream tests.
The comparator gives Chromium the same page inset and disables
parent/child margin collapsing for the projected normal flow; the
bounded layout does not claim that feature. It separately checks three
fail-closed gaps: true subpixel geometry, overflow of the layout profile,
and visible text with unsupported authored font metrics. A stable JS
interaction verifies the panel's box and paint update in a new revision
while the surviving button retains its action identity.

The source-backed DOM parser now handles SVG self-closing children rather
than leaving them on the stack. It distinguishes a terminal slash in an
unquoted attribute from an actual self-closing marker, and it keeps HTML
children of `foreignObject`, `desc`, and `title` in the HTML path, in line
with the [HTML foreign-content rules](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inforeign).
Ten authored tree-structure comparisons matched Chromium; three
intentional strict-source subset exclusions remain explicit.
This does not implement SVG paint or expose namespace metadata in the
strict parser. The renderer rejects visible SVG instead of silently
dropping it. No new production dependency.

## Ten-site acceptance gate

The same ten exact archived top-level responses were rerun at 1280×800.
Four previously stopped at `UnsupportedEndTag`: Mozilla, MDN,
OpenStreetMap and web.dev. Each had a self-closing SVG child left on
the strict parser stack. All ten desktop attempts now stop at
`UnsupportedExternalStylesheet`. The other six are React, GitHub,
Tailwind CSS, Bootstrap Dashboard, the Three.js WebGL demo and Vercel.
There were zero successful desktop or scripted renders, and no candidate
pictures. The scripted diagnostics still have their independent smaller
node budget and explicit ID checks. This was an offline replay, not a
fresh crawl or a visual comparison: no external resources were fetched,
and the original Chromium screenshots are not new Zig output.

The most direct next gate for this corpus is bounded, sealed offline
replay of the actual linked CSS. That would let both engines see the
same stylesheets without granting Zig general network access. It would
not solve later SVG paint, CSS cascade or JS gaps by itself. The archived
Bootstrap Dashboard is a good first gate: two unique, same-origin linked
stylesheets, both without query strings, and not a WebGL demo.

## Reproduce

From the test profile directory:

    zig build test-font-lengths -Dchromium=/path/to/pinned/chrome-headless-shell \
      -Dwpt-git=/path/to/pinned/wpt-git -Dwpt-source=/path/to/pinned/wpt-source \
      -Dstyled-baseline=/path/to/v22/zig-styled-browser \
      -Dstyled-candidate=/path/to/v23/zig-styled-browser

The site and suite reports distinguish pinned Chromium evidence, native
execution, and unsupported/excluded inputs. No complete HTML, CSS or
JavaScript compliance or Chromium parity is claimed.

## Full native static-adapter census

Executed all **4,716** exact, script-free pairs admitted by the sealed CSS
adapter against the final Zig binary. Chromium had prior or freshly
recorded attempts on **3,258**, including six newly run whole shards
(16–21, 860 pairs). Another 1,458 did not have a Chromium attempt and
one recorded Chromium attempt timed out. That is not full WPT coverage.
There were **99 verified paired matches**, no loss of a previously
paired pass, and **23 native differences** where Chromium met the WPT
relationship. Overall native outcomes, including cases without a Chromium
attempt: 133 passed their within-engine relationship, 38 differed,
3 were inconclusive and 4,542 were explicitly unsupported. The largest
native barriers were unsupported properties (2,721 cases) and unsupported
values (1,328); one case can have multiple errors across its two sides.

The separate frozen upstream regression gate retained **1,107/1,109**
document-tree matches and **399/399** gated Test262 matches, with no
loss of earlier passes. Neither adapter covers every target feature.
The detailed data and exact reference-shard provenance are in
`zig-browser-compliance-v5/standards/css-sealed-replay-v23.json`.
