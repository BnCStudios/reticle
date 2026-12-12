# Guarded owned static root scroll

`--local-journey --owned-scroll` enables an explicit static-only route roster.
Every enrolled HTML document and its one linked CSS resource still needs the
existing host-pinned loopback path and digest. Script, click-event and parent
edge authorities cannot be combined with this profile. No authorization is
inferred from a source URL or action.

The ordinary source-owned layout and painter certify a narrow, flat static
normal-flow extent from the body, boxes, and physical lines. One opaque,
empty direct-body fixed rectangle with explicit integral dimensions and
insets can paint in the viewport without adding to the scroll range. Its
ancestry must prove the viewport containing block, and its horizontal band
must never overlap any actionable box. Nested scrolling, other positioned
content, unproved overflow, transforms and complex paint remain outside.
Frames and visible actions
are laid out together at the requested absolute root offset; previously held
HTML, sheet and fonts are reused, with no transport available during the
scroll. Recalculated range must equal the original certified range.

Send one command such as `{"command":"scroll","revision":1,"offset_y":340}`.
For a viewport-hit input, send a calibrated vertical pixel wheel delta:
`{"command":"wheel","revision":1,"x":30,"y":10,"delta_y":160}`.
The pointer must hit the current certified viewport. In this narrow profile
the root is the sole scroll target; a point over a link, the noninteractive
fixed decoration, or empty viewport all use that root. This host command
does not dispatch a JavaScript WheelEvent or model OS wheel units,
acceleration, momentum, horizontal input, pointer/hover state or chaining.
Signed offsets and relative deltas clamp to the certified range. A changed offset
publishes the new frame, hit map and offset with one new revision and without
altering navigation history. A no-op retains the revision. An error leaves
the old view intact; old revisions and offscreen actions cannot activate.
History reload still starts a fresh page at offset zero. This is not DOM
scroll-event, scroll-restoration, general fixed-position or scrolling spec
parity.

`trace-owned-scroll-journey` compares six Chromium viewports against the
installed Zig CLI and then clicks the genuinely clipped visible Middle link.
The three samples of that link keep one native action ID. The six offsets
include both clamp edges, plus a fixed-banner case with the same measured
actions. The same pages also compare real Chromium mouse wheel at points
over a link, the fixed banner and bare viewport; Zig clips its action map at
the observed offsets with no additional GETs. Invalid wheel points, mixed
fields and stale revisions leave the frame and map intact. Native paint has the same 80×28 solid rectangle at x=240, y=0
across all six offsets, matching Chromium's viewport rectangle and crop
color. This is not whole-frame pixel parity. The retained refusal controls
prove an overlapping, out-of-viewport or nonempty fixed candidate produces
no frame. Count the two initial GETs, none for
scroll, and two only for the activated destination. Back and Forward then
each reacquire the exact document/sheet, reset the root offset to zero,
and no older revision or now-hidden action may activate. This replay
matches Chromium only when its history explicitly sets scrollRestoration
to manual. A separate default Chromium trace restores the source to
offset 340, a documented divergence. These are authored evidence cases,
not website or WPT credit.
