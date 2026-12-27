const std = @import("std");
const js_mod = @import("js");
const engine_mod = @import("../engine.zig");
const fetch_mod = @import("../fetch.zig");
const lifecycle_mod = @import("../devtools/lifecycle.zig");

const BrowserEngine = engine_mod.BrowserEngine;

/// A page clock further ahead than this was set back by the user.
const max_ahead_ms = 1_000;

pub fn activeRafCount(self: *const BrowserEngine) usize {
    return self.state.timers.activeRafCount();
}

/// The wall clock that scripts, cookies and records see. The virtual machine of
/// the document holds it.
pub fn epochMs(self: *const BrowserEngine) i64 {
    return self.state.js.inner.nowMs();
}

/// Sets the wall clock without letting timers run, and drops the cookies that
/// are too old by then.
pub fn setEpochMs(self: *BrowserEngine, epoch_ms: i64) void {
    self.state.js.setNowMs(epoch_ms);
    noteEpoch(self);
}

fn noteEpoch(self: *BrowserEngine) void {
    const st = self.state;
    const epoch_s = @divFloor(self.epochMs(), std.time.ms_per_s);
    if (epoch_s == st.epoch_s) return;
    st.epoch_s = epoch_s;
    st.cookies.purgeExpired(epoch_s);
}

/// Timers and the wall clock move together, so that a page sees one time. With a
/// real clock both are there already, as they are for a timer that is late because the
/// last tick had too many.
fn moveTimeline(self: *BrowserEngine, to_ms: u64) void {
    const st = self.state;
    const passed_ms = to_ms -| st.timers.now_ms;
    st.timers.now_ms += passed_ms;
    st.js.advanceNowMs(std.math.lossyCast(i64, passed_ms));
    noteEpoch(self);
}

/// Brings a page back to the time of the computer, which may have slept or been set.
/// Two clocks never round alike: for a small difference time does not run backwards.
pub fn followClock(self: *BrowserEngine) void {
    const clock = self.state.options.clock orelse return;
    const real_ms = clock.epochMs();
    const page_ms = self.epochMs();
    if (real_ms > page_ms or real_ms < page_ms -| max_ahead_ms) self.setEpochMs(real_ms);
}

pub fn stepAnimationFrame(self: *BrowserEngine) !usize {
    const st = self.state;
    st.timers.catchUp();
    const frame_ms = @max(st.timers.next_frame_ms, st.timers.now_ms +| st.timers.frame_interval_ms);
    return self.tickTimers(frame_ms -| st.timers.now_ms);
}

/// How long until the page has something to do that no host brings: a timer, a frame or an answer that
/// waits. Null when there is nothing.
pub fn nextDueMs(self: *const BrowserEngine) ?u64 {
    const st = self.state;
    const never = std.math.maxInt(u64);
    var due = st.fetch.nextAsyncDueMs(never) orelse never;
    for (st.timers.entries.items) |*timer| if (!timer.cancelled) {
        due = @min(due, timer.due_ms);
    };
    if (st.timers.nextRafDueMs(never)) |frame| due = @min(due, frame);
    return if (due == never) null else due -| st.timers.nowMs();
}

/// Runs what is due `ms` from now. With a real clock that is 0: it knows what passed.
pub fn tickTimers(self: *BrowserEngine, ms: u64) !usize {
    const st = self.state;
    st.timers.catchUp();
    followClock(self);
    const target_ms = st.timers.now_ms +| ms;
    const doc_id = st.current_doc_id;
    var fired: usize = 0;
    try self.fireTextEvents();
    try self.updateFiles();
    try self.requestNearImages();

    while (fired < st.timers.max_fires_per_tick) {
        // A callback may have asked to leave. The new document starts its own timeline.
        try self.flushPendingNavigation();
        if (st.current_doc_id != doc_id) return fired;
        try lifecycle_mod.noteNetwork(self);

        if (try self.runNextLoad()) {
            try self.finishWhenLoaded();
            fired += 1;
            continue;
        }

        // Find earliest due timestamp across timers, fetch async events, and rAF frames.
        var next_timer_due: ?u64 = null;
        for (st.timers.entries.items) |e| {
            if (!e.cancelled and e.due_ms <= target_ms) {
                next_timer_due = if (next_timer_due) |b| @min(b, e.due_ms) else e.due_ms;
            }
        }
        const next_fetch_due = st.fetch.nextAsyncDueMs(target_ms);
        const next_raf_due = st.timers.nextRafDueMs(target_ms);

        if (next_timer_due == null and next_fetch_due == null and next_raf_due == null) break;

        const run_fetch = next_fetch_due != null and
            (next_timer_due == null or next_fetch_due.? <= next_timer_due.?) and
            (next_raf_due == null or next_fetch_due.? <= next_raf_due.?);
        if (run_fetch) {
            const due_ms = next_fetch_due.?;
            moveTimeline(self, due_ms);
            st.js.resetInstructionCount();
            if (st.bridge.fetch_host) |*fh| {
                fetch_mod.processNext(fh, due_ms) catch |err| try self.noteScriptFailure("fetch", err);
            }
            fired += 1;
            st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
            continue;
        }

        const run_raf = next_raf_due != null and
            (next_timer_due == null or next_raf_due.? < next_timer_due.?);
        if (run_raf) {
            const frame_ms = next_raf_due.?;
            moveTimeline(self, frame_ms);
            const budget = st.timers.max_fires_per_tick - fired;
            const batch = try st.timers.takeRafBatchAlloc(st.allocator, frame_ms, budget);
            defer st.allocator.free(batch);
            const record = st.js.inner.hold(&batch);
            st.js.inner.holds = &record;
            defer st.js.inner.holds = record.outer;
            for (batch) |raf| {
                if (fired >= st.timers.max_fires_per_tick) break;
                st.js.resetInstructionCount();
                const ts_val: js_mod.Value = .{ .number = @floatFromInt(frame_ms) };
                _ = st.js.inner.callVisible(raf.callback, .undefined, &.{ts_val}) catch |err| try self.noteScriptFailure("rAF", err);
                st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
                fired += 1;
            }
            continue;
        }

        const next = st.timers.popNextDue(target_ms) orelse break;
        moveTimeline(self, next.due_ms);

        st.js.resetInstructionCount();
        _ = st.js.inner.callVisible(next.callback, .undefined, &.{}) catch |err| try self.noteScriptFailure("timer", err);
        st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
        fired += 1;
    }

    try self.flushPendingNavigation();
    if (st.current_doc_id != doc_id) return fired;
    try self.fireTextEvents();
    if (st.current_doc_id != doc_id) return fired;
    moveTimeline(self, target_ms);
    st.timers.compact();
    try lifecycle_mod.noteNetwork(self);
    return fired;
}
