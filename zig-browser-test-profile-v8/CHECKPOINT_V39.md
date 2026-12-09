# Zig browser checkpoint 39: a complete linked page journey

**One Zig process serves the whole interaction:** fetch an owned local page and its linked stylesheet, lay out real navigation cards, choose a link by coordinates or by action ID, fetch and render a distinct page with its own stylesheet, and restore both pages through Back and Forward. This is a bounded local browser slice, not a claim of support for live arbitrary websites.

## See it

Download `navigation-viewer.html` and open it locally. It shows the Chromium and Zig captures side by side, at 452px and 704px, across Open, Visit, Back, and Forward. The viewer can overlay the verified hit rectangles. It replays captured evidence; it does not launch a Zig engine, fetch pages, or contact a service.

- **452px:** the real CSS flex row wraps to 2+1. The same click coordinates, (110, 151), open linked **West Crossing** in Chromium and Zig. A click in the gap navigates neither engine.
- **704px:** the three cards fit in one row. Chromium clicks East Ridge; Zig follows that exact visible anchor via its semantic action ID, including its document-relative destination.
- **Measured agreement:** 32 selected rectangle and sampled RGB checks, and 16 visible link hit rectangles and destinations. Back and Forward restore exact prior pixels **within each engine**. The local Zig run issues four GETs at each width (two pages, two sheets), and none on history replay. Chromium issued eight in this fixture. This is not a general network or speed benchmark, and the engines' type rasterization is not pixel-identical.
- **Failures preserve the current state:** stale IDs/revisions, unmatched pointer positions, out-of-profile targets and a destination with invalid linked CSS cannot commit a replacement frame. If the requested page and its resources fail while a forward branch exists, the branch remains available.

## Implementation and boundaries

1. Real same-origin root-relative and document-relative anchors. Bounded path parsing with no ambient base, userinfo, protocol-relative URL, escape, fragment, query or dot-segment interpretation. A separate validator runs at the transport boundary. The initial host is the selected literal IPv4 loopback port.
2. Verified authored anchor tokens and actual href attributes only; duplicate href/target, base, download, handlers, alternate targets and other unsupported behavior fail closed. Hidden layouts do not publish links as actions.
3. Action hits share the actual SVG paint frame's current visible clipped layout, including precise vertical bounds. Half-open geometry avoids boundary overlaps. Misses and ambiguous hits never issue a request.
4. Two equivalent input paths: a visible action ID for an agent, or viewport coordinates for a pointer client. Both bind to the current revision. A previous revision cannot accidentally select an element with the same numeric ID on a different page. Coordinate input in Zig was exercised through the CLI; Chromium used its actual browser pointer API.
5. Transactional navigation: reserve history capacity, validate the path, fetch exact bounded HTML and stylesheet responses, certify and build a complete frame, then commit. Invalid startup never reaches the network. Ordinary activation failure does not clear a Forward branch.
6. Immutable bounded history: eight entries; a maximum of sixteen link actions and two MiB of frame JSON per entry. Back and Forward publish fresh revisions without rerunning navigation, reloading styles, or repainting from changed inputs.
7. Actual scoped flex layout: definite-width flat items, authored rows, wrap, gaps, content alignment, different child heights and later block flow, CSS margins/padding/background. Explicitly rejects unsupported shrink, nested layout, direction, or intrinsic sizing conditions rather than inventing a row. Six additional owned geometry cases cover start/center/flex-end/space-between placement, cross-axis alignment and auto-height stretch.
8. Cascading support for typed flex-flow/direction/wrap/alignment/gap declarations, custom properties where supported, and scoped sign-correct `:not([attr])` with attribute specificity. Presence of an empty attribute does not become absence. Twelve exact pinned declaration projections were compared separately with Chromium.
9. Source-level anchor oracle: 15 admitted cases agree with Chromium's decoded href and resolved path; 33 deliberately out-of-scope sources and unsafe requests refuse. The source oracle is independent, does not click or send requests, and is not run as a second HTML tree pass in the production route.
10. No new C/runtime dependency. Existing Sluice and Burin pins are retained; pinned Chromium and SVG rasterization are test-only. Original fixture HTML/CSS and selected output artifacts are included. The host supplies previously approved hash-pinned local fonts.

## Reproduce

In `zig-browser-styled-runtime-v3`, `zig build test-journey -Dcpu=baseline -Doptimize=ReleaseSafe` runs three real loopback tests using the pinned local Noto Sans faces (override with `-Dfont-regular` and `-Dfont-bold` if needed). `zig build audit` also checks the native session unit tests and older integration tests. The contained Chromium story and offline viewer are under `zig-browser-compliance-v5/standards/journey-v39/visual/`.

The supported CLI is `zig-styled-browser PORT --local-journey --document-path /trail-desk --viewport 452 330 --font-regular /path/to/pinned.ttf --font-bold /path/to/pinned-bold.ttf`. Frames and commands use newline-delimited JSON. The outer `revision` is the sole action token. Example commands:

```json
{"command":"click","revision":1,"x":110,"y":151}
{"command":"back","revision":2}
{"command":"forward","revision":3}
{"command":"current"}
```

For semantic activation use `{"command":"activate","revision":1,"id":...}`, taking the ID from the current frame. Each line returns a full committed state or a scoped error with the still-active revision/path. Initial load failure produces no frame.

The authored fixture does not use general browser scripting, forms, downloads, external browsing, untrusted remote fonts, general hit testing/compositing or complete CSS Flexbox. There is **no full Bootstrap Dashboard render**. The next structural gap is resolving real-world CSS and formatting across nested layout, CSS flex sizing and the remaining selector rules, not repeating this same small fixture. [CSS Flexbox specification](https://www.w3.org/TR/css-flexbox-1/#algo-line-break) describes the line-collection algorithm scoped here.

### Exact upstream gates

The final opt-in flex-path sweep attempted **all 608** selected safe WPT reftests, using the frozen route identities and archived Chromium reference results. **0/608 passed** (0/406 in the canonical CSS Flexbox directory; 0/202 across other CSS modules). All 608 remain unsupported; the largest barrier is CSS admission (586 cases), followed by margin-collapse scope (124, overlapping). It is a genuine external cohort, not enlarged by the authored navigation frames. The actual frozen Bootstrap replay retained the v38 refusal point: the standalone negative attribute-selector component now works, but the full comma list still has a positive-hover branch that has not been modeled or safely projected.

### Fixed full-suite scoreboard

| Suite | Verified passing / full | Passing / tested | Change in passes |
|---|---:|---:|---:|
| CSS WPT variants | 136 / 40,514 = **0.34%** | 136 / 4,716 = 2.88% | +0 |
| Standalone Test262 JavaScript files | 399 / 53,832 = **0.74%** | 399 / 399 = 100.00% | +0 |
| HTML parser cases: primary document-tree projection | 1,105 / 1,973 = **56.01%** | 1,105 / 1,109 = 99.64% | +0 |

The default CSS replay exercised the exact frozen 4,716 cases on the same final binary as the authored visual proof. The separate named flex cohort and authored journey are not added to the fixed percentages. HTML denominator is the primary parser corpus; not all web-platform HTML tests. No broad parity claim.
