//! Root physical scrolling for the pinned Chromium desktop DPR 1 profile.
//! Only consume a *proved* root scrolling-area end in layout px64; this
//! does not infer which elements contribute or permit nested scrollports.
const std = @import("std");
const unit = 64;
pub const max_end_64 = 16_777_216 * unit;

pub const Range = struct { scrolling_height: u32, max_scroll_y: u32 };

pub fn pinnedDpr1(end_64: i64, viewport_height: u32) !Range {
    if (end_64 < 0 or end_64 > max_end_64 or viewport_height == 0 or viewport_height > 4096)
        return error.UnsupportedRootScrollExtent;
    // Blink's positive scrolling extent at whole device scale rounds to
    // nearest CSS px, half upward. Its actual effective offset also lands
    // on that integer (the marker geometry, not just ScrollY, was checked).
    const root_height: u32 = @intCast(@divTrunc(end_64 + unit / 2, unit));
    const scrolling_height = @max(viewport_height, root_height);
    return .{ .scrolling_height = scrolling_height, .max_scroll_y = scrolling_height - viewport_height };
}

test "DPR1 exact half-step, max signed range and default viewport minimum" {
    for ([_]u32{ 0, 1, 15, 31, 32, 33, 49, 63 }) |r| {
        const height: u32 = if (r < 32) 187 else 188;
        try std.testing.expectEqual(Range{ .scrolling_height = height, .max_scroll_y = height - 60 }, try pinnedDpr1(187 * unit + r, 60));
    }
    try std.testing.expectEqual(Range{ .scrolling_height = 708, .max_scroll_y = 228 }, try pinnedDpr1(707 * unit + 50, 480));
    try std.testing.expectEqual(Range{ .scrolling_height = 800, .max_scroll_y = 0 }, try pinnedDpr1(707 * unit + 50, 800));
    try std.testing.expectEqual(Range{ .scrolling_height = 16_777_216, .max_scroll_y = 16_777_215 }, try pinnedDpr1(max_end_64, 1));
    try std.testing.expectError(error.UnsupportedRootScrollExtent, pinnedDpr1(-1, 60));
    try std.testing.expectError(error.UnsupportedRootScrollExtent, pinnedDpr1(max_end_64 + 1, 60));
    try std.testing.expectError(error.UnsupportedRootScrollExtent, pinnedDpr1(max_end_64, 0));
}
