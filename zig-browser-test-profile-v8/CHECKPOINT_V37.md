# Zig browser checkpoint 37: responsive type, real loop execution, and inert HTML instructions

The same authored document now renders in native Zig and Chromium using Bootstrap’s exact heading sizing and breakpoint declarations. The renderer uses the actual installed font outlines, carries fractional line positions into later blocks, and preserves the bottom border through viewport clipping. Separately, the JavaScript VM can execute bounded classic loops, and the HTML parser represents modern inert processing instructions. No new runtime dependency was added.

## 52 implementation and verification points

| # | Area | Change or evidence |
|---|---|---|
| 01 | CSS | Typed `font-size:calc()` with number and length/percentage terms. |
| 02 | CSS | Addition and subtraction enforce compatible dimensions. |
| 03 | CSS | Multiplication by a number and division by a nonzero number use actual arithmetic. |
| 04 | CSS | Nested calc and grouped expressions preserve precedence. |
| 05 | CSS | Parent `em` and percentage basis is the parent's computed font. |
| 06 | CSS | Root `rem` obeys the root-size computation boundary. |
| 07 | CSS | Width and height units depend on the actual supplied viewport. |
| 08 | CSS | Physical units convert to CSS pixels. |
| 09 | CSS | Negative literal sizes and valid math clamping to zero are distinct. |
| 10 | CSS | CSS math spacing and comments are tokenized rather than stripped indiscriminately. |
| 11 | CSS | Unsupported compound dimensions and division by zero do not emit fabricated values. |
| 12 | CSS | Term, depth, byte and finite value budgets bound evaluation. |
| 13 | CSS | Retain the viewport through stylesheet projection and generated style inheritance. |
| 14 | CSS | Root box-sizing and authored zero decorations do not produce stray geometry. |
| 15 | CSS | Global box-sizing alone does not create boxes on otherwise transparent wrappers. |
| 16 | CSS | An actual inset/dimension still uses border-box when authored. |
| 17 | CSS | Real media selection switches the heading size at 1200px, not before. |
| 18 | CSS | Six exact literal WPT font-size computed rows match in both engines, including two negative clamps. |
| 19 | Type | Scoped authored h1–h6 use an explicit local font size/weight instead of silently dropping UA defaults. |
| 20 | Type | Computed weight stays unchanged while the installed face is resolved. |
| 21 | Type | Request 500 selects actual Regular; greater-than-500 witnesses select actual Bold when supplied. |
| 22 | Type | No synthetic approximation when the required heavier face is absent. |
| 23 | Type | Real advances and nonempty glyph outlines verify face binding, not just an ID label. |
| 24 | Layout | 1/64px line height and baseline avoid per-block whole-pixel drift. |
| 25 | Layout | Unitless line-height uses the measured Chromium subpixel layout boundary. |
| 26 | Layout | Following blocks and body paint retain their fractional vertical positions. |
| 27 | Layout | Viewport clipping uses the precise vertical edges. |
| 28 | Layout | Integer hit testing checks the real box, not the rounded enclosing rectangle. |
| 29 | Layout | Existing integer actions stay compatible; fractional action extents can be represented separately. |
| 30 | Paint | The native SVG emits fractional visible fills rather than snapping to integer envelopes. |
| 31 | Paint | Independent physical border sides use the same subpixel vertical positions as the box. |
| 32 | Paint | Viewport clipping doesn't draw a false border edge; 16 actual frames cross-check geometry. |
| 33 | Paint | The existing 13 border/opacity guard and compositing cases are replayed. |
| 34 | Paint | 24 real paired snapshots span three weight/line-box variants and eight widths. |
| 35 | Paint | 96 selected RGB samples agree, while rasterized ink differences are still reported. |
| 36 | JS | Classic `for`: initialization, condition and update execute in sequence. |
| 37 | JS | `while` tests before entering, including zero-iteration behavior. |
| 38 | JS | `do…while` enters before the first condition and retests after continue. |
| 39 | JS | Scoped loop-head bindings and function/script-var behavior are distinct in the admitted lane. |
| 40 | JS | Unlabeled continue reaches the correct loop's update/test. |
| 41 | JS | Unlabeled break exits only its own loop and skips the pending update. |
| 42 | JS | Bare if and the nearest-if else are parsed in actual nested bodies. |
| 43 | JS | Full syntax preflight checks skipped branches; work limits bound execution. |
| 44 | JS | 20 locked Test262 cases, including four parse negatives, plus eight original controls. |
| 45 | HTML | Valid markup produces inert PI target/data rather than a bogus comment. |
| 46 | HTML | Reserved and invalid targets still recover as bogus comments. |
| 47 | HTML | Handles both terminators, nonterminal question marks, CR/CRLF, NUL replacement and EOF. |
| 48 | HTML | Preserves metadata placement across document, element, table/foreign and template scopes. |
| 49 | HTML | Ordinary DOM projection and navigation do not activate instructions or fetch assets from them. |
| 50 | HTML | 130 exact pinned PI cases match upstream and Chromium, plus 12 owned controls. |
| 51 | HTML | The earlier comment mismatch is resolved. Previous document/fragment/input/template/selectedcontent reports are unchanged. |
| 52 | Integration | Exact frozen Dashboard progresses 11 additional rules in six modes, with receipts and no partial output. |

## Evidence and limits

- **Bootstrap:** The unchanged frozen Dashboard passes all its responsive heading rule admissions. The first new blocker at 1280px is an `abbr[title]` decoration rule. There are no actual abbreviation elements on that archived page, but the certificate does not yet prove safely that a tag selector is absent. The full Dashboard still produces no Zig frame. Next: a conservative proof for absent non-synthesized tags; exercise a matching abbreviation as a control so its declarations cannot be skipped.
- **The pictured page is an owned fixture, not Dashboard.** Its CSS uses the exact Bootstrap heading declarations. At widths 640 / 1199 / 1200 / 1440, the heading sizes are 31.6 / 39.985 / 40 / 40px. All 24 paired cases agree on the tested heading sizes, actual face choice, following paint position within 0.000005px and 96 selected color samples. Native outline rasterization differs from Chromium, in places by up to 5px in measured ink extent. The separate 16-frame test covers border bounds and clipped fills against Chromium geometry.
- **HTML:** 130/130 pinned PI cases, up from 42 in the old observer, plus 12/12 owned controls. Two of 132 identified pinned cases remain excluded by the script/style safety grammar. Across the same measured lanes, 1,420 of 1,973 distinct parser records have at least one observation (129 of 130 PI IDs also occurred in another lane). Not a coverage percentage for HTML behavior generally.
- **JavaScript:** Existing closed 399/399 standalone Test262 roster still matches in both engines. New scoped classic-loop lane passed 20 exact vendored Test262 cases and eight original controls. No claims for labels, for-of/in, per-iteration closure captures, or general JS completion values. The full standalone suite has 53,832 JS test files and 294 JS fixtures; 53,433 test files remain outside that existing closed roster.
- **CSS:** Full pinned CSS catalog is 40,514 manifest variants. Only the sealed 4,716 static CSS reftest roster has a complete native outcome census in this pass. Computed-value projections and owned render probes are not official reftest passes. Unsupported areas include generalized media fonts, text shaping, nested formatting and full CSS math.
- **Full pinned inventory:** WPT has 134,325 variants over 126,489 test paths, including 53,891 vendored Test262 variants. These aren't pooled with the separately pinned Test262 checkout. See the unchanged full-suite census in the earlier checkpoint.
- **No new runtime dependencies, no customer data, no network scripts.** Chromium is an offline test oracle; Python and Inkscape are test tools. The host supplies the preapproved local fonts by exact hash. No font bytes or captured Bootstrap assets are included here.

## Reproduce

Use the Zig ReleaseSafe build in `zig-browser-styled-runtime-v3` with `-Dcpu=baseline`. In `zig-browser-test-profile-v8`, run `test-responsive-vertical`, `test-responsive-font-values` and `test-test262-loops` with `-Dchromium`, `-Dstyled-candidate`, `-Dwpt-source` and the pinned `-Dfont-regular` / `-Dfont-bold` paths as required by each gate. The JS loop runner loads only hash-approved exact files. The independent HTML replay is documented in `zig-browser-html-oracle-v6/tests/INSTRUCTION_ORACLE_V37.md`.

Reference specifications: [CSS Values and Units](https://www.w3.org/TR/css-values-4/#calc-notation), [CSS font matching](https://www.w3.org/TR/css-fonts-4/#font-matching-algorithm), [CSS inline layout](https://www.w3.org/TR/css-inline-3/), and [WHATWG HTML processing instructions](https://html.spec.whatwg.org/multipage/parsing.html#processing-instruction-open-state).

Release audits: the clean source overlay rebuilt the runtime with 7 Zig and 36 CLI tests, 13/13 build steps. Five integrated test gates executed successfully (11/11 steps): responsive vertical paint, upstream font values, classic JavaScript loops, trusted face binding and previous decoration/opacity. The style audit passed 145 tests; the layout audit passed 19; intake passed 74 Zig and 10 CLI tests and its freestanding AArch64 audit.

The sealed default CSS replay ran all 4,716 native cases against the pinned Chromium reference archive (one archived Chromium timeout retained). **136 matched the upstream relationship in both engines**, up from 135, with no previous match lost. The newly paired exact upstream case is `css/css-values/calc-rem-lang.html`. Native outcomes: 4,514 unsupported, 63 mismatches, 3 uniform/inconclusive, 136 passes. The opt-in visual fixtures are not in this count.
