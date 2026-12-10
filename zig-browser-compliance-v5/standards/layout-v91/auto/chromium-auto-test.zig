const std = @import("std");
const flex = @import("flex_advanced.zig");
const matrix = @import("chromium-auto-expected.zig").matrix;
test "native main-axis flex auto margins match pinned Chromium" {
    var mismatches: usize = 0;
    for (matrix) |r| {
        var children: [2]flex.Item = undefined;
        for (&children, 0..) |*item, i| item.* = .{
            .base = 128,
            .inner_base = 128,
            .min_main = 0,
            .max_main = 128,
            .cross = 64,
            .cross_auto = false,
            .grow = 0,
            .shrink = 0,
            .order = 0,
            .main_before = 0,
            .main_after = 0,
            .cross_before = 0,
            .cross_after = 0,
            .auto_main_before = r[2][i * 2 + @as(usize, @intFromBool(r[1]))],
            .auto_main_after = r[2][i * 2 + @as(usize, @intFromBool(!r[1]))],
            .alignment_override = null,
        };
        var actual: [2]flex.Slot = undefined;
        _ = try flex.place(&children, .{ .main = r[0], .cross = null, .wrap = true, .reverse = r[1], .justify = .end }, &actual);
        const got: [4]u32 = .{ actual[0].main, actual[0].cross, actual[1].main, actual[1].cross };
        if (!std.meta.eql(got, r[3])) {
            mismatches += 1;
            std.debug.print("case {any}, actual {any}\n", .{ r, got });
        }
    }
    try std.testing.expectEqual(@as(usize, 0), mismatches);
}
