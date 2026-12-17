# Native browser events

This dependency-free, freestanding Zig module implements a bounded subset of
synchronous tree event dispatch, a deterministic FIFO event queue, a bounded
microtask queue with explicit cancellation, and visible action parity across
`agent`, `pointer`, and `keyboard` modalities. It is not the full DOM event
model. The executable is a controlled three-node fixture, not physical input
delivery.

    zig build audit --summary all
    zig build audit -Doptimize=ReleaseSafe --summary all
    zig build freestanding
    zig-out/bin/zig-browser-events journey
    zig-out/bin/zig-browser-events quiet
    zig-out/bin/zig-browser-events rollback
    zig-out/bin/zig-browser-events microtask
    zig-out/bin/zig-browser-events parity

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

Use `src/events.zig` as a Zig module. Register nodes parent-first with
`State.addNode`; add registrations with `State.addListener`. Call
`State.dispatch` for synchronous delivery, `State.enqueue` + `State.dispatchNext`
or `State.dispatchDrain` for FIFO event delivery, or
`State.dispatchDrainWithMicrotasks` / `State.dispatchVisibleAction` to run
bounded microtask checkpoints between queued events with ID-based
(`cancelMicrotask`), node-based (`cancelMicrotasksForNode`), and turn-wide
(`cancelAllMicrotasks`) cancellation. An error or budget exhaustion leaves
listener removals, event FIFO, microtask queue, and generation unpublished.
Stage host mutations separately and commit them only after success.

Bounds are 64 nodes, depth 16, 128 listeners, 32 queued events, 32 queued
microtasks, and 64 microtask steps per turn. No dynamic allocation, arbitrary
page scripts, shadow retargeting, or mutation of the tree or registrations
during dispatch is provided by this module. Unsupported fixture commands and
over-capacity inputs are rejected rather than guessed.
