# Owned click cancellation

The closed, digest-pinned initial route may explicitly opt in with
`--owned-click-event`. Existing routes retain their original capability and
still reject callbacks with event parameters when the option is absent.
The new profile accepts arrows with at most one parameter and supplies
the same owned object through the current activation's phases. It supports
`type`, `target`, `currentTarget`, `eventPhase`, `bubbles`, `cancelable`,
`defaultPrevented`, and correctly branded `preventDefault()`. Older handles
cannot affect an ongoing activation; post-dispatch use is outside the profile.
There is no synthetic dispatch, arbitrary event registration, window, options
object, or explicit propagation control.

When the default link action is canceled and no projected label or href
changes, the revision advances, the frame and history remain unchanged,
and the realm retains JS state for the next independent activation. There
is no destination resolution or fetch on a canceled turn. A cancellation
with a changed projected label or href reruns the ordinary painter on the
same authenticated HTML/CSS, registered font inputs and newly staged
mutation, without doing I/O. It publishes only when the whole new frame
and its action map certify together. A failed repaint keeps the previous
frame and history and consumes the realm rather than letting the user
dispatch again against stale displayed geometry.

`trace-owned-cancel-journey` verifies real clicks on the unchanged local
fixtures in pinned Chromium and the installed browser, with and without
a visible mutation. Each has a canceled click with no request, a second
click affected by retained JS state, and Back/Forward. The visible case
asserts exact action label, href, geometry and color and verifies that the
native SVG was repainted. It does not claim screenshot pixel parity. Native controls verify stale revisions, invalid event receivers
and cross-turn handles, unchanged old capability, and unpublished mutations.
The same set of pre-authorized static destination routes is used throughout.
This is not general Event or site compliance.
