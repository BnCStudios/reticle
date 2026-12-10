//! Sticky positioning for a physical, top-to-bottom block axis.
//! Caller proves plain block formatting, zero margins, known scrollport
//! geometry and a non-fragmented containing block. Coordinates use px64.
const std = @import("std");

pub const Interval = struct {
    start: i64,
    end: i64,
};

pub fn displacement(normal: Interval, containing: Interval, port: Interval, before: ?i64, after: ?i64) !i64 {
    if (normal.end < normal.start or containing.end < containing.start or port.end <= port.start or
        normal.start < containing.start or normal.end > containing.end) return error.UnsupportedStickyGeometry;
    if (before == null and after == null) return 0;
    const sticky_start = port.start + (before orelse 0);
    const sticky_end = @max(port.end - (after orelse 0), sticky_start + normal.end - normal.start);
    var shift: i64 = 0;
    if (before != null) shift = @max(0, sticky_start - normal.start);
    if (after != null) shift = @min(shift, sticky_end - normal.end);
    return std.math.clamp(shift, containing.start - normal.start, containing.end - normal.end);
}

test "sticky repositions independently of the block's in-flow placement" {
    const containing: Interval = .{ .start = 0, .end = 210 };
    const normal: Interval = .{ .start = 40, .end = 60 };
    try std.testing.expectEqual(0, try displacement(normal, containing, .{ .start = 0, .end = 120 }, 0, null));
    try std.testing.expectEqual(60, try displacement(normal, containing, .{ .start = 100, .end = 220 }, 0, null));
    try std.testing.expectEqual(150, try displacement(normal, containing, .{ .start = 195, .end = 315 }, 0, null));
    // An overflow:hidden intermediary's zero-offset padding box is instead
    // the port. A clip-only intermediary does not replace the outer port.
    try std.testing.expectEqual(0, try displacement(normal, containing, .{ .start = 0, .end = 210 }, 0, null));
}

test "end inset yields when a sticky box exceeds its view rectangle" {
    const containing: Interval = .{ .start = 0, .end = 300 };
    const normal: Interval = .{ .start = 75, .end = 175 };
    try std.testing.expectEqual(25, try displacement(normal, containing, .{ .start = 100, .end = 120 }, 0, 0));
    try std.testing.expectEqual(0, try displacement(normal, containing, .{ .start = 100, .end = 120 }, null, null));
    try std.testing.expectEqual(-25, try displacement(normal, containing, .{ .start = 0, .end = 150 }, null, 0));
}
