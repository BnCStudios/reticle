# Zig browser checkpoint 31: generated CSS boxes

The scoped native cascade now distinguishes ordinary selectors from terminal `::before` and `::after` selectors, including legacy single-colon forms. A generated box borrows its originating element's inherited state, but does not become a DOM node or an agent action. Empty string content is active, unlike `none` or `normal`; a computed `display:none` suppresses paint. Spec: https://www.w3.org/TR/css-pseudo-4/#generated-content.

## Verified features
- In the opt-in `--fixture-block-flow` profile, empty generated blocks with explicit integral dimensions and opaque backgrounds paint before and after real children of transparent structural elements. The profile removes the prototype's artificial padding, outer inset, and gap. The three tested before/after/both cases match the Chromium generated-box rectangles and the real button's action rectangle. Adjacent generated blocks are not independently actionable. Seven other dormant/normal controls match; three unsupported active cases fail atomically.
- The test-only point-border probe uses pure Zig geometry and Burin's shard primitive. Eight Chromium differential controls cover the four directions, an asymmetric border, four solid sides, transparent sides, and a degenerate shape. Solid interiors agreed; differences at antialiased edges are retained. This is not an inline CSS caret, font baseline or dynamic hit-testing implementation.
- Twenty-three deprecated system-color aliases resolve to the CSS Color 4 targets. Tested 62 foreground/background palette observations across two Chromium preference settings. Exact WPT reftest outcomes are reported separately, not inferred from the palette. Mapping: https://www.w3.org/TR/css-color-4/#deprecated-system-colors.

## Frozen Bootstrap Dashboard
The actual three-resource loopback replay clears normalized rule 3, the universal `*,::after,::before` box-sizing reset. It refuses rule 4 with an unsupported property, both with and without reduced motion. The next source rule with the default preference sets `scroll-behavior:smooth`; with reduction enabled that group is omitted and the body typography block comes next. No native Dashboard screenshot. Measured Chromium control variants confirm removing the generated carets changes visible layout; no basis to skip them. Inline formatting, per-side CSS border ingest, fractional alignment, actual caret action coverage, body typography, and the remaining CSS are still required.

## Run the test gates

```sh
# In zig-browser-styled-runtime-v3:
zig build -Dcpu=baseline -Doptimize=ReleaseSafe
zig build border-probe -Dcpu=baseline -Doptimize=ReleaseSafe

# In zig-browser-test-profile-v8:
zig build test-generated-css test-point-border \
  -Dchromium=/path/to/pinned/chrome-headless-shell \
  -Dstyled-candidate=/path/to/zig-styled-browser \
  -Ddashboard-capture=/path/to/the/three/frozen/assets \
  -Dpoint-border-probe=/path/to/zig-point-border-probe \
  -Dsvg-rasterizer=/usr/bin/inkscape
```

See `zig-browser-compliance-v5/standards/generated-v31/` for offline evidence and reproducibility information. Test-only Chromium, Python and SVG rasterizer are not production dependencies.

The official frozen alias cohort is **23/23** paired in the named block-flow profile, and **0/23** in the unchanged default snapshot layout (all 23 pass Chromium). The default introduces per-box padding and gaps between the test's two adjacent rectangles while the reference uses one rectangle. Report both, not a blanket claim of parity. The alias gate can be reproduced with `test-system-color-aliases` and the same pinned WPT source, git tree and sealed inventory already used by this profile.

Next, distinguish root viewport scroll policy from a body's or a nested container's policy. Compare programmatic/default navigation, explicit instant override, manual/direct offset, a second request superseding an in-flight scroll, and reduction on/off. CSS Overflow defines the root/body distinction; CSSOM View defines the scroll operation lifecycle. Capture snapshots at an explicit offset independently of animation. Use a controlled monotonic clock for deterministic native assertions and report Chromium timing rather than hard-coding its duration. Sources: https://www.w3.org/TR/css-overflow-3/#smooth-scrolling and https://drafts.csswg.org/cssom-view/#perform-a-scroll.
