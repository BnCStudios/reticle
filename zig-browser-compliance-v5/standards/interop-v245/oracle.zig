//! Staged positive controls; image and RGB witnesses are never product inputs.
const std = @import("std");
const png = @import("indexed_png.zig");
const q4 = @import("background_q4.zig");

test "four pinned Chromium auto RGB controls match byte-for-byte using explicit interior crop" {
    @setFloatMode(.strict);
    const a = std.testing.allocator;
    const asset = [_][]const u8{ @embedFile("meta-gradient.png"), @embedFile("meta-gradient-dark.png") };
    const reference = [_][2][]const u8{
        .{ @embedFile("cover-light-auto.rgb"), @embedFile("percent-light-auto.rgb") },
        .{ @embedFile("cover-dark-auto.rgb"), @embedFile("percent-dark-auto.rgb") },
    };
    const h64: i32 = 768 * 64 * 160 / 90;
    const phase: i32 = (h64 - 516 * 64) / 2;
    const forward: f32 = @as(f32, @floatFromInt(h64)) / 64.0 / 160.0;
    const cover_rect: q4.SourceRect = .{ .x = 0, .y = (@as(f32, @floatFromInt(phase)) / 64.0) / forward, .width = 90, .height = 516 / forward };
    const cases = [_]struct {
        tile: q4.DeviceTile,
        crop: ?q4.SourceRect,
        xlo: i32,
        xhi: i32,
        yhi: i32,
    }{
        .{ .tile = .{ .x = 0, .y = 0, .width = 768, .height = 516 }, .crop = cover_rect, .xlo = 18, .xhi = 750, .yhi = 498 },
        .{ .tile = .{ .x = 528, .y = 0, .width = 732, .height = 323 }, .crop = null, .xlo = 547, .xhi = 1240, .yhi = 305 },
    };
    var samples: usize = 0;
    for (asset, reference) |body, refs| {
        const im = try png.decodeRgb8(body, a);
        defer im.free(a);
        for (cases, refs) |c, ref| {
            var n: usize = 0;
            var y: i32 = 18;
            while (y < c.yhi) : (y += 7) {
                const span: q4.Span = .{ .image = im, .tile = c.tile, .first_x = c.tile.x, .row_y = y, .source_rect = c.crop };
                var x: i32 = c.xlo;
                while (x < c.xhi) : (x += 7) {
                    try std.testing.expect(n + 3 <= ref.len);
                    const rgb = try span.sampleInterior(x);
                    try std.testing.expectEqualSlices(u8, ref[n..][0..3], &rgb);
                    n += 3;
                    samples += 1;
                }
            }
            try std.testing.expectEqual(ref.len, n);
        }
    }
    try std.testing.expectEqual(@as(usize, 22608), samples);
}

