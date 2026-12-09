# Checkpoint 62: CSS, JavaScript, and HTML together

| Frozen reference suite | Verified | Change | Retained |
| --- | ---: | ---: | ---: |
| CSS WPT original variants | 2,408 / 40,514 (5.94%) | +33 | 2,375 / 2,375 |
| JavaScript Test262 standalone files | 6,456 / 53,832 (11.99%) | +1,072 | 5,384 / 5,384 |
| WPT inert HTML tree records | 1,763 / 1,973 (89.36%) | +437 | 1,326 / 1,326 |

Each denominator measures a distinct published scope, not total browser,
JavaScript API, or full HTML conformance. No authored controls, harness self-tests,
refusals, unrun variants, or reference disagreements count as passes.

* **CSS:** Correctly paints a bounded class of opaque predefined colors in SDR,
  keeps scroll reach distinct from normal-flow height for overlapping empty
  siblings, and parses forgiving `:is()` / `:where()` lists without silently
  discarding valid but unsupported syntax. The 33 originals include 32 formerly
  refused and one already admitted and newly measured. These are not HDR claims.
  [CSS conformance ledger](../zig-browser-compliance-v5/standards/goal-css62/release-css-progress.json).
* **JavaScript:** Six URI and Annex B string codecs yield 99 new original passes;
  973 supported originals were newly measured. The latter use stock
  `sta.js`/`assert.js` in pinned Chromium and explicit required-mode native
  assertions. Another 237 authored differential checks are not counted.
  [Test262 ledger](../zig-browser-compliance-v5/standards/goal-js62/release-js-progress.json).
* **HTML:** The HTML start tag `image` now dispatches as void `img`, without
  modifying SVG `image`. Two original parser fixes and 435 previously unmeasured
  matches were verified. This is inert tree projection; do not treat active
  document execution or all DOM behavior as verified.
  [HTML census](../zig-browser-compliance-v5/standards/goal-html62/release-html-census.json).

Pinned reference: Chromium Headless Shell `158.0.8127.107` (SHA-256
`b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`).
WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; Test262
`169bb1606b2fa39589677883e833eb5ebf210cd9`. Integrated renderer SHA-256
`2c9f97faf425c9d495d5ab8af65dafc1b2fd2ed4346c9774fccd00049625dcc5`.
ReleaseSafe: 159 cascade, 135 intake, 57 layout, 158 JavaScript VM, and 47 HTML
tree tests. No new native runtime dependencies.
