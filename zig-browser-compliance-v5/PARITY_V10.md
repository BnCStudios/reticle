# Zig headless browser | Parity checkpoint 10

This is a private source and evidence bundle. Production HTML, CSS, and
JavaScript changes are pure Zig; no production dependencies were added.
Chromium 158.0.8127.107 is the browser comparison target, not Node.

| Lane | Previous engine on the same inputs | Current engine |
| --- | ---: | ---: |
| Upstream WPT HTML tree projection | 94/110 | **110/110** |
| Pinned Test262 ECMAScript slice | 19/41 | **40/41** |
| Chromium flat CSS sizing (new cases) | 0/15 | **15/15** |
| Chromium geometry regression slice | 19/24 | **20/24** |
| Earlier Chromium parity and attribute cases | 250/250 | **250/250** |
| Separate HTML holdout | 40/40 | **40/40** |

- **HTML:** Reparent malformed overlapping formatting elements using the
  bounded [WHATWG adoption agency rules](https://html.spec.whatwg.org/multipage/parsing.html#adoption-agency-algorithm),
  including active formatting limits, and apply table insertion and
  foster-parenting context rules. These are improvements to the browser-shaped
  DOM parser, not a migration of the renderer or scripted runtime. The exact
  [WPT fixture directory](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/html/syntax/parsing/resources)
  is pinned. One of 111 source fixtures is intentionally out of scope;
  no enrolled case was skipped.
- **CSS:** Resolve percentage preferred widths and clamp widths with
  `min-width` / `max-width` in the bounded flat layout path. A loopback test
  confirms Burin paint and the agent's control box agree. Fractional widths,
  nested layout, intrinsic sizing and several other properties are still
  outside scope. See [CSS Sizing Level 3](https://www.w3.org/TR/css-sizing-3/).
- **JavaScript:** Distinguish unbound `typeof` from access before initialization;
  support `void` and correctly round binary, octal and hexadecimal Number
  literals. Chromium agreed on 30 targeted comparisons and 192 additional
  exact binary64 comparisons. The one pinned [Test262](https://github.com/tc39/test262)
  gap needs function expressions in the assertion callback; this is not a
  claim of broad ECMAScript or Web API conformance.
- **Regression gate:** Each extended-slice fixture has a fixed identity and
  locked status. An improved case cannot compensate for a previously
  passing case regressing, disappearing, or becoming unsupported.
  Known gaps are reported as incomplete, not counted as passed.

## Reproduce

Use Zig 0.17.1, pinned Chromium, and Python 3 with Pillow plus Inkscape
for the test-only WPT pixel comparison. Reuse the approved Zig cache for
already pinned browser integration dependencies.

    cd zig-browser-test-profile-v8
    zig build test-extended -Dchromium=/path/to/chrome-headless-shell -Dsvg-rasterizer=/usr/bin/inkscape

Ordinary mode returns success without regressions but reports known gaps.
Add `-Dstrict=true` to fail on those gaps too. A separate `test-wpt-tree`
runs the 110 enrolled projected cases directly. These are custom adapters
using exact upstream data, not full official suite runs. Counts overlap
in scope and must not be combined into a browser-wide parity percentage.

The next high-leverage design decision is making the browser-shaped tree
the source of truth for rendering and scripting without losing stable
node identity and source spans. Until then, a green DOM snapshot is not
evidence that the rendered or interactive page uses that tree.
