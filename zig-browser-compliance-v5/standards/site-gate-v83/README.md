# Exact site replay and known asset recovery

One missing body was independently recovered from official GitHub:
the 1,403-byte examples/main.css at upstream commit
9bf6d406a111e04d3cd7bb0bf772e5f575842420. The response is byte-identical
to the earlier captured stylesheet's SHA-256. The archived
https://threejs.org/examples/webgl_geometry_cube.html is unchanged.
This is a restoration of the historical linked-asset replay, not
a recapture of the top-level page or a new compatibility pass.

With scripts disabled, the original Three.js document and its recovered
historical stylesheet render the exact opaque black 1280×800 background
in both pinned Chromium and Zig. The Chromium PNG is byte-identical to
the prior saved enriched reference. There is no cube, no interaction,
and no evidence of WebGL support. The black image is not included
because it does not show meaningful content.

Across the ten archived pages: two held exact Dashboard stylesheet
bodies, one recovered exact historical Three.js stylesheet, 20
historical URL pins with no presently recovered body, and 39 URLs with
no exact pin in examined evidence. Searches in other official source
repositories did not yield additional deployed CSS files. Only two
pages have their complete direct stylesheet sets in these captures.
This inventory says nothing about nested imports, fonts, images,
scripts, client-side navigation, or interactive parity.

## Final integrated observation

The final renderer SHA-256 is
071567e3fe4d37144dd92569393012196a2c66319494a2fe3692bbeff3cff7f1.
All ten exact top-level-only outcomes are unchanged and all remain
UnsupportedExternalStylesheet. The separate linked Bootstrap Dashboard
replayed the same three exact responses; the diagnostic moved from
normalized rule 339 to rule 509 at byte 50844 (UnsupportedSelector).
It admitted 59 rules rather than 46, and proved absence for 441 rather
than 291. It still returned zero frame bytes. The separately restored
Three.js scripts-disabled background was reproduced exactly on the same
final renderer; no new site with meaningful visual content rendered.

## Reproduce the recovered reference

Use the exact stylesheet at the upstream commit recorded in the report,
the original local v17 archived HTML, and the pinned Chromium Headless
Shell. From the browser project workspace:

    python3 -B three-pair.py --project "$PWD" --dashboard-tool "$V82_DASHBOARD_TOOL" \
      --stylesheet "$THREE_PINNED_CSS" --renderer "$RENDERER" \
      --chromium "$PINNED_CHROMIUM" --out "$REPLAY_OUT"

The ordinary ten-site gate still receives the original top-level bytes,
not substitute inputs. Meaningful screenshots are only emitted for
working frame comparisons, and a rejection is not a visual match.

The separate Dashboard observations are read-only measurements on
the unchanged archive. They confirm genuine responsive overflow at
390 px (client 366, scroll width 387), unlike the 1280 px viewport.
The sole matching text input in .form-control has no rectangles in
both widths because its ancestor's full computed display is none.
That observation by itself does not certify any native pruning rule.

The separate authored datetime selector reference confirms both selector
spellings parse in Chromium. The date-and-time-value spelling painted
no change on the nine tested visible types; the datetime-edit positive
control visibly painted date, datetime-local, time, month and week only.
That is not permission to globally erase the former selector.

No pinned mobile ten-site capture was present. The original manifest
contains one Chromium PNG per URL and a single 1280×800 capture
configuration. Its former small scripted diagnostic is not a mobile
capture, and the 390 px Dashboard Chromium measurement above is
separate from the original site gate.
