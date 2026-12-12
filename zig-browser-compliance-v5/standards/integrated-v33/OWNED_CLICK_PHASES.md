# Owned click phases

The digest-pinned journey accepts one authored anchor. When the existing
current-frame click or semantic activation resolves that exact anchor, the
host follows its parsed parent IDs and appends the document. It dispatches
capture from document to target, then the target's noncapture listeners and
bubbling up to document before resolving the live href. No DOM IDs or
destinations come from the activation caller; the existing roster and path
checks still apply.

The sealed realm accepts zero-argument authored click arrows on supported
elements and the document, with no third argument or an explicit boolean.
Listener identity is its callback, target and capture flag. A listener
registered during one invocation cannot join that invocation but is
visible to a later phase or target. The realm does not supply an Event
object, currentTarget, explicit propagation controls, cancellation, listener
option objects, synthetic dispatch, or Window. The existing fail-closed
model still preserves the committed frame and consumes a failed owned
activation. No broader script or URL authority is introduced.

Run `trace-owned-click-phases` from `zig-browser-test-profile-v8`. The trace
uses the same authored HTML/CSS, resource roster and normal sandboxed pinned
Chromium. It compares visible action, computed link color and geometry, live
destination, full loopback request order and history after coordinate clicks
and semantic activations. Authored scripts choose between two distinct pinned
destinations based on the observed listener sequence, so a mismatch cannot
pass merely by rendering the initial frame. Failed stale, off-anchor and
unknown-action requests do not dispatch. This earns no site or standards credit.
