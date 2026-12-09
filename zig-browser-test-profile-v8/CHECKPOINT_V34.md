# Zig browser checkpoint 34: visible replay and full-suite inventory

Open **visible-replay.html** in a local browser (no server or connection needed), or view the PNG comparison. The viewer replays **actual** PNG/SVG captures and native action rectangles. It is a recorded inspection surface, not the Zig engine executing in the viewer. The owned Field Notes fixture uses identical HTML/CSS in both engines, not a redrawn production site. A separate glyph proof shows actual Zig-parsed outlines beside Chromium; it is not the browser's page text renderer.

## 50 tracked items

Distinct implemented behaviors, boundaries, paired checks, and delivery capabilities are mixed below. An item is not necessarily a newly supported standard.

| # | Item | What was verified or added |
|---|---|---|
| 01 | Independent root and body ink | Paint the opaque root canvas and separate body backdrop in the opt-in static body profile. |
| 02 | Padding-box backdrop | Body fill covers the actual padding box, not the entire viewport or the content area only. |
| 03 | Transparent-root propagation | Body color reaches the canvas with the initial transparent root. Explicit authored transparent is still refused. |
| 04 | Hidden body | A hidden body's color does not leak onto the root or create geometry. |
| 05 | Hidden root | Hiding the root suppresses its authored background and dark scheme; default white in the paired fixture. |
| 06 | Clipped body paint | Backdrop rect clips in viewport coordinates; no extra target is created. |
| 07 | Fresh body frame clear | A later frame clears stale body paint instead of carrying the prior backdrop. |
| 08 | Custom property paint | Root variable resolution and body importance remain distinct in the split canvas. |
| 09 | Typed generic family | Unquoted system-ui is a generic token, not an arbitrary family string. |
| 10 | Quoted generic-looking family | A quoted generic keyword is kept as a literal name rather than rewritten. |
| 11 | Font family fallback order | Preserves author order, including the exact thirteen-name Bootstrap stack. |
| 12 | CSS escaped family characters | Decodes escapes before keyword interpretation, with punctuation inside the intended token. |
| 13 | Font list comments and whitespace | Handles source trivia without splitting ordinary inherited names. |
| 14 | Malformed family list | Invalid direct declaration does not silently become a new family, and hard bounds remain explicit. |
| 15 | Font-family through custom properties | Native cascade resolves the captured Bootstrap custom-property chain, not a one-off injected value. |
| 16 | Author rollback and priority | Font-family priority and CSS-wide behavior tested in the supported author-origin scope. |
| 17 | No ambient font resolution | A caller-supplied registrar can match allowed names and generics only; no opportunistic web/font-system request. |
| 18 | No fake typography | Until the renderer binds real fonts, the viewport pipeline refuses affected visible text; empty fixed paint boxes can still render. |
| 19 | TrueType loca and glyf bounds | Native parser checks short/long offsets, glyph ownership, and read bounds. |
| 20 | Simple quadratic contours | Native paths preserve TrueType commands, signs, and control points. |
| 21 | Implied half-unit midpoint | Doubled design units preserve implicit quadratic midpoint precision. |
| 22 | All-off-curve contour | Both seam and contour closure reconstruct from implied points. |
| 23 | Compact/long flags | Repeated flags and mixed signed deltas reconstruct coordinates exactly. |
| 24 | Empty versus composite | Empty glyphs advance without ink; unsupported composites remain explicit refusals. |
| 25 | Real-font visible ink | Standalone pure Zig preview emits SVG paths, never a text element; compare honest masks and bounding boxes against Chromium. |
| 26 | Native Math.exp | Primitive exponential with finite and nonfinite reference cases. |
| 27 | Native Math.expm1 | Tiny signed inputs preserve the cancellation-resistant exponential-minus-one behavior. |
| 28 | Native Math.log | Natural logarithm handles zero, negative inputs, and nonfinite values. |
| 29 | Native Math.log1p | Tiny inputs, signed zero, boundary -1 and domain distinguished. |
| 30 | Native Math.log2 | Powers and domain-boundary cases compared with pinned Chromium. |
| 31 | Native Math.log10 | Decimal powers and nonfinite/domain cases compared with pinned Chromium. |
| 32 | Ordinary table input | Foster ordinary inputs before the table rather than burying them in its insertion mode. |
| 33 | Hidden table input | Exact hidden type stays within the table. |
| 34 | Type matching case | The case-insensitive hidden token does not depend on lowercase source markup. |
| 35 | Type matching whitespace | Whitespace changes the token; the padded spelling follows ordinary input placement. |
| 36 | Duplicate input attribute | Preserve first-wins attribute processing before placement. |
| 37 | Entity-decoded input type | Decode without adding an active/network path, then determine placement. |
| 38 | Input in a table cell | Cell-local input stays in the cell. |
| 39 | Input terminates an authored select | Resume in the enclosing tree after an input closes the select. |
| 40 | Formatting reconstruction ordering | Hidden table input skips reconstruction; ordinary fostered input follows it. |
| 41 | Detached select fragment split | Pinned Chromium retains the detached-context input; upstream expects the token ignored. Reported as disagreement, not a standard pass. |
| 42 | Field Notes visual | Same page bytes in both engines; new contrasted root/body samples both match. |
| 43 | Native action overlay | Inspector uses actual Zig geometry; the canvas and body do not become fake actions. |
| 44 | Seven state captures | A real sequence of local interactions is captured with both engines and exact native/Chromium action rectangles. |
| 45 | Offline scrub and playback | Replay states without any HTTP requests; verified rather than a staged slideshow screenshot. |
| 46 | Original Burin SVG view | Toggle from raster to the original native frame. |
| 47 | Mobile playback | Tested on a 412-CSS-pixel viewport; no sideways overflow and selection remains usable. |
| 48 | Entire WPT inventory | All runner types, spec directory families and excluded support are accounted for, not just our static adapter. |
| 49 | HTML parser union by test ID | Document, fragment, selected-content, and inert-input lanes deduplicate; unmeasured records are explicit. |
| 50 | Standalone JavaScript inventory | Every JS test file, helper fixture and non-JS test asset classified at the standalone pin; the WPT-vendored copy is not double-counted. |

## Boundaries that matter

* The dashboard still refuses the body typography rule. The font parser now understands its family stack, but does not yet deliver page font selection, shaping, hinting, weights, fallback runs, or native text layout. The standalone path proof is not a shortcut around that guard.
* Pinned Noto Sans Regular: 47,537 exact simple-outline commands across 1,819 glyphs, 33 empty glyphs, 1,465 rejected composites. The three PNG comparisons deliberately preserve hinting/advance differences.
* Inert input lane: 18 newly enrolled document cases were 13/18 before and are 18/18 against Chromium and upstream now. One detached select fragment interop split and 14 authored document/fragment holdouts are reported separately.
* JS exponential/logarithm slice: 14 unchanged Test262 cases and 8 original controls pass in both engines. No correctly-rounded-all-inputs claim. The broad controlled standalone Test262 profile is separate.
* Full denominators and run coverage are in **full-spec-counts.md**, with machine-readable audit trails. No absolute standards-compliance percentage or Chrome replacement claim.

## Verification and replay

- The release body's 22 owned controls yielded 17 full RGB/geometry matches, one separate button-geometry match, and four intentional atomic refusals. These are scoped static controls, not additional passes in the default WPT count.
- The release walkthrough's HTML/CSS inputs, Chromium binary, native build and generated media are hashed in the visual evidence. Desktop/mobile playback, scrub, synchronized selection and SVG decode were verified with no HTTP requests.
- The exact frozen Dashboard replay still reaches body rule 5 with the fixed first-frame and body-flow profiles. Isolating its declarations on an empty owned body shows the first remaining unsupported property is font-weight, followed later by text-align and two WebKit properties. Family is now parsed, but visible text still requires genuine integration with the pinned local font path. No dashboard screenshot was emitted.
- The prior closed standalone Test262 399-file roster is still 399/399 in Chromium and Zig; the 53,433 excluded files are not passes.
- Start at the archive's standards/visual-v34 directory for the viewer generator, saved output, census scripts and individual evidence. Run the glyph preview build step in zig-browser-style; the playback file itself can be opened without compiling anything or running a server.
- All 4,716 default CSS pairs were rerun with unchanged native dispositions. All 119 previous paired passes held. Another 296 Chromium observations confirmed seven existing native relationship matches, bringing the paired total to 126; 708 enrolled cases still lack a Chromium run. The complete CSS manifest contains 40,514 variants, not just the adapter's sealed 4,716.
- The complete WPT manifest contains 134,325 runnable variants (including a separate vendored Test262 copy), and standalone TC39 Test262 contains 53,832 test files at its own pin. The parser fixture suite contains 1,973 distinct records, of which 1,306 have been uniquely compared.
