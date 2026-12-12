# Owned static viewport resize

The ordinary shipped JSON-lines journey supports
`{"command":"resize","revision":2,"width":380,"height":420}` only for an
authenticated static `--owned-scroll` owner. No page script, URL, load hook,
or new route authority participates in reflow. Dimensions use the existing
initial viewport limit (58–4096 by 1–4096 pixels).

Resize measures the new viewport with the held HTML and linked stylesheet,
then clamps the previous root scroll position against the certified new extent.
It publishes the viewport, offset, fragment paint and action map as one new
revision. The old revision and its actions aren't carried forward. Any refusal
keeps the prior client viewport, history, frame and action map. A same-size
operation preserves the revision. Subsequent page navigations/reloads use the
last committed viewport.

For a nonzero previous offset, a changed normal-flow vertical box or line
signature refuses with `UnsupportedOwnedViewportAnchoring`. The signature
tracks the source identity and source ranges, exact vertical geometry and
full flow extent, independent of clipping and fixed decoration. This is not a
general implementation of CSS scroll anchoring, transient focus, script resize
events, nested scrolling, browser zoom, or the visual viewport. The negative control captures actual
Chromium scroll anchoring: after a width-only resize that shortens an upstream
block, Chrome moves from y340 to y320, even though y340 is below the new y400
maximum. Zig refuses that transition without publishing.

The pinned Chromium gate uses the same loopback document and CSS as the
shipping command. At 450×240 the document is scrolled to y440. At 380×420 it
clamps to y260, the media query changes End's background and width from 120px
to 70px, its viewport top changes from y200 to y380, and the fixed decoration
keeps its position and fill. Chromium raster samples and native paint records
verify colors; visible link rectangles are compared exactly. The old physical
position and the half-open right edge miss. A click one pixel inside the new
right edge navigates and keeps the resized viewport. The GET sequence is HTML,
CSS, destination HTML, destination CSS, with no fetch for resize or refused
clicks. This test gives no original-site or Web Platform Test credit.
