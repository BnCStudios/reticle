# Zig browser checkpoint 36: real box decoration and compositing

The engine now lays out separate border edges and adjoining positive margins and paints flat-leaf opacity as a **single composited group**. This matters when text or a border overlaps a box fill: fading those items independently would produce the wrong color. The attached comparison is an owned page rendered from the same bytes in pinned Chromium and in the native Zig page renderer, not a redrawn website.

## 57 tracked implementations, boundary checks, and observations

| # | Item | Evidence or scope |
|---|---|---|
| 01 | Four physical edges | The layout and compositor carry widths independently for top, right, bottom and left. |
| 02 | Border shorthand | One shorthand resets omitted width/style/color components rather than only adding paint. |
| 03 | Side shorthand | A declaration such as border-top overrides the corresponding edge without resetting the other three. |
| 04 | Width, style and color winners | Per-component cascade priority survives shorthand/longhand mixtures. |
| 05 | Colors and occupied geometry | Geometry and painted colors are separate, not inferred from one another. |
| 06 | Transparent owned width | Transparent sides still reserve width and determine neighboring corner joins. |
| 07 | Current text color | Border currentColor follows the current element's resolved text color. |
| 08 | Hidden/none | These styles do not fabricate a visible solid stroke. |
| 09 | Border-box sizing | Independent sides change the available content width and resulting box layout. |
| 10 | Color corner topology | Each side is painted once as a patch meeting adjacent sides at the inner-box corner. |
| 11 | Unsupported border styles | Dashed, dotted and other unpainted styles do not silently become solid. |
| 12 | Old border compatibility | Legacy uniform border rendering remains separate from the new standards profile. |
| 13 | CSS opacity number | The cascade preserves supported numeric opacity through to the paint plan. |
| 14 | CSS opacity percentage | Percentage values resolve to the actual bounded opacity. |
| 15 | Alpha bounds | Valid values are clipped into the CSS interval before emission. |
| 16 | Opacity is not inherited by default | A sibling does not accidentally inherit or share another leaf's group. |
| 17 | Isolated compositing | Background, borders and any trusted text are inside one opacity group. |
| 18 | Order at group close | Later opaque material is outside the faded group. |
| 19 | Still hittable at zero opacity | Opacity alone does not erase supported native hit geometry. |
| 20 | Unsupported nested grouping | Scoped renderer refuses an unmodeled ancestor group rather than multiplying primitive alpha. |
| 21 | Positive sibling adjacent margins | The adjoining pair uses the larger value, not their sum. |
| 22 | Eligible empty block self collapse | The two sides of a zero-height qualifying block can participate in the same chain. |
| 23 | Multi-empty chain | Pending positive margins propagate through empty boxes before the next real block. |
| 24 | Leading body collapse | First qualifying child margin can collapse with an unpadded body edge. |
| 25 | Trailing body collapse | Last qualifying child margin can collapse out of an auto-height body. |
| 26 | Padding blocks collapse | Body padding changes the location of the first/last participating edge. |
| 27 | Borders block through-collapse | A zero-content rule with border height still occupies space. |
| 28 | Empty body sequence | Body geometry is retained consistently when the eligible sequence is all empty. |
| 29 | Explicit horizontal rule | Authored hr styling has real measured border ink and spacing, not a decorative image. |
| 30 | UA rule guard | Unknown UA inset defaults or unsupported collapse contexts do not get a fake frame. |
| 31 | Assignment expressions | Identifier assignment has a value and follows right-associative grouping. |
| 32 | Add/subtract/multiply assignment | Native compound arithmetic updates the binding and returns the new value. |
| 33 | Divide/remainder/exponent assignment | The same actual assignment path handles these arithmetic operators. |
| 34 | Bitwise compound assignment | Compound native bitwise AND/OR/XOR have their own original Test262 witnesses. |
| 35 | Shift compound assignment | Signed and unsigned shifts update the binding through the same real operator rules. |
| 36 | Logical AND assignment | Skip the right-hand-side evaluation when the left does not select it. |
| 37 | Logical OR and nullish assignment | Short-circuit truthy and non-nullish left values independently. |
| 38 | Assignment target and side effects | Stable reference capture and invalid-target refusal avoid extra writes or host calls. |
| 39 | Inert comment inspection | The new observer includes comment nodes without activating or connecting markup. |
| 40 | Before-head placement | Ignored malformed end tags no longer force premature implied head insertion in this lane. |
| 41 | EOF delimiter state | Pending comment-closing characters aren't incorrectly appended to the comment at EOF. |
| 42 | Comment content normalization | Pinned comment tokens retain the expected content and ordering. |
| 43 | Document-level ordering | Top-level comments stay in their actual relative position without becoming elements. |
| 44 | Explicit processing-instruction split | A distinct unsupported processing instruction remains a known mismatch, not a comment pass. |
| 45 | Strict UTF-8 decoding | The separately tested Latin helper rejects malformed and overlong source encodings. |
| 46 | Source byte ranges | Each admitted scalar retains its exact original byte span. |
| 47 | Real glyph coverage | The helper resolves an actual glyph index and refuses missing coverage. |
| 48 | Font-unit placement | Each cluster reports the actual natural advance and pen origin rather than a fixed cell. |
| 49 | Explicit script boundaries | Combining and bidi controls, unsupported scripts, and unmapped scalars do not fall into an ASCII substitute. |
| 50 | Atomic run preparation | Rejected Latin runs leave caller buffers unchanged; browser page input is still ASCII in this pass. |
| 51 | Visible separator thickness | A real native and Chromium pair measures the authored horizontal rule, not a test image. |
| 52 | Layering color witness | Measured overlap distinguishes true group opacity from separately fading primitives. |
| 53 | Font inside the group | The actual local Noto glyph uses sit inside the same fade layer as the field fill. |
| 54 | Positive sibling gaps | Paired box coordinates verify visible margin collapse across two different gaps. |
| 55 | Prior release refusal | The same complete owned source could not publish a native frame in checkpoint 35. |
| 56 | Longer bounded selector lists | Six focused tests include Bootstrap's 12-way headings, per-branch specificity, a 16-alternative per-rule bound, and the unchanged 64-selector program bound. |
| 57 | Nullish coalescing grammar | Standalone nullish coalescing now evaluates; unparenthesized mixtures with AND or OR are parse errors in both directions. |

## Scope

- Flat, isolated CSS paint leaves in the named certified static profile. No generalized paint tree, border radius, blending modes, fractional stroke snapping, or mixed-sign/clearance margin implementation.
- Modern JavaScript assignment additions are a bounded primitive language lane, tested against actual exact Test262 files and the same pinned Chromium. Property writes/destructuring were not enabled.
- Comment results are a different projection dimension; many of these documents already had element/text observations and must not be counted again as new unique fixtures.
- The Latin read/coverage helper is intentionally not connected to the public page path yet.

## Release verification

- The unchanged frozen Bootstrap capture now admits the horizontal-rule block and the 12-alternative heading selector list. Its next refusal is the heading font-size calculation, containing rem plus vw; the renderer cannot publish a correct Dashboard frame yet.
- Paired owned page: exact measured HR (3 px) and side thicknesses, 18 px and 30 px collapsed gaps, and 14 sampled RGB probes. Native glyphs sit inside the opacity group. The overlap distinguishes correct group fading from per-item blending. Whole-frame pixel equality is not claimed.
- The new standards-body lane attempted all 59 matching named cases in the exact prior sealed catalog (16 margin collapse, 20 opacity, 23 border-side families). Zig still refused the full cases, which commonly require nested formatting, fractional geometry or additional CSS; none is counted as an official reftest pass from the owned fixture. The separate CSS opacity value projection matched Chromium on 26 in-scope rows; 44 CSS math rows remain outside.
- The 21 unchanged Test262 assignment fixtures (290 assertions per engine) and 12 authored controls passed in Zig and Chromium. The separate coalescing gate passes 14 exact files and restores the earlier four parse-time SyntaxError expectations. The entire previous restricted 399-file roster is back at 399/399.
- The HTML observer is 16/16 on the comment family, 84/85 in the broader frozen comment-bearing lane, and 16/16 for owned controls. The remaining broad difference is a processing instruction. Across all closed projections, 1,419 distinct pinned parser record IDs have at least one observation, out of 1,973; only three comment IDs were entirely new. Earlier parser reports were byte-identical.

Reference specifications: [CSS Color opacity](https://www.w3.org/TR/css-color-4/#transparency), [CSS physical borders](https://www.w3.org/TR/css-backgrounds-3/#borders), [CSS adjoining margin rules](https://www.w3.org/TR/CSS22/box.html#collapsing-margins).

Repository replay: build the ReleaseSafe styled browser, then use the test-native-decoration step from zig-browser-test-profile-v8 with the built candidate and the SVG rasterizer. The archive's standards/decoration-v36/visual folder has the exact authored fixture, native SVG, two actual engine outputs, and the comparison script.

The whole sealed 4,716-case default CSS roster was rerun on the final binary. All 134 previous paired matches held, and the exact upstream text-align-006 case gained a paired match (135 total). Another formerly unsupported case now executes but mismatches. Current native outcomes: 4,515 unsupported, 63 mismatches, 135 matches and 3 uniform/inconclusive. This is not all 40,514 pinned CSS variants. The native paint-contract gate also passed all 13 cases, and a clean extracted runtime build passed all 7 Zig and 36 CLI tests.
