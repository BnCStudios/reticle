# Zig browser checkpoint 35: real fonts in page rendering

This is a native page compositor change, not a font-only demo. The opt-in browser snapshot uses the actual CSS font selection, measured lines, and ordered native outlines. The existing default, scripted and stable lanes are unchanged in format and do not acquire ambient font permissions.

## 56 tracked implementation, guardrail, and verification items

| # | Item | Result and boundary |
|---|---|---|
| 01 | Browser-level font binding | The actual styled snapshot executable accepts explicit trusted local font inputs. |
| 02 | Separate regular identity | The regular slot is content-pinned to the approved Noto Sans Regular file. |
| 03 | Separate bold identity | The bold slot is independently content-pinned; swapping files refuses. |
| 04 | No bold synthesis | Weight 700 without the registered bold file fails rather than faking stroke. |
| 05 | No ambient font loading | CSS cannot select a file path, enumerate the host, request a webfont, or discover the platform. |
| 06 | Exact author name | Case-insensitive Noto Sans selects the explicit local registration. |
| 07 | Ordered fallback | An absent named family can fall through to the next real registered family. |
| 08 | Scoped generic routing | system-ui and sans-serif use the explicit fixture registry; monospace is not remapped. |
| 09 | Unknown face refusal | Active text with no registered requested face terminates before a frame is published. |
| 10 | Trusted file hash before parsing | A file that isn't the exact pinned input is rejected without exposing partial SVG. |
| 11 | No activation-mode leakage | Trusted font flags require the certified standards body profile; no script-triggered local loads. |
| 12 | Distinct face IDs in paths | Rendered glyph references distinguish the actual 400 and 700 outline sources. |
| 13 | Proportional advance | Pinned W and i produce different native 1/64-pixel advances. |
| 14 | Fractional point sizes | The CSS-computed size reaches the actual SVG path scale. |
| 15 | Real baseline | Native ascent and descent feed a document-space line baseline, not a fixed glyph grid. |
| 16 | Authored line height | Explicit line height contributes to block size and baseline. |
| 17 | Face-derived normal | Normal line spacing derives from pinned vertical metrics, with a bounded layout grid. |
| 18 | Word-boundary wrapping | Ordinary ASCII words wrap by measured width, moving later line baselines. |
| 19 | LTR line start | Start and left share the supported LTR alignment. |
| 20 | LTR centered line | Advances measure the whole line before moving its origin to center. |
| 21 | LTR right and end | Right and end align the measured line instead of a legacy fixed width. |
| 22 | Mixed-run limitation | Unsupported mixed text styling, shaping, direction, or implicit widget typography doesn't get a false render. |
| 23 | Draw-list order | Glyphs are composited before subsequent backgrounds at their original ordered draw boundary. |
| 24 | Deduplicated native glyph definitions | Reused outline definitions carry per-placement translation, scale, and color. |
| 25 | Viewport clipping | Native outlines use the same viewport clip as the ordered graphics. |
| 26 | No SVG text fallback | Page ink contains actual shape paths, not browser-font text commands. |
| 27 | Repeat determinism | Same bound fonts, page and viewport yield byte-identical native snapshot. |
| 28 | Font-weight cascade | Numeric weights 1–1000, normal/bold aliases, CSS-wide and variable resolution without invented face availability. |
| 29 | Relative font weights | Native relative buckets cover bolder/lighter and extreme inherited values. |
| 30 | Fractional weight preservation | Cascades fractional requests, while the renderer refuses weights not exactly registered. |
| 31 | Text-align cascade | Start/end/left/right/center are typed and inherited; unjustified variants remain unimplemented. |
| 32 | No general text inflation | Exact 100% WebKit text-size adjustment is an identity in current non-inflating static scope; unsupported values still refuse. |
| 33 | No transient tap highlight | Exact transparent WebKit tap highlight has no static effect; not advertised via capability queries. |
| 34 | Bootstrap body declaration bundle | Exact captured font-family, font-weight, line-height, text-align and identity declarations are recognized together. |
| 35 | Composite nested traversal | Trusted TrueType reads bounded nested component offsets and outlines without changing the public API. |
| 36 | Exact composite offsets | XY attachments and representable transforms preserve the doubled-coordinate grid. |
| 37 | Transform precision boundary | Nonrepresentable transforms fail explicitly instead of introducing approximate geometry. |
| 38 | Component safety | Cycles, depth, component count and expanded command budgets are bounded. |
| 39 | Unsupported attachment forms | Point-attachment and unsupported variation cases don't invent glyph positions. |
| 40 | Whole-face composite comparison | 171,758 exact commands across both pinned faces; each adds 1,230 supported composite glyphs with 235 explicit refusals. |
| 41 | String UTF-16 length | Native length counts JavaScript code units rather than UTF-8 bytes. |
| 42 | Includes and boundary lookups | Primitive contains/prefix/suffix methods tested against Chromium. |
| 43 | Forward/reverse positional search | indexOf and lastIndexOf handle the constrained JS primitive input and position families. |
| 44 | Slice and substring | Genuine index normalization, ordering, and conversion instead of fixture-specific values. |
| 45 | Auxiliary string whitespace methods | trim, trimStart and trimEnd implement the supported ECMAScript whitespace class. |
| 46 | Chained primitive calls | Scoped postfix access survives intermediate strings without opening arbitrary object operations. |
| 47 | String toString | Primitive method and callable receiver behavior tested within the closed runtime. |
| 48 | UTF-8 output boundary | Slicing through an isolated UTF-16 surrogate refuses safely rather than emitting invalid UTF-8. |
| 49 | Template fragment identity | Opt-in tree projection exposes inert template content as a distinct parent edge. |
| 50 | Nested template insertion | Real parser retains template/table insertion state across nested boundaries. |
| 51 | Table and row/cell structure | Correct recovery for table-style tokens under inert templates, including virtual insertion contexts. |
| 52 | Template foster placement | Misplaced table content lands in the correct template fragment rather than its active outer body. |
| 53 | Frameset isolation | Template descendants do not improperly trigger a body frameset transition. |
| 54 | In-template table form | Form placement no longer leaks the active document form pointer into the scoped template handling. |
| 55 | Newly enrolled template WPT | 110 previously excluded inert document cases; 90→110 with the same opt-in observer, plus ten authored controls. |
| 56 | Real rendered comparison | Identical six-block HTML/CSS and two pinned faces rendered by native Zig and Chromium. Shows actual page pixels and reports differences rather than smoothing them away. |

## Run the new native path

In zig-browser-styled-runtime-v3, build with Zig 0.17.1 in ReleaseSafe and set the CPU target to baseline if portability matters. For an owned static fixture, run:

    zig-styled-browser snapshot --certify-static --standards-body-flow \
      --font-regular /path/to/pinned/NotoSans-Regular.ttf \
      --font-bold /path/to/pinned/NotoSans-Bold.ttf --viewport 560 340 < page.html

The independent comparison program and exact SHA requirements are in the production-v35 evidence directory. This package does not redistribute font files or captured public site bytes.

Scope: explicitly registered Noto Sans faces, ordinary LTR ASCII text, bounded advances and wrapping, and a narrow static block compositor. No hinting, kerning, ligature shaping, visible native form widget typography, variable-axis font rendering or live font download. Composite decoder support does not yet extend the page input profile beyond ASCII.

## Observed release results

- The six authored page rows used exact Regular/Bold bytes and 50 native SVG outline definitions. Horizontal ink midpoint differences stayed within 1 CSS px, widths within 2 px, and vertical ink tops within 1 px. Per-row ink overlap was about 31–81%, so this is not pixel equality. Three additional stylesheet/font boundary cases refused atomically.
- The named trusted font CLI/build profile passed 16 separate binding, placement, deterministic paint and rejection checks. Normal layout passed 16 native checks; intake passed 64 Zig, 10 CLI, and the freestanding build; style passed 120 tests.
- In the unchanged original Bootstrap replay, the native fixed-first-frame/body/face path now admits the body typography reset and stops at the next normalized rule, rule 6 in default motion. The next source rule is the horizontal rule; border shorthand, side border, opacity, and real collapsing margins need their semantics, not another no-op. The original dashboard still produced no native frame.
- JavaScript: 30 unchanged vendored Test262 files (45 assertions) and 12 authored controls match in the scoped primitive-string lane. Previously enrolled standalone Test262 remains 399/399. A slice that would emit an isolated UTF-16 surrogate is explicitly unsupported at the current UTF-8 output boundary.
- HTML parser: **1,416 unique pinned records compared out of 1,973**, including 110 newly enrolled inert template documents. The frozen older document, fragment, input and selected-content reports are byte-identical. The template observer is opt-in and does not activate DOM content.
- Final default CSS replay: all 4,716 sealed cases were rerun in Zig, and all 4,716 now have a Chromium reference attempt, including one retained timeout. The 708 newly referenced cases confirm eight existing native passes. All 126 prior pairs held, for 134 paired passes; Zig still records 4,517 unsupported, 62 mismatch, and three uniform/inconclusive cases. This closes reference enrollment for the static adapter, not the rest of CSS WPT. The new trusted-font page profile is verified separately.
