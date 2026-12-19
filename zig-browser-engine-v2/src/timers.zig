const std = @import("std");
const js_v2 = @import("js_v2");

pub const TimerError = error{
    TimerLimitExceeded,
    OutOfMemory,
};

pub const TimerEntry = struct {
    id: u32,
    due_ms: u64,
    callback: js_v2.Value,
    cancelled: bool = false,
};

/// Deterministic virtual-clock task queue for `setTimeout` / `clearTimeout`.
pub const TimerQueue = struct {
    allocator: std.mem.Allocator,
    max_timers: usize,
    max_fires_per_tick: usize,
    now_ms: u64 = 0,
    next_id: u32 = 1,
    entries: std.ArrayList(TimerEntry) = .empty,

    pub fn init(allocator: std.mem.Allocator, max_timers: usize, max_fires_per_tick: usize) TimerQueue {
        std.debug.assert(max_timers > 0);
        std.debug.assert(max_fires_per_tick > 0);
        return .{
            .allocator = allocator,
            .max_timers = max_timers,
            .max_fires_per_tick = max_fires_per_tick,
        };
    }

    pub fn deinit(self: *TimerQueue) void {
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *TimerQueue) void {
        self.entries.clearRetainingCapacity();
        self.now_ms = 0;
        self.next_id = 1;
    }

    pub fn activeCount(self: *const TimerQueue) usize {
        var n: usize = 0;
        for (self.entries.items) |e| {
            if (!e.cancelled) n += 1;
        }
        return n;
    }

    pub fn schedule(self: *TimerQueue, callback: js_v2.Value, delay_ms: u64) TimerError!u32 {
        if (self.activeCount() >= self.max_timers) return error.TimerLimitExceeded;
        const id = self.next_id;
        self.next_id +%= 1;
        if (self.next_id == 0) self.next_id = 1;

        try self.entries.append(self.allocator, .{
            .id = id,
            .due_ms = self.now_ms +| delay_ms,
            .callback = callback,
            .cancelled = false,
        });
        return id;
    }

    pub fn cancel(self: *TimerQueue, id: u32) bool {
        for (self.entries.items) |*e| {
            if (e.id == id and !e.cancelled) {
                e.cancelled = true;
                return true;
            }
        }
        return false;
    }

    /// Pops the earliest due timer (`due_ms <= target_ms`), breaking ties by lowest `id`.
    pub fn popNextDue(self: *TimerQueue, target_ms: u64) ?TimerEntry {
        var best_idx: ?usize = null;
        for (self.entries.items, 0..) |e, i| {
            if (e.cancelled or e.due_ms > target_ms) continue;
            if (best_idx) |bi| {
                const best = self.entries.items[bi];
                if (e.due_ms < best.due_ms or (e.due_ms == best.due_ms and e.id < best.id)) {
                    best_idx = i;
                }
            } else {
                best_idx = i;
            }
        }
        const idx = best_idx orelse return null;
        const entry = self.entries.items[idx];
        self.entries.items[idx].cancelled = true;
        return entry;
    }

    pub fn compact(self: *TimerQueue) void {
        var write_idx: usize = 0;
        for (self.entries.items) |e| {
            if (!e.cancelled) {
                self.entries.items[write_idx] = e;
                write_idx += 1;
            }
        }
        self.entries.items.len = write_idx;
    }
};
