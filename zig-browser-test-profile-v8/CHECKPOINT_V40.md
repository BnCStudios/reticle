# Zig browser checkpoint 40: upstream flex wins, accented text, JavaScript functions, and broader HTML parsing

This checkpoint adds engine behavior without changing fixtures. The frozen default CSS, standalone Test262 and primary HTML parser rosters remain separately comparable. Additional test projections do not silently inflate the existing pass counts.

**Upstream CSS and layout.** The named standards-body renderer now handles empty and fixed-height flex containers as real formatting boundaries, definite cross sizes, positive item margins, scoped min/max constraints, and supported spacing such as space-around and space-evenly. It also uses normal paragraph block margins only when the known UA default applies. Author values take precedence; unresolved inherited cases still refuse. This is not full flex shrink, intrinsic sizing, or nested layout. See [CSS Flexbox](https://www.w3.org/TR/css-flexbox-1/) and [CSS box margins](https://www.w3.org/TR/CSS22/box.html#collapsing-margins).

- Untouched WPT **flexbox_margin.html**: native test and reference match, and both native rasters equal the independent pinned Chromium rasters at all 800×600 pixels.
- Untouched WPT **flexbox_justifycontent-stretch.html**: each engine matches its original reference with zero differing pixels. Chromium and Zig's text rasters are different.
- **flex-container-margin.html**: the exact test-side image matches Chromium, but its inline-block reference still refuses. It is not counted as a reftest pass.
- The full 608-case named flex cohort counts renderable test/reference pairs once; unsupported cases remain explicit.

**Linked stylesheets.** In a certified pointer-free first frame, a recognized positive hover branch can be removed from a grouped selector while preserving live branches and their specificity. Nested, negated, unknown, or malformed selector cases are not guessed. Ordinary Chromium hover changes the probe afterward, so the first-frame proof cannot stand in for interactive state. The exact captured Bootstrap Dashboard advances in all five fixed modes. It now stops on the middle vertical-alignment rule for image and SVG elements; the full Dashboard still emits no frame. See [Selectors Level 4](https://www.w3.org/TR/selectors-4/).

**Latin text on actual pages.** Trusted precomposed Latin now travels as whole UTF-8 clusters through layout and paint. Source byte offsets survive; SVG draws the real glyph IDs from registered Regular and Bold fonts. Independent checks compare actual glyph IDs, shared text-box geometry, and raster differences. Unsupported combining forms, bidi controls, and unsupported scripts fail atomically. This is not font fallback, Unicode normalization, kerning, mixed-script shaping, or full Unicode wrapping. See [OpenType character mapping](https://learn.microsoft.com/en-us/typography/opentype/spec/cmap).

**JavaScript named functions.** Direct named calls now use lexical call frames, declaration hoisting, ordered defaults, strict-body and early-error handling, recursion bounds, and returns through loops/switch. No general first-class functions or closure captures are promised. Ten positive exact standalone Test262 files exercise 19 real assertions; 24 exact files exercise parse negatives. The 34 files are disjoint from the 399 frozen cases at the same standalone revision. Twelve original controls are recorded separately.

**HTML raw text.** The tokenizer no longer consumes the rest of the page on the affected escaped-script sequence. Parser phase restoration keeps comments and processing instructions after late head elements outside the head. Zig matches Chromium and upstream on **329/329** admitted raw-text tests: 26 script-data, 286 wider documents, and 17 detached fragments. One pinned case recovered, and 17 original controls pass. The verified parser ID union has been observed at least once on 1,657 of 1,973 cases, up from 1,432. That is an observation count, not compliance. The primary tree gate and previous projections are separately unchanged. No upstream script executes in the detached observer. See [WHATWG script data escaped states](https://html.spec.whatwg.org/multipage/parsing.html#script-data-escaped-state).

No new production dependencies. Existing Sluice/Burin integration and the v39 two-width journey remain covered. Chromium, test-local fonts, and Inkscape are test-only. Original WPT and Test262 material is distributed with its notices.

## Verified pass percentages

- **CSS WPT variants:** 136/40,514 (0.336% overall), 136/4,716 (2.88% of measured). Change: +0.
- **Standalone Test262 JavaScript files:** 399/53,832 (0.741% overall), 399/399 (100.00% of measured). Change: +0.
- **HTML parser cases: primary document-tree projection:** 1,105/1,973 (56.006% overall), 1,105/1,109 (99.64% of measured). Change: +0.

- **Expanded same-pin Test262:** 433/53,832 = **0.804%**. The new 34 exact files are disjoint from the unchanged 399.
- **Named flex profile:** 2/608 pairs = 0.329%. Default plus named flex, deduplicated: 138/40,514 = 0.341%. The default CSS row is still separate.
- **Inert raw-text HTML family:** 329/329 of the tested cases and 329/395 (83.29%) of the identified roster. One additional genuine pass; distinct observations across parser projections rise to 1,657/1,973.

Reproduce integrated gates with the source archive and pinned local reference, passing test-test262-functions, test-responsive-vertical, test-native-decoration, and test-trusted-page-fonts. The browser journey regression ran unchanged, with real loopback IO. The half-open viewport hit geometry and same-origin boundary were not weakened. The final flex cohort still exposes property/value gates as the most common barriers: 442 first property refusals and 98 first value refusals.
