const std = @import("std");
const step = @import("step");
const heights = [_]u32{ 48, 31, 36, 61, 20, 89, 25, 91, 48, 17, 64, 37, 51, 49, 43, 25, 54, 87 };
fn native(_: *const anyopaque, s: step.Source, _: u32) ?u32 {
    return 64 * heights[s.id - 1];
}
test "authored row replay" {
    var marker: u8 = 0;
    for ([_]u32{ 768, 1024, 1280 }) |viewport| {
        const wide = viewport >= 1024;
        const width: u32 = if (wide) 864 * 64 + @as(u32, if (viewport == 1280) 7 else 0) else 624 * 64;
        var source: [18]step.Source = undefined;
        for (&source, 0..) |*m, i| m.* = .{
            .id = @intCast(i + 1),
            .role = @fromBackingInt(@intCast(i % 3)),
            .authored = switch (i % 3) {
                0 => .auto,
                1 => .{ .span = if (wide) 2 else 5 },
                else => if (wide) .{ .span = 3 } else .full,
            },
            .badge_intrinsic_inline = if (i % 3 == 0) 28 * 64 else null,
            .margins = if (i % 3 == 2 and !wide) .{ .start = 11 * 64, .end = 5 * 64, .before = 3 * 64, .after = 7 * 64 } else .{},
        };
        var got: [18]step.Item = undefined;
        const result = try step.format(.{ .inline_size = width, .column_gap = 24 * 64, .row_gap = if (wide) 40 * 64 else 0, .mode = if (wide) .adjacent else .full_tail }, &source, .{ .ctx = &marker, .at = native }, &got);
        std.debug.print("GRID {d} {d} {d}\n", .{ viewport, width, result.block_size });
        for (got) |item| std.debug.print("CELL {d} {d} {d} {d}\n", .{ item.used.x, item.used.y, item.used.width, item.used.height });
    }
}
