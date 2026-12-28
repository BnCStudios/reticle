//! What a client hears of the document: `Page.lifecycleEvent` and the events that go with it.

const std = @import("std");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const contexts = @import("contexts.zig");
const frames = @import("frames.zig");
const page = @import("page.zig");
const Request = @import("request.zig").Request;

const State = @import("../engine/state.zig").EngineState;

pub const Step = enum { init, commit, DOMContentLoaded, load, networkAlmostIdle, networkIdle };

/// The network is idle when no more than so many requests were open for so long.
const idle_steps = [_]struct { Step, usize }{ .{ .networkAlmostIdle, 2 }, .{ .networkIdle, 0 } };
const idle_ms = 500;

pub const Lifecycle = struct {
    is_enabled: bool = false,
    /// When the document came to a step, in seconds. The empty document of the start has done all of them.
    reached: std.EnumArray(Step, ?f64) = .initFill(0),
    /// Since when few enough requests are open, for each of `idle_steps`.
    quiet_since: [idle_steps.len]?u64 = @splat(null),
};

/// Before the first event of a new document. Whether clients know of its request already.
pub fn begin(engine: *BrowserEngine) bool {
    const devtools = engine.state.devtools;
    const was_told = devtools.loader_next != null;
    if (!was_told) devtools.loader_last += 1;
    devtools.loader_seq = devtools.loader_next orelse devtools.loader_last;
    devtools.loader_next = null;
    devtools.lifecycle = .{ .is_enabled = devtools.lifecycle.is_enabled, .reached = .initFill(null) };
    return was_told;
}

/// `document.open` was called. Clients that set the content of a page wait for its steps to come again.
pub fn reopen(engine: *BrowserEngine) !void {
    const lifecycle = &engine.state.devtools.lifecycle;
    for ([_]Step{ .DOMContentLoaded, .load, .networkAlmostIdle, .networkIdle }) |step| lifecycle.reached.set(step, null);
    lifecycle.quiet_since = @splat(null);
    try reach(engine, .init);
}

/// The document is there, and none of its scripts has run.
pub fn committed(engine: *BrowserEngine) !void {
    const st = engine.state;
    try contexts.replace(engine);
    try reach(engine, .init);
    // A client hears of this step only from `setEnabled`.
    st.devtools.lifecycle.reached.set(.commit, seconds(st));
    if (st.devtools.page_enabled) {
        const origin = try contexts.originOf(engine);
        defer st.allocator.free(origin);
        try st.devtools.events.pushValue("Page.frameNavigated", .{ .frame = page.frameOf(st, origin), .type = "Navigation" });
    }
    try contexts.announce(&st.bridge);
}

/// Also for the document of a frame, of which clients hear less.
pub fn reach(engine: *const BrowserEngine, step: Step) !void {
    const st = engine.state;
    const now = seconds(st);
    if (!st.isPage()) {
        if (st.devtools.lifecycle.is_enabled) try tell(st, step, now);
        if (step == .load and st.devtools.page_enabled) try st.devtools.events.pushValue("Page.frameStoppedLoading", .{ .frameId = frames.nameOf(st.devtools, st.place.frame) });
        return;
    }
    st.devtools.lifecycle.reached.set(step, now);
    if (st.devtools.page_enabled) switch (step) {
        .DOMContentLoaded => try st.devtools.events.pushValue("Page.domContentEventFired", .{ .timestamp = now }),
        .load => try st.devtools.events.pushValue("Page.loadEventFired", .{ .timestamp = now }),
        else => {},
    };
    if (st.devtools.lifecycle.is_enabled) try tell(st, step, now);
    if (step == .load and st.devtools.page_enabled) try st.devtools.events.pushValue("Page.frameStoppedLoading", .{ .frameId = st.devtools.frame_id });
}

/// To be called whenever requests may have begun or ended, or time has passed.
pub fn noteNetwork(engine: *BrowserEngine) !void {
    const st = engine.state;
    const lifecycle = &st.devtools.lifecycle;
    if (lifecycle.reached.get(.load) == null or lifecycle.reached.get(.networkIdle) != null) return;
    const open = engine.openLoads() + engine.openFetches();
    for (idle_steps, &lifecycle.quiet_since) |idle, *since| {
        const step, const most = idle;
        if (lifecycle.reached.get(step) != null) continue;
        if (open > most) {
            since.* = null;
            continue;
        }
        if (since.* == null) since.* = st.timers.now_ms;
        if (st.timers.now_ms -| since.*.? >= idle_ms) try reach(engine, step);
    }
}

pub fn setEnabled(it: Request) ![]u8 {
    const st = it.engine.state;
    const lifecycle = &st.devtools.lifecycle;
    lifecycle.is_enabled = it.boolean("enabled") orelse return it.invalid("enabled: a boolean is required");
    if (!lifecycle.is_enabled) return it.done();
    // Chrome tells what has happened already, in this order.
    for ([_]Step{ .commit, .DOMContentLoaded, .load, .networkAlmostIdle, .networkIdle }) |step| {
        if (lifecycle.reached.get(step)) |when| try tell(st, step, when);
    }
    return it.done();
}

fn tell(st: *State, step: Step, when: f64) !void {
    try st.devtools.events.pushValue("Page.lifecycleEvent", .{
        .frameId = frames.nameOf(st.devtools, st.place.frame),
        .loaderId = page.loaderOf(st),
        .name = @tagName(step),
        .timestamp = when,
    });
}

fn seconds(st: *State) f64 {
    return @as(f64, @floatFromInt(st.timers.now_ms)) / std.time.ms_per_s;
}
