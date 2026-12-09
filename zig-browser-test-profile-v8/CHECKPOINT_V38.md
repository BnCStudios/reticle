# Zig browser checkpoint 38: smarter stylesheet proof, real underlines, and new parser/runtime semantics

This pass advances several independent engine capabilities without introducing a new runtime dependency. The palette and underline visual is an owned, SRI-bound local fixture, not a rendered Bootstrap Dashboard. Both engines receive the same document and stylesheet bytes.

## What changed

| # | Change or verification |
|---:|---|
| 1 | Link stylesheet certification can prove the absence of selected non-synthesizable HTML types. |
| 2 | The proof scans the original source, not a partial output tree. |
| 3 | Case-insensitive opener detection overapproximates actual type matching. |
| 4 | Comment or raw-text lookalikes count as possible presence rather than permitting an unsafe skip. |
| 5 | Longer tag prefixes conservatively count as possible presence. |
| 6 | Malformed text is not used to prove that a selector is unreachable. |
| 7 | Invalid UTF-8 and NUL disable source-based type absence. |
| 8 | Implicit or alias-prone elements, including p/br/img/tbody, are never removed by this proof. |
| 9 | A mixed selector list is dropped only when every branch is independently impossible. |
| 10 | The receipt distinguishes rules that require a type absence proof. |
| 11 | The exact Bootstrap abbreviation rule is admitted as absent only without a possible abbreviation candidate. |
| 12 | Present and lexically ambiguous abbreviation controls still fail atomically. |
| 13 | The frozen first-frame profile establishes that no pointer targets the document. |
| 14 | A positive `:hover` in a supported simple compound can be ruled out on that frame. |
| 15 | Negated hover and opaque selector functions cannot be treated as positive hover. |
| 16 | Complex hover selectors remain outside the pointer proof. |
| 17 | Uncertified, scrolled or interactive contexts do not get to assume pointer absence. |
| 18 | A certificate records pointer provenance separately from type provenance. |
| 19 | The unchanged Dashboard repeatably clears its exact hover rule in scope. |
| 20 | The default static scene and live paths do not gain speculative hover behavior. |
| 21 | CSS RGB parsing distinguishes opaque values from valid unsupported translucent values. |
| 22 | Its grammar checks legacy separators and modern space/slash forms. |
| 23 | Full opacity resolves a real color; variable alpha cannot silently become an opaque inherited color. |
| 24 | Scoped pinned numeric RGB computed rows were compared with Chromium. |
| 25 | Light/dark Bootstrap link colors and the actual alpha override were independently verified in Chromium. |
| 26 | Text decoration is separate from inherited text color. |
| 27 | Scoped shorthand and longhand share one cascade slot. |
| 28 | An explicit none is distinguishable from an absent author declaration. |
| 29 | Inline, grouped and root-propagated decoration cannot silently disappear. |
| 30 | A flat trusted leaf actually paints an underline after fill/borders and before its glyphs. |
| 31 | The stroke inherits the leaf's real resolved color, not a guessed default. |
| 32 | Position and length derive from the same baseline and advances as the actual glyphs. |
| 33 | The checked em-derived auto thickness and offset follow the documented scoped profile. |
| 34 | Outline geometry detects unsupported skip-ink crossings rather than painting through them. |
| 35 | A no-underline control isolates the actual stroke pixels. |
| 36 | The matching CSS/HTML inputs are checked by SRI before native render. |
| 37 | The native fixture reruns deterministically without any copied Bootstrap page image. |
| 38 | Live anchor behavior remains separately refused, not faked by paragraph paint. |
| 39 | Native standalone Latin UTF-8 resolves real precomposed glyphs from trusted faces. |
| 40 | Latin results include original byte spans, IDs and measured hmtx advances. |
| 41 | Cumulative fractional placement and outline availability are checked before output commits. |
| 42 | Unsupported Latin run inputs refuse atomically; complex shaping and webpage Unicode remain separate. |
| 43 | The concrete Latin adapter compiled freestanding on AArch64. |
| 44 | JS switch uses strict matching and evaluates case selectors in source order. |
| 45 | Matches fall through until break, and middle/default behavior follows the actual algorithm. |
| 46 | The discriminant is evaluated outside the case-block lexical scope. |
| 47 | Case clauses share a lexical scope, including early errors and uninitialized bindings. |
| 48 | Continue is routed to the enclosing loop rather than being consumed as switch break. |
| 49 | The sealed JS switch lane matches 11 exact vendored Test262 cases and 12 authored controls. |
| 50 | HTML now retains structured doctype name/public/system metadata and real source placement. |
| 51 | Real standards, quirks and limited-quirks decisions cover malformed IDs, empty IDs and legacy prefixes. |
| 52 | Table and paragraph ancestry depend on compatibility mode in tested cases; there is no DTD activity. |
| 53 | 486 pinned DOCTYPE rows verify metadata and browser compatibility mode, plus 20 authored controls. |
| 54 | The full pinned suite percentages are generated from hashed reports, with separate tested and overall denominators. |

## Compatibility and limitations

- Exact frozen Bootstrap Dashboard: six of seven modes move farther through the stylesheet. In the fixed-first-frame no-preference path the next rule is normalized rule 35, byte 7224, `a:not([href]):not([class]),a:not([href]):not([class]):hover{color:inherit;text-decoration:none}`. It requires real attribute-presence negation, not wholesale pruning. Strict/no-preference still refuses its original live scrolling requirement. **No Dashboard image exists.**
- Native SVG underline: same owned page and local linked stylesheet as pinned Chromium, with 250 vs 252 isolated stroke pixels and rectangle edges within 1px on this fixture. Differences in underlying font rasterization are reported. Only flat trusted leaf decoration is implemented; no nested decoration propagation, arbitrary skip-ink, custom styles/offsets/thickness, interactive link states or anchors.
- Main HTML tree projection is unchanged. The separate DOCTYPE projection measures **486/486** admitted records, or **486/707 (68.74%)** of its identified pinned family, agreeing on metadata/compat mode. Across all existing projections **1,432 of 1,973** parser IDs have been observed at least once, including 12 newly observed IDs. This is not a 72.58% HTML compliance claim.
- Standalone JS stays 399/399 of its closed roster. The separate switch cases come from the WPT-vendored Test262 pin, and are never added to the standalone Test262 count. Labels/general object and function semantics are not established by these cases.
- Chromium and Inkscape are test-only. The production path is Zig, with the existing component pins and no new C dependency. Trusted host fonts are supplied locally; neither fonts nor the captured third-party Bootstrap assets are bundled.

Reproduce with `zig build test-linked-certificates test-test262-switch` under `zig-browser-test-profile-v8`, supplying the absolute pinned Chromium, native candidate, font files and Inkscape. DOCTYPE replay is documented in `zig-browser-html-oracle-v6/tests/DOCTYPE_ORACLE_V38.md`. Scope references: [CSS Text Decoration](https://www.w3.org/TR/css-text-decor-4/), [HTML parsing](https://html.spec.whatwg.org/multipage/parsing.html) and [CSS Selectors](https://www.w3.org/TR/selectors-4/).

Audits: ReleaseSafe style, runtime, and HTML run completed; 81 intake Zig and 10 CLI tests plus freestanding AArch64 passed. The combined Zig profile passed 12/12 build steps across linked proof, JS switch, prior native paint and trusted fonts, and responsive vertical regressions.

### Checkpoint percentages (full pinned inventory first)

| Suite | Verified out of full inventory | Passes among measured | Change vs 37 |
|---|---:|---:|---:|
| CSS manifest variants, strict paired relationship | 136 / 40,514 = **0.34%** | 136 / 4,716 = 2.88% | 0 |
| Standalone Test262 JS files | 399 / 53,832 = **0.74%** | 399 / 399 = 100% | 0 |
| HTML parser cases, primary mutually agreeing tree projection | 1,105 / 1,973 = **56.01%** | 1,105 / 1,109 = 99.64% | 0 |

Full fresh native CSS results: 136 paired passes, 4,514 unsupported, 63 mismatches, 3 uniform/inconclusive; archived Chromium outcomes are bound into the exact roster, with one archived timeout. No regression. Separate capabilities demonstrated by opt-in fixtures and the new DOCTYPE/switch projections do not raise these fixed-profile numerators. The scorecard gives signed percentage-point deltas calculated before rounding. Clean archive input overlay rebuilt 13/13 steps, 7 Zig tests and 36 CLI tests.
