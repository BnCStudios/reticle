const std = @import("std");
const face = @import("backend");
const regular = @embedFile("NotoSans-Regular.ttf");
const bold = @embedFile("NotoSans-Bold.ttf");
test "trusted face selection resolves weight 500 to actual Regular outlines and measured advances" {
    const both = try face.FontSet.init(regular, bold);
    const provider = both.provider();
    const reqs = [_]struct { f64, u32, u32 }{
        .{ 400, 1, 818 }, .{ 500, 1, 818 }, .{ 500.125, 2, 883 }, .{ 700, 2, 883 },
    };
    for (reqs) |req| {
        const found = provider.resolve(provider.ctx, .{ .family = null, .font_px = 20, .weight = req[0], .text = "A" }).?;
        try std.testing.expectEqual(req[1], found.face_id);
        try std.testing.expectEqual(req[2], found.advances_64['A' - 32]);
        const real = both.faceAt(found.face_id).?;
        var path: [1024]face.Segment = undefined;
        try std.testing.expect((try real.outlines.glyphSegments(try real.glyph('A'), &path)).len > 0);
    }
    const one = try face.FontSet.init(regular, null);
    const only = one.provider();
    try std.testing.expectEqual(null, only.resolve(only.ctx, .{ .family = null, .font_px = 20, .weight = 700, .text = "A" }));
    try std.testing.expectEqual(null, only.resolve(only.ctx, .{ .family = null, .font_px = 20, .weight = 500.125, .text = "A" }));
    try std.testing.expectEqual(@as(u32, 1), only.resolve(only.ctx, .{ .family = null, .font_px = 20, .weight = 500, .text = "A" }).?.face_id);
    try std.testing.expectEqual(null, only.resolve(only.ctx, .{ .family = null, .font_px = 20, .weight = std.math.nan(f64), .text = "A" }));
}
