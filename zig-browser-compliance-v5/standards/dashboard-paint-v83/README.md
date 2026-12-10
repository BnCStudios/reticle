# v83 Dashboard critical-path pass

The input is the unchanged archived https://getbootstrap.com/docs/5.3/examples/dashboard/ HTML and its two exact held stylesheets. Each replay enforces the three original route and SHA-256 pairs and serves them over loopback. Same pinned inputs, 1280×800, scripting off and no substituted page or CSS. The progression is the native compiler's normalized rule position. It is not a render metric and does not mean the page rendered.

| Build | First remaining normalized rule | Byte offset | Reason |
| --- | ---: | ---: | --- |
| v82 baseline | 339 | 21436 | unsupported inset box-shadow property |
| Native full-cover inset paint | 341 | 21784 | unsupported vertical-align value |
| Scoped bottom cell alignment | 361 | 25444 | unsupported prefixed touch scrolling hint |
| Stock unregistered property proof | 368 | 26141 | unsupported form declaration |
| Scoped stock Gecko alias + initial transitions | 372 | 26837 | unsupported date control pseudo-element |
| Stock no-temporal-owner proof | 374 | 26978 | unsupported placeholder selector |
| Explicit placeholder cascade target, refuse visible owner | 376 | 27120 | unsupported file selector |
| Stock no-file-owner proof | 394 | 30082 | unsupported Gecko color pseudo-element |
| Exact invalid outer author selector proof | 395 | 30178 | unsupported stock color pseudo-element |
| Stock no-color/range-owner proof (closed class prefix) | 433 | 35933 | unsupported stock range focus pseudo-element |
| Range state qualifiers constrained to no range owner | 504 | 49030 | unsupported deferred button padding declaration |
| Actual variable padding expansion and fixed initial selection no-op | 509 | 50844 | unsupported selector |

Final: 46 to 59 rules admitted, 291 to 441 proved absent. No native frame from the archive. This release does not claim the Dashboard table or form layout is generally implemented, or new WPT/CSS score.

## Render and refusal controls

- Single zero-offset, zero-blur inset shadow. Geometry must prove that the spread covers the full padding box in at least one axis. A translucent tint requires a proven opaque authored backdrop. The stock 8-bit premultiplied blend was compared to Chromium for 880 authored samples; ordinary SVG alpha was off by channel values on the real Bootstrap opacity. The engine paints above the element/cell background and below border and text. Unsupported shadow types, partial coverage, and unresolved translucent backdrops refuse.
- Bounded existing standalone collapsed table path now carries a stock-certified cell inset shadow and honors bottom alignment propagated from the row group or row. Uses actual row height minus measured cell height; new bottom-aligned text outside verified ink precision refuses. The Ahem controls vary cell content height by physical padding, exercising bottom alignment and overlap of the tint, text and bottom borders.
- Stock desktop Chromium does not register the exact WebKit-overflow or Gecko-appearance names in this pass. Real overflow, appearance, and other declarations are untouched. Initial transition and selection projections are limited to the approved literal shapes, no restored selection or input, and retain blockers like `@starting-style`. Opt-out and mutable paths do not inherit these projections.
- The placeholder selector retains the normal originating-element cascade. A hidden ancestor proved by actual computed display suppresses the subtree; a visible matched input/textarea refuses rather than fabricating placeholder ink. A later higher-specificity declaration that shows the ancestor also refuses.
- Known temporal/color/file/range pseudo-element absences require the fixed trusted profile, exact supported selector shape and a raw authored absence proof; possible or encoded owners keep a refusal. Exact Gecko/legacy pseudo selectors known invalid by stock Chromium are handled only at an outer unforgiving selector boundary.
- Deferred padding expands all four declarations under original cascade priority after inherited variables/fallbacks resolve. A later important right edge continues to win. Margin shorthands are unchanged.

`verify.py` invokes both actual frame entry points, using an offline Chromium context and the pinned Ahem face for text proofs, then compares complete RGB frame bytes. `dashboard-only.py` verifies the three held responses. `alpha.py` checks the 8-bit stock blend independently. No screenshots are available for the live Dashboard because it emits no frame.
