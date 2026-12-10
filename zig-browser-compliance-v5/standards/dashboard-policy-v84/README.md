# Dashboard v84: state, pointer hits, and scoped layout

The unchanged https://getbootstrap.com/docs/5.3/examples/dashboard/ replay uses the same three exact pinned archive responses, a 1280×800 viewport, and no page scripts. The reported rule and byte offsets are normalized native compiler inputs, not rendered output.

| Configuration | First unadmitted rule | Remaining blocker |
| --- | ---: | --- |
| Exact v83 baseline | 509 | mixed button-state selector |
| Positive terminal press proof | 512 | pointer-events declaration |
| Pointer eligibility and checked checkbox DOM state | 541 | relative inline vertical-align |
| Signed relative vertical-align in CSS px64 | 543 | marker suppression shorthand |
| Authored marker-free list box path | 587 | inline-flex display |
| Bounded isolated inline-flex layout | 589 | mixed button-group state selector |

Final admission 59→75 rules, absence proofs 441→505. No Dashboard native frame. The archive still has a generated caret with real geometry and a nested flex group. Rule 589 was independently traced to the original button-group stack-order selector list. All 12 original arms were absent on initial held frames at both 1280 and 390 pixels; real hover activated one and pointer press activated three. This is not a general state selector no-op.

## Renderer behavior and limits

- A fixed, stock, top-level scripts-off frame checks unambiguous positive terminal press states independently of .btn.active and .btn.show classes. Only supported compound or single adjacent selector prefixes are projected, retained branches preserve bytes, and normal cascade can still select the live classes or a checked sibling. Quoting, nesting, unsupported negatives, ambiguities and unsafe prefixes retain a refusal. A real Chromium mouse-down enabled the projected CSS on the authored control; release reverted it. Initial checkbox state is bound from actual parsed checkbox presence/type. Unknown radio/option state is not claimed.
- Pointer-events auto/none feeds the native pointer action map without changing paint; explicit descendants can re-enable when modeled independently. Unsupported fragments of actionable controls refuse. No keyboard, mutable UI, or complex pointer shape claim.
- Relative vertical-align resolves bounded signed em/rem and fractional px to signed CSS px64, with authored inline word metric controls. Positive em and negative rem are genuine Ahem raster comparisons. The Dashboard caret's active margin and generated flex sizing remain outside scope.
- List-style none retains the inherited marker suppression. Visible root list groups need explicit display, margin and padding resets; a leaf must be a direct supported marker-free li. Default UA markers and layout are not inferred.
- A single top-aligned fixed-width inline-flex child under an explicit zero parent strut can reuse ordinary flex layout. Unlike the Dashboard's flex-child blockification group, this is an isolated normal-flow line. Adjacent inline siblings and nested flex blockification still refuse.

authored-press.json records 4 complete RGB comparisons and 7 refusals. authored-properties.json records 9 complete RGB comparisons and 7 refusals, including actual Chromium hit probe parity on native action maps. Test through verify.py or verify-properties.py with exact pinned stock Chromium. For Ahem, use the pinned CSS/font and regular Noto Sans bytes from the existing verified fonts; no new production dependencies. dashboard-only.py verifies and replays exact archived assets over loopback.
