const std = @import("std");
const cache = @import("../cache.zig");

const Fake = struct {
    var bytes: [4096]u8 = undefined;
    var fail_map: bool = false;
    var mapped: bool = false;
    var writing: bool = false;
    var attempts: usize = 0;

    pub fn map(_: usize) ![]u8 {
        attempts += 1;
        if (fail_map) return error.MapFailed;
        mapped = true;
        return &bytes;
    }

    pub fn beginWrite() void {
        writing = true;
    }

    pub fn endWrite() void {
        writing = false;
    }

    pub fn seal(_: []const u8) !void {
        try std.testing.expect(mapped and !writing);
        return error.ProtectFailed;
    }

    pub fn unmap(_: []const u8) void {
        mapped = false;
    }
};

test "disabled and private policies refuse before allocation" {
    var budget: cache.Budget = .{};
    Fake.attempts = 0;
    try std.testing.expectError(error.Disabled, cache.create(Fake, &budget, .{}));
    try std.testing.expectError(error.Disabled, cache.create(Fake, &budget, .{ .allow_jit = true, .is_private = true }));
    try std.testing.expectError(error.CacheFull, cache.create(Fake, &budget, .{ .allow_jit = true, .limit = 1 }));
    try std.testing.expectEqual(0, Fake.attempts);
}

test "mapping and protection failures roll back reservations" {
    if (cache.target == null) return error.SkipZigTest;
    var budget: cache.Budget = .{};
    Fake.fail_map = true;
    try std.testing.expectError(error.MapFailed, cache.create(Fake, &budget, .{ .allow_jit = true }));
    try std.testing.expectEqual(0, budget.used.load(.monotonic));
    Fake.fail_map = false;
    try std.testing.expectError(error.ProtectFailed, cache.create(Fake, &budget, .{ .allow_jit = true }));
    try std.testing.expect(!Fake.mapped and !Fake.writing);
    try std.testing.expectEqual(0, budget.used.load(.monotonic));
}

test "aggregate cache hard cap and overflow" {
    var budget: cache.Budget = .{};
    const max = std.math.maxInt(usize);
    const opts: cache.Options = .{};
    try std.testing.expectEqual(4 << 20, opts.limit);
    try budget.reserve(opts.limit, opts.limit);
    try std.testing.expectError(error.CacheFull, budget.reserve(1, opts.limit));
    try budget.reserve(12 << 20, max);
    try std.testing.expectError(error.CacheFull, budget.reserve(1, max));
    try std.testing.expectError(error.CacheFull, budget.reserve(max, max));
    try std.testing.expectError(error.CacheFull, budget.reserve(1, opts.limit));
    try std.testing.expectEqual(16 << 20, budget.used.load(.monotonic));
}
