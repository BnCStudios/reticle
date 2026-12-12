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
with a changed projected label or href fails closed and consumes the
realm: the previous committed frame is preserved but the profile does
not yet publish a repaint on a canceled turn. Legacy failure behavior is
unchanged.

`trace-owned-cancel-journey` verifies real clicks on the unchanged local
fixture in pinned Chromium and the installed browser, including a first
click with no request, a second click affected by retained JS state, and
Back/Forward. Native controls verify stale revisions, invalid event receivers
and cross-turn handles, unchanged old capability, and unpublished mutations.
The same set of pre-authorized static destination routes is used throughout.
This is not general Event or site compliance.
