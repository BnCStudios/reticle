const std = @import("std");
const js_mod = @import("js");
const engine_mod = @import("../engine.zig");
const fetch_mod = @import("../fetch.zig");

const BrowserEngine = engine_mod.BrowserEngine;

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
pub fn setEpochMs(self: *BrowserEngine, epoch_ms: i64) !void {
    const st = self.state;
    st.js.setNowMs(epoch_ms);
    const epoch_s = @divFloor(epoch_ms, std.time.ms_per_s);
    if (epoch_s == st.epoch_s) return;
    st.epoch_s = epoch_s;
    const cookies = st.profile.cookies.count();
    st.profile.cookies.purgeExpired(epoch_s);
    if (st.profile.cookies.count() != cookies) try st.bridge.refreshDocumentCookie();
}

/// Timers and the wall clock move together, so that a page sees one time. They stay
/// where they are for a timer that is late, because the last tick had too many.
fn moveTimeline(self: *BrowserEngine, to_ms: u64) !void {
    const st = self.state;
    const passed_ms = to_ms -| st.timers.now_ms;
    st.timers.now_ms += passed_ms;
    try self.setEpochMs(self.epochMs() +| std.math.lossyCast(i64, passed_ms));
}

pub fn stepAnimationFrame(self: *BrowserEngine) !usize {
    const st = self.state;
    const frame_ms = @max(st.timers.next_frame_ms, st.timers.now_ms +| st.timers.frame_interval_ms);
    return self.tickTimers(frame_ms -| st.timers.now_ms);
}

pub fn tickTimers(self: *BrowserEngine, ms: u64) !usize {
    const st = self.state;
    const target_ms = st.timers.now_ms +| ms;
    const doc_id = st.current_doc_id;
    var fired: usize = 0;
    try self.fireTextEvents();

    while (fired < st.timers.max_fires_per_tick) {
        // A callback may have asked to leave. The new document starts its own timeline.
        try self.flushPendingNavigation();
        if (st.current_doc_id != doc_id) return fired;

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
            try moveTimeline(self, due_ms);
            try st.bridge.syncWrappersToDom();
            st.js.resetInstructionCount();
            if (st.bridge.fetch_host) |*fh| {
                const n = try fetch_mod.processAsyncAt(fh, due_ms);
                fired += if (n > 0) n else 1;
            }
            st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
            try st.bridge.syncWrappersToDom();
            continue;
        }

        const run_raf = next_raf_due != null and
            (next_timer_due == null or next_raf_due.? < next_timer_due.?);
        if (run_raf) {
            const frame_ms = next_raf_due.?;
            try moveTimeline(self, frame_ms);
            const budget = st.timers.max_fires_per_tick - fired;
            const batch = try st.timers.takeRafBatchAlloc(st.allocator, frame_ms, budget);
            defer st.allocator.free(batch);
            const record = st.js.inner.hold(&batch);
            st.js.inner.holds = &record;
            defer st.js.inner.holds = record.outer;
            for (batch) |raf| {
                if (fired >= st.timers.max_fires_per_tick) break;
                try st.bridge.syncWrappersToDom();
                st.js.resetInstructionCount();
                const ts_val: js_mod.Value = .{ .number = @floatFromInt(frame_ms) };
                _ = st.js.inner.callVisible(raf.callback, .undefined, &.{ts_val}) catch |err| try self.noteScriptFailure("rAF", err);
                st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
                try st.bridge.syncWrappersToDom();
                fired += 1;
            }
            continue;
        }

        const next = st.timers.popNextDue(target_ms) orelse break;
        try moveTimeline(self, next.due_ms);

        try st.bridge.syncWrappersToDom();
        st.js.resetInstructionCount();
        _ = st.js.inner.callVisible(next.callback, .undefined, &.{}) catch |err| try self.noteScriptFailure("timer", err);
        st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
        try st.bridge.syncWrappersToDom();
        fired += 1;
    }

    try self.flushPendingNavigation();
    if (st.current_doc_id != doc_id) return fired;
    try self.fireTextEvents();
    if (st.current_doc_id != doc_id) return fired;
    try moveTimeline(self, target_ms);
    st.timers.compact();
    return fired;
}
