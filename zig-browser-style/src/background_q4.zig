//! Narrow opaque RGB, integer-device-space, scale/translate scanline proof.
//! Placement and clip are caller-owned; not a default CSS sampling selector.
const std = @import("std");
const png = @import("indexed_png.zig");
const held = error.UnprovedQ4BackgroundSample;

pub const DeviceTile = struct { x: i32, y: i32, width: u32, height: u32 };

/// Source-edge coordinates in the already decoded opaque image.
/// A caller must independently prove clipping and CSS placement.
pub const SourceRect = struct { x: f32, y: f32, width: f32, height: f32 };

const Axis = struct {
    inverse: f32,
    shift: f32,
    lower: i32,
    upper: i32,

    fn full(source: u16, at: i32, size: u32) Axis {
        @setFloatMode(.strict);
        const inverse: f32 = @as(f32, @floatFromInt(source)) / @as(f32, @floatFromInt(size));
        return .{ .inverse = inverse, .shift = -@as(f32, @floatFromInt(at)) * inverse, .lower = 0, .upper = source };
    }

    fn crop(source: u16, at: f32, extent: f32, dest_at: i32, dest_size: u32) !Axis {
        @setFloatMode(.strict);
        if (!std.math.isFinite(at) or !std.math.isFinite(extent) or at < 0 or extent <= 0) return held;
        const end: f32 = at + extent;
        if (!std.math.isFinite(end) or end <= at or end > @as(f32, @floatFromInt(source))) return held;
        const low: f32 = @floor(at);
        const high: f32 = @ceil(end);
        if (high - low < 2) return held;
        const forward: f32 = @as(f32, @floatFromInt(dest_size)) / (end - at);
        if (!std.math.isFinite(forward) or forward <= 0) return held;
        const t: f32 = (@as(f32, @floatFromInt(dest_at)) - at * forward) + low * forward;
        const inverse: f32 = 1.0 / forward;
        const shift: f32 = -t * inverse;
        if (!std.math.isFinite(shift) or !std.math.isFinite(inverse) or inverse <= 0 or inverse > 256) return held;
        return .{ .inverse = inverse, .shift = shift, .lower = @intFromFloat(low), .upper = @intFromFloat(high) };
    }

    fn map(self: Axis, device: i32) !f32 {
        @setFloatMode(.strict);
        const n: f32 = (@as(f32, @floatFromInt(device)) + 0.5) * self.inverse + self.shift;
        if (!std.math.isFinite(n) or @abs(n) > 131072) return held;
        return n;
    }
};

pub const Span = struct {
    image: png.Image,
    tile: DeviceTile,
    // Start of the actual unbroken raster span, not the sampled test ROI.
    first_x: i32,
    row_y: i32,
    source_rect: ?SourceRect = null,

    pub fn sampleInterior(self: Span, x: i32) ![3]u8 {
        @setFloatMode(.strict);
        const im = self.image;
        const t = self.tile;
        if (t.width == 0 or t.height == 0 or t.width > 4096 or t.height > 4096 or
            @abs(t.x) > 32768 or @abs(t.y) > 32768 or im.width == 0 or im.height == 0 or
            im.width > 256 or im.height > 256 or im.pixels.len != @as(usize, im.width) * im.height)
            return held;
        if (self.first_x < t.x or x < self.first_x or self.row_y < t.y or
            @as(i64, x) >= @as(i64, t.x) + t.width or
            @as(i64, self.row_y) >= @as(i64, t.y) + t.height) return held;

        const ax = if (self.source_rect) |src| try Axis.crop(im.width, src.x, src.width, t.x, t.width) else Axis.full(im.width, t.x, t.width);
        const ay = if (self.source_rect) |src| try Axis.crop(im.height, src.y, src.height, t.y, t.height) else Axis.full(im.height, t.y, t.height);
        const first = try ax.map(self.first_x);
        const row = try ay.map(self.row_y);
        const one: f64 = 4294967296;
        const half: i64 = 2147483648;
        const first_fixed: i64 = @intFromFloat(@as(f64, first) * one);
        const step_fixed: i64 = @intFromFloat(@as(f64, ax.inverse) * one);
        const row_fixed: i64 = @intFromFloat(@as(f64, row) * one);
        const x4 = ((first_fixed + (@as(i64, x) - self.first_x) * step_fixed - half) >> 28) + @as(i64, ax.lower) * 16;
        const y4 = ((row_fixed - half) >> 28) + @as(i64, ay.lower) * 16;
        // Both interpolation cells must be inside the enclosing source crop.
        // No edge clamping, partial clip pixels, or nonopaque compositing.
        if (x4 < @as(i64, ax.lower) * 16 or y4 < @as(i64, ay.lower) * 16 or
            x4 >= @as(i64, ax.upper - 1) * 16 or y4 >= @as(i64, ay.upper - 1) * 16) return held;
        const ix: usize = @intCast(x4 >> 4);
        const iy: usize = @intCast(y4 >> 4);
        const fx: u32 = @intCast(x4 & 15);
        const fy: u32 = @intCast(y4 & 15);
        const a = im.pixels[iy * im.width + ix];
        const b = im.pixels[iy * im.width + ix + 1];
        const c = im.pixels[(iy + 1) * im.width + ix];
        const d = im.pixels[(iy + 1) * im.width + ix + 1];
        if (a[3] != 255 or b[3] != 255 or c[3] != 255 or d[3] != 255) return held;
        var out: [3]u8 = undefined;
        for (&out, 0..) |*channel, i| {
            const sum = @as(u32, a[i]) * (16 - fx) * (16 - fy) +
                @as(u32, b[i]) * fx * (16 - fy) +
                @as(u32, c[i]) * (16 - fx) * fy +
                @as(u32, d[i]) * fx * fy;
            channel.* = @intCast(sum >> 8);
        }
        return out;
    }
};

test "three verified device spans preserve full high contrast Chromium control digests" {
    var pixels = [_]png.Rgba{
        .{ 250, 1, 84, 255 },   .{ 61, 155, 201, 255 }, .{ 175, 16, 98, 255 },
        .{ 12, 230, 192, 255 }, .{ 210, 37, 0, 255 },   .{ 6, 85, 253, 255 },
        .{ 160, 76, 213, 255 }, .{ 3, 200, 64, 255 },   .{ 245, 30, 110, 255 },
    };
    const im: png.Image = .{ .width = 3, .height = 3, .pixels = &pixels };
    const controls = [_]struct { t: DeviceTile, hex: []const u8 }{
        .{ .t = .{ .x = 4, .y = 5, .width = 129, .height = 127 }, .hex = "2643aaa0e12c69498fd658c00acbf9315b5db56324cd2774e81b1559d72a534c" },
        .{ .t = .{ .x = 4, .y = 5, .width = 130, .height = 129 }, .hex = "a7bb0ea7dc6acc348d25ec2bf8101b7b5e8eb264031b66772dd0e1a6e72d9b5b" },
        .{ .t = .{ .x = 5, .y = 6, .width = 129, .height = 127 }, .hex = "72927030fee19e2dfaf9410f8039583329aaaf1442c7d69f468e01f5e3291776" },
    };
    for (controls) |c| {
        var hash = std.crypto.hash.sha2.Sha256.init(.{});
        for (30..105) |y| {
            const span: Span = .{ .image = im, .tile = c.t, .first_x = c.t.x, .row_y = @intCast(y) };
            for (30..105) |x| {
                const color = try span.sampleInterior(@intCast(x));
                hash.update(&color);
            }
        }
        var expected: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&expected, c.hex);
        try std.testing.expectEqual(expected, hash.finalResult());
    }
    const excluded: Span = .{ .image = im, .tile = controls[0].t, .first_x = 4, .row_y = 5 };
    try std.testing.expectError(held, excluded.sampleInterior(4));
}


test "explicit crop refuses non-finite, degenerate, outside, edge and alpha without clamping" {
    var pixels: [16]png.Rgba = @splat(.{ 1, 2, 3, 255 });
    const im: png.Image = .{ .width = 4, .height = 4, .pixels = &pixels };
    var span: Span = .{ .image = im, .tile = .{ .x = 5, .y = 0, .width = 36, .height = 36 }, .first_x = 5, .row_y = 18 };
    const invalid = [_]SourceRect{
        .{ .x = std.math.nan(f32), .y = 0, .width = 1, .height = 4 },
        .{ .x = 0, .y = 0, .width = std.math.inf(f32), .height = 4 },
        .{ .x = 0, .y = 0, .width = 0, .height = 4 },
        .{ .x = 3.25, .y = 0, .width = 1, .height = 4 },
        .{ .x = -1, .y = 0, .width = 3, .height = 4 },
    };
    for (invalid) |crop| {
        span.source_rect = crop;
        try std.testing.expectError(held, span.sampleInterior(20));
    }
    span.source_rect = .{ .x = 1.25, .y = 1.25, .width = 1.5, .height = 1.5 };
    try std.testing.expectError(held, span.sampleInterior(5));
    try std.testing.expectError(held, span.sampleInterior(39));
    try std.testing.expectEqual([3]u8{ 1, 2, 3 }, try span.sampleInterior(22));
    pixels[5][3] = 254;
    try std.testing.expectError(held, span.sampleInterior(22));
}
