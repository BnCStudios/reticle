const std = @import("std");
const scoreboard = @import("scoreboard");

var memory: [1 << 20]u8 = undefined;

/// Number of rows in the scorecard, or -1 when it is refused.
export fn scoreboard_wpt_rows(bytes: [*]const u8, len: usize) callconv(.c) i64 {
    var fixed: std.heap.FixedBufferAllocator = .init(&memory);
    const result = scoreboard.build(fixed.allocator(), .{
        .commit = &@as([40]u8, @splat('0')),
        .wpt = .{ .name = "scorecard", .bytes = bytes[0..len] },
    }) catch return -1;
    return switch (result) {
        .board => |b| if (b.json(fixed.allocator())) |_| @intCast(b.rows.len) else |_| -1,
        .refused => -1,
    };
}
