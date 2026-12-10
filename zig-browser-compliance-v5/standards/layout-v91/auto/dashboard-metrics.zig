const std = @import("std");
const flex = @import("flex_advanced.zig");
const rows = [_][5]u32{
    .{ 375, 24000, 0, 24000, 128 },
    .{ 575, 36800, 0, 36800, 128 },
    .{ 576, 36864, 0, 36864, 128 },
    .{ 767, 49088, 0, 49088, 128 },
    .{ 768, 12288, 12288, 36864, 0 },
    .{ 991, 15856, 15856, 47568, 0 },
    .{ 992, 10581, 10582, 52906, 0 },
    .{ 1199, 12789, 12790, 63946, 0 },
    .{ 1200, 12800, 12800, 64000, 0 },
    .{ 1280, 13653, 13654, 68266, 0 },
    .{ 1399, 14922, 14923, 74613, 0 },
    .{ 1400, 14933, 14934, 74666, 0 },
    .{ 1600, 17066, 17067, 85333, 0 },
};
fn percent(width: u32, raw: f32) u32 {
    const basis: f32 = @floatFromInt(width * 64);
    return @intFromFloat(basis * raw / 100);
}
fn leaf(width: u32, height: u32, auto_before: bool) flex.Item {
    return .{
        .base = width,
        .inner_base = width -| (24 * 64),
        .min_main = 0,
        .max_main = 1000000,
        .cross = height,
        .cross_auto = false,
        .grow = 0,
        .shrink = 0,
        .order = 0,
        .main_before = 0,
        .main_after = 0,
        .cross_before = 0,
        .cross_after = 0,
        .auto_main_before = auto_before,
        .alignment_override = null,
    };
}

test "exact Dashboard archived breakpoints, native flex two-column positions" {
    for (rows) |r| {
        const width = r[0];
        const viewport = width * 64;
        const first: f32 = if (width < 768) 100 else if (width < 992) 25 else 16.66666667;
        const second: f32 = if (width < 768) 100 else if (width < 992) 75 else 83.33333333;
        // Above 575px the main has margin-inline-start:auto. Mobile has
        // a separate full-width line after a two-pixel collapsed sidebar.
        var slots: [2]flex.Slot = undefined;
        _ = try flex.place(&.{ leaf(percent(width, first), if (width < 768) 2 * 64 else 128, false), leaf(percent(width, second), 128, width >= 576) }, .{ .main = viewport, .cross = null, .wrap = true }, &slots);
        try std.testing.expectEqual(r[1], slots[0].main_size);
        try std.testing.expectEqual(r[2], slots[1].main);
        try std.testing.expectEqual(r[3], slots[1].main_size);
        try std.testing.expectEqual(r[4], slots[1].cross);
    }
}
