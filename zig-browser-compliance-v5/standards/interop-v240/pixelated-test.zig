const std = @import("std");
const sample = @import("background_pixelated.zig");
const bg = sample.SamplingGeometry;
const png = @import("indexed_png.zig");
const asset: bg.Source = .{ .owner = 7, .parent = 4, .w = 90, .h = 160 };
const Shape = enum { cover, percent };
fn shape(which: Shape) !bg.Geometry {
    const scope: bg.Scope = .{
        .owner = 7,
        .parent = 4,
        .clip_owner = 7,
        // Chromium device paint origin observed and supplied by the
        // fixture; this module makes no CSS-to-device snapping decisions.
        .local_paint_box = switch (which) {
            .cover => .{ .x = 0, .y = 0, .w = 768 * 64, .h = 516 * 64 },
            .percent => .{ .x = 40 * 64, .y = 0, .w = 1220 * 64, .h = 323 * 64 },
        },
        .uniform_circular_radius = if (which == .cover) 0 else 16 * 64,
        .no_repeat = true,
        .scroll_attachment = true,
        .same_resolved_positioning_and_clip_boxes = true,
    };
    return bg.resolve(scope, asset, switch (which) {
        .cover => .cover_center,
        .percent => .{ .intrinsic_independent_percent = .{
            .width = .{ .numerator = 3, .denominator = 5 },
            .height = .{ .numerator = 1, .denominator = 1 },
            .align_inline_end = true,
            .align_block_end = false,
        } },
    });
}
fn compare(comptime which: Shape, raw: []const u8, expected: []const u8) !void {
    const image = try png.decodeRgb8(raw, std.testing.allocator);
    defer image.free(std.testing.allocator);
    const g = try shape(which);
    const x_lo: i32 = if (which == .cover) 18 else 547;
    const x_hi: i32 = if (which == .cover) 750 else 1240;
    const y_hi: i32 = if (which == .cover) 498 else 305;
    var index: usize = 0;
    var y: i32 = 18;
    while (y < y_hi) : (y += 7) {
        var x = x_lo;
        while (x < x_hi) : (x += 7) {
            const actual = try sample.sampleOpaqueInterior(g, image, x * 64, y * 64, 64);
            try std.testing.expectEqualSlices(u8, expected[index..][0..3], &actual);
            index += 3;
        }
    }
    try std.testing.expectEqual(expected.len, index);
}
test "native pixelated samples match Chromium independently snapped cover and percent fixtures" {
    try compare(.cover, @embedFile("meta-gradient.png"), @embedFile("cover-light.rgb"));
    try compare(.cover, @embedFile("meta-gradient-dark.png"), @embedFile("cover-dark.rgb"));
    try compare(.percent, @embedFile("meta-gradient.png"), @embedFile("percent-light.rgb"));
    try compare(.percent, @embedFile("meta-gradient-dark.png"), @embedFile("percent-dark.rgb"));
}
test "rounded clips and opaque source scope refuse unsampled edge and foreign bounds" {
    const a = std.testing.allocator;
    const im = try png.decodeRgb8(@embedFile("meta-gradient.png"), a);
    defer im.free(a);
    const g = try shape(.percent);
    const hold = error.UnprovedPixelatedBackgroundSample;
    try std.testing.expectError(hold, sample.sampleOpaqueInterior(g, im, 1259 * 64, 0, 64));
    try std.testing.expectError(hold, sample.sampleOpaqueInterior(g, im, 527 * 64, 100 * 64, 64));
    try std.testing.expectError(hold, sample.sampleOpaqueInterior(g, im, 626 * 64, 100 * 64, 31));
    var foreign = im;
    foreign.width = 89;
    try std.testing.expectError(hold, sample.sampleOpaqueInterior(g, foreign, 626 * 64, 100 * 64, 64));
}
