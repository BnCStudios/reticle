Independent follow-up after the recovered sticky lane. The two-file patch
depends on the sticky intake change; apply it only after that patch.
verify.py compares 12 complete native RGB captures against pinned
Chromium: three viewport widths, negative/signed/asymmetric and positive
margins, wrapping/draw order, and exact child sizing against the actual row
width. The auto width equation borrows physical gutter from independently
resolved parent padding without crossing its border. Four unsupported
controls refuse with zero output. Layout units 70/70; intake units 217/217.

The exact two-sheet Desktop Dashboard advances from UnsupportedFlexContainer
to UnsupportedFlexItem, still no partial frame. A diagnostic-only replay
names the first actual nested offcanvas div within .sidebar rather than a
sizing margin. That flex-item subtree needs a separate formatting-context
owner and width → descendant height → row cross-size dependency; it is
not safe to skip or flatten merely because the mobile version can be closed.
