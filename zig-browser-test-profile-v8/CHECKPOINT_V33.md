# Zig browser checkpoint 33: 50 tracked behaviors, one build

This checkpoint groups implementation, cross-engine checks, and refusal guardrails. It is not a claim of 50 new standards features. The shared browser story uses the same owned HTML and linked CSS in Chromium and Zig; the body-flow and typography profiles are clearly separate from interactive mode.

| # | Work item | Result and boundary |
|---|-----------|---------------------|
| 01 | UA body margin | Body and marker geometry, plus full RGB, match Chromium with default 8px margins. |
| 02 | Author zero margin | `body{margin:0}` places the body and marker at the viewport origin. |
| 03 | Four different body margins | Top/right/bottom/left CSS values are applied on their own axes; paired RGB and body rect. |
| 04 | Body padding | Padding offsets the child's origin without corrupting the body's padding-box geometry. |
| 05 | Explicit body content width | Width changes the body box without stretching a fixed-width child; paired RGB/geometry. |
| 06 | Explicit body height | Height owns the body box independent of the shorter child; paired RGB/geometry. |
| 07 | Body auto height | Two actual sibling blocks contribute to the auto-height box with no synthetic gap. |
| 08 | Body background propagation | An opaque body color paints the viewport canvas outside the body box. |
| 09 | Fixed-first-frame composition | The body geometry profile can compose with scoped zero-offset scroll admission; pixels agree. |
| 10 | Resized viewport | The same automatic-width fixture shrinks correctly on an 80px viewport. |
| 11 | Control geometry | Real button action origin equals Chromium's body-relative rectangle; glyph pixels not compared. |
| 12 | Body border-box dimensions | Authored padding stays inside explicit border-box width and height. |
| 13 | Parent/child margin collapse | The scope refuses an unresolved collapsing child margin rather than drawing an incorrect frame. |
| 14 | Two separate root/body backgrounds | The compositor refuses this unimplemented combination; no frame is published. |
| 15 | Unsupported line grid | Authored line height that doesn't match the current text grid refuses atomically. |
| 16 | Unitless inherited line height | Child recomputes the multiplier using its own font size; paired parent/child CSS values. |
| 17 | Percentage inheritance | Parent resolves percentage to pixels; child inherits that resolved length. |
| 18 | `em` line height | Uses the declaring element's font size, then inherits resolved pixels. |
| 19 | `rem` line height | Uses the computed root font size rather than the child's. |
| 20 | Fractional explicit line height | Retains the fractional CSS computed length; no claim of raster placement. |
| 21 | `normal` | The cascade keeps it metric-dependent; the test-only strut consumes the actual selected local face. |
| 22 | Bold metrics | Probe reads the independently pinned bold face, not reused regular advances; width differences recorded. |
| 23 | Variable-driven line height | Actual custom-property substitution feeds inherited line-height computation matching Chromium. |
| 24 | SFNT units and signed metrics | `head` units and signed `hhea` ascent/descent/gap validated in Zig, with Noto Regular/Bold oracle. |
| 25 | Long and short horizontal metrics | `hmtx` uses the last long advance for remaining glyphs; `.notdef` retained only by index. |
| 26 | BMP glyph delta | cmap format 4 handles the delta mask and missing sentinel separately. |
| 27 | BMP indirect glyph address | Format 4 glyph arrays use slot-relative offsets and preserve missing glyph zero. |
| 28 | Supplementary Unicode | Format 12 maps beyond the BMP and rejects surrogate/out-of-range scalars. |
| 29 | Truncated font input | Each truncated prefix in the fixture refuses safely. No automatic webfont loading. |
| 30 | `Math.sqrt` | Primitive conversion, negative finite values and signed zero covered by unchanged paired Test262 files. |
| 31 | `Math.cbrt` | Negative input sign, signed zero and special values covered by paired Test262. |
| 32 | `Math.clz32` | Integer conversion path counts leading zeros; nonfinite values covered by paired Test262. |
| 33 | `Math.imul` | Signed 32-bit product modulo semantics covered; used in the integrated story. |
| 34 | `Math.hypot` | Stable magnitude, signed zero, Infinity/NaN and coercion ordering verified in scoped cases. |
| 35 | `Math.f16round` | Half precision ties, near ties, underflow and overflow verified by authored paired controls. |
| 36 | Selected content default | Previously excluded WPT selects the first option and populates its presentation subtree. |
| 37 | Rich selected markup | Previously excluded WPT verifies a cloned structured option rather than plain text. |
| 38 | Single selected subtree across options | Previously excluded WPT verifies the initial single-select projection with multiple options. |
| 39 | Explicitly selected option | Previously excluded WPT verifies explicit selection overrides the first option. |
| 40 | Disabled default option | Initial selection skips a disabled option when a usable one follows. |
| 41 | Disabled option group | Initial selection skips options in a disabled group. |
| 42 | Last explicit selected option | The later selected option wins even where default selection would skip it. |
| 43 | Multiple-select preservation | This pinned Chromium lane preserves existing children in multiple mode; not claimed as current HTML spec parity. |
| 44 | Same-byte local page and stylesheet | Real Zig IPv4 loopback and pinned Chromium each consume the two owned resources; stylesheet uses SRI. |
| 45 | Entity-to-agent label | Parsed HTML entity travels through both engines into the displayed and actionable control label. |
| 46 | Linked CSS/Burin projection | Control and panel fills and their exact CSS-pixel action/paint rectangles agree across seven revisions. |
| 47 | DOM visibility and stable IDs | Show/hide changes the available controls; hidden/reappearing elements retain stable native keys. |
| 48 | BigInt DOM update | Exact integer beyond 2^53 becomes the matching Undo control label in the next revision. |
| 49 | New Math JS → DOM → painted action | An activation executes Zig `Math.imul`, updates the displayed label and returns the matching action projection. |
| 50 | Deterministic reset and invalid-action boundaries | Reset returns identical native SVG and action projection; stale and hidden controls fail without output. |

## Scope and reproducibility

* Body fixture: 11 full-pixel plus geometry matches, one control geometry match, three intentional refusals, in an opt-in static profile. The current action/paint renderer is still not a complete CSS layout engine.
* Text: native computation and real SFNT metrics are connected in **a test-only tool**, not the browser's production rasterizer. The two pinned Noto font files are not redistributed. CSS values match on all eight selected controls (16 parent/child observations). Unshaped advance deltas reached 0.72 CSS px and baseline deltas reached 0.958 CSS px; neither was normalized away. See [CSS Inline §5.3](https://www.w3.org/TR/css-inline-3/#inline-height) and [OpenType horizontal metrics](https://learn.microsoft.com/en-us/typography/opentype/spec/hhea).
* JavaScript: 11 unchanged paired Test262 cases and eight authored edge checks; pure Zig runtime, restricted primitive public surface.
* HTML: four unchanged paired WPT parser cases and 16 owned holdouts in the separately scoped selected-content lane. Only initial inert tree materialization is tested, not a live DOM form control implementation.
* Story: seven revisions and six activations via the native CLI; pinned Chromium used actual keyboard/pointer input separately, while Zig used revision-bound action IDs. Control and panel rectangles are compared, not full screenshot or interactive web parity.
* Full Bootstrap: proving body geometry on owned fixtures does not make the real Dashboard render. Font-family matching, raster typography, inline carets, and subsequent rules are still open.

```sh
# Runtime:
zig build audit install -Dcpu=baseline -Doptimize=ReleaseSafe
# In zig-browser-style:
zig build test-font-metrics metric-probe -Dcpu=baseline -Doptimize=ReleaseSafe
# In zig-browser-test-profile-v8:
zig build test-integrated-browser -Dchromium=/path/to/pinned/chromium \
  -Dstyled-candidate=/path/to/zig-styled-browser -Dsvg-rasterizer=/usr/bin/inkscape
```

Other scripts and JSON evidence are under `zig-browser-compliance-v5/standards/integrated-v33/`, `zig-browser-html-oracle-v6/tests/` and `zig-browser-js-core-v4/test/math262/`.

The prior closed 399-file Test262 roster was also replayed with the rebuilt VM:
399/399 in both engines. Its 53,433 excluded standalone files are not passes,
and the 11-file Math slice is reported independently. The prior pinned HTML
document and fragment reports were unchanged; the four selected-content tests
are a distinct newly opened lane.

The clean extracted runtime archive passed 7 Zig tests and 36 CLI/loopback cases.
The combined style audit passed 98 checks, including the SFNT and strut organizers.
For each of the two exact Noto faces, the test-only independent FontTools oracle
matched all 65,536 BMP lookups and 3,317 glyph advances.

The final default CSS rerun covered all 4,716 sealed pairs: 4,517 unsupported,
62 native mismatches, 134 native relationship matches, and 3 uniform/inconclusive.
All 104 previously paired matches held. Two new Chromium reference shards cover
309 additional cases and confirm 15 existing native passes, for 119 paired
matches; 1,004 sealed cases remain unmeasured in Chromium. The 11 pixel matches
for the new body profile are separately scoped and are not added to these totals.

The exact frozen Dashboard still stops at normalized rule 5 (body typography)
when both new static profile switches are enabled. No native Dashboard image
was produced.
