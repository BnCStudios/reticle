# Checkpoint 84: built-in calls, byte input, and nested CSS

Baseline is exact private Git checkpoint 83, `b23d5d97e3a34266351cbd758a16423d65125813`. All production paths remain pure Zig. The benchmark inputs, Chromium reference and denominator pins are unchanged where the scopes already existed.

| Pinned scope | Verified / inventory | Percentage | Increment |
|---|---:|---:|---|
| Test262 standalone originals | 7,773 / 53,832 | 14.44% | +413, all required modes |
| CSS WPT variants | 2,541 / 40,514 | 6.27% | +17 original variants |
| HTML tree-construction records | 1,950 / 1,973 | 98.83% | Unchanged |

These metrics are cumulative verified counts, not complete browser compliance or a rescore of every historical gate.

- [ECMAScript](../zig-browser-compliance-v5/standards/goal-js84/README.md): first-class native Math, Array, Number and Boolean descriptors, callable metadata and actual generic Array receiver conversion. Verified 826 exact required new modes against Chromium. All 14,585 previous raw modes were unchanged, including two older Math budget cases uncovered in retention.
- [HTML byte ingestion](../zig-browser-compliance-v5/standards/goal-html84/README.md): a pure Zig oracle CLI decodes real byte sources, BOMs, labels and supported HTML encoding hints before parsing; not yet the styled renderer's HTTP input path. Verified 7,609/7,613 observations in 15 pinned Encoding profiles and 11/11 exact original HTML byte-to-DOM comparisons. Four excluded observations are expressly documented; 10,277 earlier CLI invocations unchanged. This is not native layout or added tree-ledger credit.
- [Nested query guards](../zig-browser-compliance-v5/standards/move37-nested-v84/README.md): preserves ordered, independently evaluated CSS container guards through native fixed-frame compilation. All 13 new authored full RGB and action geometries match pinned Chromium; the previously refused exact media-inside-container control now also matches. This does not cover named/multiple hosts, dynamic restyling, or live pages.
- [Static CSS sweep](../zig-browser-compliance-v5/standards/static-reftest-census-v84/README.md): ran all 11,350 previously uncredited rows in the same bounded leaf catalog on the rebuilt v83 baseline. A raw visual relation without evidence of all required resources did not receive credit.

## Rendering and archived pages

- [Dashboard CSS and route proof](../zig-browser-compliance-v5/standards/dashboard-policy-v84/README.md): real checked-state metadata, pointer-events, bounded vertical alignment, marker-free lists and scoped inline-flex. Thirteen original authored comparison frames match full Chromium RGB and fourteen negative controls retain refusal behavior.
- [The unchanged archive gate](../zig-browser-compliance-v5/standards/site-gate-v84/README.md) used final renderer SHA-256 `eebeabb92406f207cdcf6afad00e7546e07e3786fe73bae348a485ce179496c5`. On https://getbootstrap.com/docs/5.3/examples/dashboard/ the exact linked desktop replay moved from rule 509 to 589; the separate 390px reference moved from 318 to 382. Neither emitted a native frame. The remaining grouped button selector genuinely responds to hover and press in Chromium; unsupported interaction must not be hidden by a broad static skip. All ten original top-level captures have unchanged outcomes. Restored https://threejs.org/examples/webgl_geometry_cube.html still matches the historical black scripts-off background, not WebGL.
- [CSSOM](../zig-browser-compliance-v5/standards/goal-css84/CSSOM_V84.md): 17 fully verified implementation gains, covering 361 original assertions, including generated CSS content, font and list shorthands, text overflow, relative alpha and indexed environment fallback. No new static CSS reftest score.
- [Integrated verification](verification-v84.json): 198 native CSS intake tests, 39 loopback tests, 2 diagnostic and 2 XHTML tests, unchanged 2,067 pinned default-profile outcomes, fresh Chromium replay of all 17 exact CSSOM variants, plus independent exact final-source oracle checks for all 15 Encoding profiles and 11 HTML inputs.
