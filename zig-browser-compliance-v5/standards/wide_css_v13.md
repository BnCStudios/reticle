# CSS checkpoint 13: first measured broad-shard improvement

Uses unchanged [WPT](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32), Chromium Headless Shell 158.0.8127.107, normal sandbox, and the exact same shard selection and reftest scoring as checkpoint 12. No production runtime dependencies were added.

- The bounded author CSS cascade accepts the color-only background shorthand (including the existing cascade importance and inheritance behavior); it rejects other background forms.
- Nested declaration-only [CSS @supports rules](https://drafts.csswg.org/css-conditional-3/#at-supports) evaluate against actual supported declarations. Each level admits a single logical operator, or unary negation, with nested parenthesized conditions. Unsupported non-declaration queries are explicitly rejected. This is not complete CSS conditional syntax or custom-property support.
- Signed horizontal margins can offset boxes in the flat compositor, with nonnegative, viewport-contained final geometry. Negative vertical margins, margin collapsing and unsupported horizontal overflow remain outside the implementation.

## Outcomes

**Full unchanged 157-fixture native replay**, independently scored against the sealed checkpoint 12 Chromium results: 157 unsupported → **1 expected relationship, 2 native raster mismatches and 154 unsupported**. The passing exact upstream pair `css/css-conditional/at-supports-018.html` was also rerun freshly in both engines: each had zero test/reference pixel differences, not the same cross-engine screenshot. Native output contains a visible green rectangle on both sides, not a uniform or blank raster. The two newly measured mismatches are `variable-supports-09` and `variable-supports-60`, where the browser recognizes supported variable declarations. They remain gaps.

**Unchanged 24 CSS geometry cases**, rerun freshly with both Zig and Chromium: **20 → 21 matches**, zero regressions and none unrun. CSS-G010's `margin-left:-3px` produces x=5 for an 8px origin, with the same 128px painted width as Chromium. The three remaining cases are fractional widths/heights and two comparisons where the native compositor's fixed 6px gap intentionally differs from Chromium's ordinary block spacing.

Artifacts:
- `wide_css_condition_v13.json`: exact fresh paired reftest evidence.
- `wide_css_native_retest_v13.py` and `wide_css_native_retest_v13.json`: verify the prior report's SHA-256, reread exact Git-verified safe test/ref sides and rerasterize all 157 native cases; report explicitly labels cached Chromium evidence.
- `../chromium-css-geometry-v13.json`: exact paired geometry observations.

CSS intake ReleaseSafe audit (including aarch64 freestanding), the independent cascade audit and the composed styled CLI audit check the updated production paths. The styled CLI isolation build uses checkpoint 12 plus exactly the CSS source changes, so concurrent HTML/JS work does not silently enter the CSS comparison.

The **fresh complete shard 0/32 replay** is `wide_css_report_v13.json`.
All 157 test/reference paths, Git blob IDs, operators and Chromium result
records (including all available raster hashes) exactly reproduced the
checkpoint 12 references; native records matched the independent native
replay byte-for-byte per case. Chromium: 117 matching reference
relationships, 37 constrained-harness differences, 3 inconclusive, no
capture errors. Native: 1 pass, 2 mismatches, 154 unsupported, no
infrastructure errors. The 4,559 other eligible pairs remain unrun;
21,837 further reftest variants outside this adapter remain unmeasured.
