const std = @import("std");
const js_mod = @import("js");

pub const default_frame_interval_ms: u64 = 16;
pub const default_max_raf_callbacks: usize = 256;

pub const TimerError = error{
    TimerLimitExceeded,
    OutOfMemory,
};

/// A window, which can only cancel what is its own.
pub const Owner = u32;

pub const TimerEntry = struct {
    id: u32,
    due_ms: u64,
    interval_ms: ?u64 = null,
    /// The number of the window that asked for it.
    owner: Owner,
    callback: js_mod.Value,
    /// An array of what the callback gets, or undefined for nothing.
    arguments: js_mod.Value = .undefined,
    cancelled: bool = false,
};

pub const AnimationFrameEntry = struct {
    id: u32,
    owner: Owner,
    callback: js_mod.Value,
    cancelled: bool = false,
};

/// Deterministic virtual-clock task & animation frame queue for
/// `setTimeout` / `clearTimeout`, `setInterval` / `clearInterval`, and
/// `requestAnimationFrame` / `cancelAnimationFrame`.
pub const TimerQueue = struct {
    allocator: std.mem.Allocator,
    max_timers: usize,
    max_fires_per_tick: usize,
    max_raf_callbacks: usize = default_max_raf_callbacks,
    frame_interval_ms: u64 = default_frame_interval_ms,
    /// The time of the timer that runs. What a script does now is at `nowMs`.
    now_ms: u64 = 0,
    /// What comes on top of `now_ms`.
    since_now: js_mod.Since = .{},
    next_frame_ms: u64 = default_frame_interval_ms,
    next_id: u32 = 1,
    next_raf_id: u32 = 1,
    entries: std.ArrayList(TimerEntry) = .empty,
    raf_entries: std.ArrayList(AnimationFrameEntry) = .empty,
    /// Whether a frame is due although no callback waits for one.
    is_frame_asked: bool = false,

    pub fn init(allocator: std.mem.Allocator, max_timers: usize, max_fires_per_tick: usize) TimerQueue {
        std.debug.assert(max_timers > 0);
        std.debug.assert(max_fires_per_tick > 0);
        return .{
            .allocator = allocator,
            .max_timers = max_timers,
            .max_fires_per_tick = max_fires_per_tick,
        };
    }

    pub fn initWithRaf(
        allocator: std.mem.Allocator,
        max_timers: usize,
        max_fires_per_tick: usize,
        max_raf_callbacks: usize,
        frame_interval_ms: u64,
    ) TimerQueue {
        std.debug.assert(max_timers > 0);
        std.debug.assert(max_fires_per_tick > 0);
        std.debug.assert(max_raf_callbacks > 0);
        std.debug.assert(frame_interval_ms > 0);
        return .{
            .allocator = allocator,
            .max_timers = max_timers,
            .max_fires_per_tick = max_fires_per_tick,
            .max_raf_callbacks = max_raf_callbacks,
            .frame_interval_ms = frame_interval_ms,
            .next_frame_ms = frame_interval_ms,
        };
    }

    pub fn deinit(self: *TimerQueue) void {
        self.entries.deinit(self.allocator);
        self.raf_entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *TimerQueue) void {
        self.entries.clearRetainingCapacity();
        self.raf_entries.clearRetainingCapacity();
        self.now_ms = 0;
        self.since_now = .start(self.since_now.clock);
        self.next_frame_ms = self.frame_interval_ms;
        self.next_id = 1;
        self.next_raf_id = 1;
        self.is_frame_asked = false;
    }

    /// Cancels everything of a window. Also good while its timers run.
    pub fn clearOwner(self: *TimerQueue, owner: Owner) void {
        for (self.entries.items) |*e| if (e.owner == owner) {
            e.cancelled = true;
        };
        for (self.raf_entries.items) |*e| if (e.owner == owner) {
            e.cancelled = true;
        };
    }

    pub fn nowMs(self: *const TimerQueue) u64 {
        return self.now_ms +| self.since_now.ms();
    }

    pub fn nowUs(self: *const TimerQueue) u64 {
        return self.now_ms *| std.time.us_per_ms +| self.since_now.us();
    }

    /// Moves `now_ms` to the present.
    pub fn catchUp(self: *TimerQueue) void {
        self.now_ms +|= self.since_now.takeMs();
    }

    pub fn activeCount(self: *const TimerQueue) usize {
        var n: usize = 0;
        for (self.entries.items) |e| {
            if (!e.cancelled) n += 1;
        }
        return n;
    }

    pub fn activeRafCount(self: *const TimerQueue) usize {
        var n: usize = 0;
        for (self.raf_entries.items) |e| {
            if (!e.cancelled) n += 1;
        }
        return n;
    }

    /// Has the timer that was scheduled last call its callback with the elements of an array.
    pub fn giveArguments(self: *TimerQueue, arguments: js_mod.Value) void {
        self.entries.items[self.entries.items.len - 1].arguments = arguments;
    }

    fn allocTimerId(self: *TimerQueue) u32 {
        const id = self.next_id;
        self.next_id +%= 1;
        if (self.next_id == 0) self.next_id = 1;
        return id;
    }

    fn allocRafId(self: *TimerQueue) u32 {
        const id = self.next_raf_id;
        self.next_raf_id +%= 1;
        if (self.next_raf_id == 0) self.next_raf_id = 1;
        return id;
    }

    pub fn schedule(self: *TimerQueue, owner: Owner, callback: js_mod.Value, delay_ms: u64) TimerError!u32 {
        if (self.activeCount() >= self.max_timers) return error.TimerLimitExceeded;
        const id = self.allocTimerId();

        try self.entries.append(self.allocator, .{
            .id = id,
            .owner = owner,
            .due_ms = self.nowMs() +| delay_ms,
            .interval_ms = null,
            .callback = callback,
            .cancelled = false,
        });
        return id;
    }

    /// Schedules a repeating interval timer. `interval_ms == 0` is clamped to `1` ms
    /// so deterministic ticks never spin on zero-delay re-arms.
    pub fn scheduleInterval(self: *TimerQueue, owner: Owner, callback: js_mod.Value, interval_ms: u64) TimerError!u32 {
        if (self.activeCount() >= self.max_timers) return error.TimerLimitExceeded;
        const clamped = if (interval_ms == 0) 1 else interval_ms;
        const id = self.allocTimerId();

        try self.entries.append(self.allocator, .{
            .id = id,
            .owner = owner,
            .due_ms = self.nowMs() +| clamped,
            .interval_ms = clamped,
            .callback = callback,
            .cancelled = false,
        });
        return id;
    }

    pub fn cancel(self: *TimerQueue, owner: Owner, id: u32) bool {
        for (self.entries.items, 0..) |e, i| {
            if (e.id != id or e.owner != owner or e.cancelled) continue;
            _ = self.entries.orderedRemove(i);
            return true;
        }
        return false;
    }

    /// The next frame is after now, also when there was none for a while.
    fn alignFrame(self: *TimerQueue) void {
        const now_ms = self.nowMs();
        if (self.next_frame_ms <= now_ms) self.next_frame_ms = now_ms +| self.frame_interval_ms;
    }

    pub fn askForFrame(self: *TimerQueue) void {
        if (self.is_frame_asked) return;
        if (self.activeRafCount() == 0) self.alignFrame();
        self.is_frame_asked = true;
    }

    pub fn scheduleAnimationFrame(self: *TimerQueue, owner: Owner, callback: js_mod.Value) TimerError!u32 {
        if (self.activeRafCount() >= self.max_raf_callbacks) return error.TimerLimitExceeded;
        self.alignFrame();
        const id = self.allocRafId();
        try self.raf_entries.append(self.allocator, .{
            .id = id,
            .owner = owner,
            .callback = callback,
            .cancelled = false,
        });
        return id;
    }

    pub fn cancelAnimationFrame(self: *TimerQueue, owner: Owner, id: u32) bool {
        for (self.raf_entries.items, 0..) |e, i| {
            if (e.id != id or e.owner != owner or e.cancelled) continue;
            _ = self.raf_entries.orderedRemove(i);
            return true;
        }
        return false;
    }

    pub fn nextRafDueMs(self: *const TimerQueue, target_ms: u64) ?u64 {
        if (self.activeRafCount() == 0 and !self.is_frame_asked) return null;
        if (self.next_frame_ms <= target_ms) return self.next_frame_ms;
        return null;
    }

    /// Takes all currently queued non-cancelled animation frame callbacks for the
    /// current frame (up to `max_count`) and advances `next_frame_ms`. Callbacks
    /// scheduled while running this batch will run on the *next* frame.
    pub fn takeRafBatchAlloc(
        self: *TimerQueue,
        allocator: std.mem.Allocator,
        frame_ms: u64,
        max_count: usize,
    ) ![]AnimationFrameEntry {
        var out: std.ArrayList(AnimationFrameEntry) = .empty;
        errdefer out.deinit(allocator);

        var taken: usize = 0;
        for (self.raf_entries.items) |*e| {
            if (e.cancelled) continue;
            if (taken >= max_count) break;
            try out.append(allocator, e.*);
            e.cancelled = true;
            taken += 1;
        }
        self.compactRaf();
        self.is_frame_asked = false;
        self.next_frame_ms = frame_ms +| self.frame_interval_ms;
        return out.toOwnedSlice(allocator);
    }

    /// Pops the earliest due timer (`due_ms <= target_ms`), breaking ties by lowest `id`.
    /// For repeating interval timers, re-arms `due_ms += interval_ms` in place so a
    /// `clearInterval(id)` inside the callback cleanly cancels future firings.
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
        if (entry.interval_ms) |iv| {
            self.entries.items[idx].due_ms = entry.due_ms +| iv;
        } else {
            self.entries.items[idx].cancelled = true;
        }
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
        self.compactRaf();
    }

    fn compactRaf(self: *TimerQueue) void {
        var write_idx: usize = 0;
        for (self.raf_entries.items) |e| {
            if (!e.cancelled) {
                self.raf_entries.items[write_idx] = e;
                write_idx += 1;
            }
        }
        self.raf_entries.items.len = write_idx;
    }
};
