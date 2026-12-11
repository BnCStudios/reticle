//! Narrow opaque RGB, integer-device-space, scale/translate scanline proof.
//! Placement and clip are caller-owned; not a default CSS sampling selector.
const std = @import("std");
const png = @import("indexed_png.zig");
const held = error.UnprovedQ4BackgroundSample;

pub const DeviceTile = struct { x: i32, y: i32, width: u32, height: u32 };

pub const Span = struct {
    image: png.Image,
    tile: DeviceTile,
    // Start of the actual unbroken raster span, not the sampled test ROI.
    first_x: i32,
    row_y: i32,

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

        const sx: f32 = @as(f32, @floatFromInt(im.width)) / @as(f32, @floatFromInt(t.width));
        const sy: f32 = @as(f32, @floatFromInt(im.height)) / @as(f32, @floatFromInt(t.height));
        const tx: f32 = -@as(f32, @floatFromInt(t.x)) * sx;
        const ty: f32 = -@as(f32, @floatFromInt(t.y)) * sy;
        const first = (@as(f32, @floatFromInt(self.first_x)) + 0.5) * sx + tx;
        const row = (@as(f32, @floatFromInt(self.row_y)) + 0.5) * sy + ty;
        const one: f64 = 4294967296;
        const half: i64 = 2147483648;
        const first_fixed: i64 = @intFromFloat(@as(f64, first) * one);
        const step_fixed: i64 = @intFromFloat(@as(f64, sx) * one);
        const row_fixed: i64 = @intFromFloat(@as(f64, row) * one);
        const x4 = (first_fixed + (@as(i64, x) - self.first_x) * step_fixed - half) >> 28;
        const y4 = (row_fixed - half) >> 28;
        // This initial proof does not authorize source-edge clamping,
        // partial clip pixels, or nonopaque compositing.
        if (x4 < 0 or y4 < 0 or x4 >= @as(i64, im.width - 1) * 16 or
            y4 >= @as(i64, im.height - 1) * 16) return held;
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
