# Native browser events

This dependency-free Zig module implements a bounded subset of synchronous tree
event dispatch and an optional FIFO. It is not the full DOM event model. The
executable is a controlled three-node fixture, not physical input delivery.

    zig build audit --summary all
    zig build audit -Doptimize=ReleaseSafe --summary all
    zig build
    zig-out/bin/zig-browser-events journey
    zig-out/bin/zig-browser-events quiet
    zig-out/bin/zig-browser-events rollback

The CLI uses only Zig's standard library at runtime. Python is used only by the
subprocess test. The trace records event target and current target independently
and distinguishes capture, target (capture before non-capture), and bubble.
Within each group listeners run in registration order. The stable listener
identity is node, event kind, listener ID, and capture flag. Once listeners
are removed after a successful dispatch. Ordinary propagation stop preserves
other listeners in the current group; immediate stop skips them. Nonbubbling
events still capture and reach the target. Prevention only affects cancelable
events, and is ignored for passive listeners. A result flag tells the caller
whether to apply a separate default action; the core does not perform one.

Use src/events.zig as a Zig module. Register nodes parent-first with
State.addNode; add registrations with State.addListener. A callback
takes (host, Context) and returns !Flow. Call State.dispatch for synchronous
delivery, or State.enqueue plus State.dispatchNext to deliver one queued
event at a time. An error leaves listener removals and FIFO state unpublished.
Stage host mutations separately and commit them only after success.
Callbacks must not reenter or modify the dispatcher's State.

Bounds are 64 nodes, depth 16, 128 listeners, and 32 queued events. No dynamic
allocation, asynchronous scheduling, shadow retargeting, mutation of the tree
or registrations during dispatch, or binding to arbitrary JavaScript handlers
is provided by this module. Unsupported fixture commands and over-capacity
inputs are rejected rather than guessed.
