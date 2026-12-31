//! The allocator of safe builds of the scaling benchmark. It finds memory that is never freed, and
//! memory that is freed twice or with another size. `DebugAllocator` only logs the latter and goes
//! on, so a program that uses this must have `log` as its `logFn`.

const std = @import("std");

/// How many errors of the allocator were logged since the last `finish`.
var errors: std.atomic.Value(u32) = .init(0);
/// A point can leak millions of blocks. The first few say enough.
const max_logged = 8;

pub const Checked = struct {
    debug: std.heap.DebugAllocator(.{ .stack_trace_frames = 0, .safety = true }) = .init,

    pub fn allocator(self: *Checked) std.mem.Allocator {
        return self.debug.allocator();
    }

    /// Ends the allocator. Returns what was wrong with the use of its memory, or null.
    pub fn finish(self: *Checked) ?[]const u8 {
        // The search for leaks logs errors too.
        const is_misused = errors.load(.monotonic) > 0;
        const check = self.debug.deinit();
        errors.store(0, .monotonic);
        if (is_misused) return "memory was freed twice or with another size";
        return if (check == .leak) "memory was never freed" else null;
    }
};

pub fn log(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    if (level == .err and scope == .DebugAllocator and errors.fetchAdd(1, .monotonic) >= max_logged) return;
    std.log.defaultLog(level, scope, format, args);
}
