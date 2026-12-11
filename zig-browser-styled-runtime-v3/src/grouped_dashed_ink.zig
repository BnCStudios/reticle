//! Device-space paint for a bounded uniform 1px dashed border. The layer
//! contains opaque border geometry with device AA. Apply CSS layer opacity
//! once to the complete boundary, not once per overlapping side.
const std = @import("std");
const dashed = @import("dashed_border.zig");
const cascade = @import("cascade");
const RGB = [3]u8;

pub const Drawing = struct {
    rgb: RGB,
    opacity_scale_256: u16,

    pub fn fromColor(ink: cascade.ColorCSSOM.OpaqueSdrSourceOver) !Drawing {
        if (!std.math.isFinite(ink.alpha) or ink.alpha <= 0 or ink.alpha > 1)
            return error.UnprovedDashedLayer;
        var rgb: RGB = undefined;
        for (ink.extended_srgb, &rgb) |c, *out| {
            if (!std.math.isFinite(c)) return error.UnprovedDashedLayer;
            out.* = @intFromFloat(@round(std.math.clamp(c, 0, 1) * 255));
        }
        return .{ .rgb = rgb, .opacity_scale_256 = @as(u16, @intFromFloat(@round(@as(f32, @floatCast(ink.alpha)) * 255))) + 1 };
    }

    pub fn over(self: Drawing, opaque_dst: RGB, coverage: u8) RGB {
        if (coverage == 0) return opaque_dst;
        const scale: u32 = self.opacity_scale_256;
        const keep = 256 - (@as(u32, coverage) * scale / 255);
        var out: RGB = undefined;
        for (self.rgb, opaque_dst, &out) |source, dest, *pixel| {
            const premul = (@as(u32, source) * coverage + 255) >> 8;
            pixel.* = @intCast(@min(255, (premul * scale + @as(u32, dest) * keep) >> 8));
        }
        return out;
    }
};

fn side(mask: []u8) !void {
    @memset(mask, 0);
    var segments = dashed.Side.init(@intCast(mask.len)) orelse return error.UnprovedDashedLayer;
    while (segments.next()) |dash| {
        for (dash.first_64 / 64..(dash.end_64 + 63) / 64) |i| {
            const cell: u32 = @intCast(i * 64);
            const covered = @min(cell + 64, dash.end_64) - @max(cell, dash.first_64);
            if (covered == 0 or covered > 64 or mask[i] != 0) return error.UnprovedDashedLayer;
            mask[i] = @intCast(4 * covered - 1);
        }
    }
}

pub fn rasterMask(width: usize, height: usize, out: []u8) !void {
    if (width < 2 or height < 2 or width > 128 or height > 128 or out.len != width * height)
        return error.UnprovedDashedLayer;
    var h: [128]u8 = undefined;
    var v: [128]u8 = undefined;
    try side(h[0..width]);
    try side(v[0..height]);
    // Verify the exact corner ownership instead of assuming geometry's
    // nominal 1px width establishes equivalent paint across sides.
    if (h[0] != 255 or h[width - 1] != 255 or v[0] != 255 or v[height - 1] != 255)
        return error.UnprovedDashedLayer;
    @memset(out, 0);
    @memcpy(out[0..width], h[0..width]);
    @memcpy(out[(height - 1) * width ..][0..width], h[0..width]);
    for (1..height - 1) |y| {
        out[y * width] = v[y];
        out[(y + 1) * width - 1] = v[y];
    }
}

test "separate layer paints fractional dashed edge over ordered opaque ink" {
    const ink = cascade.ColorCSSOM.resolveOpaqueSdrSourceOver("color-mix(in oklab,lab(80.3307% -20.2945 -31.385) 60%,transparent)", .{}).?;
    const draw = try Drawing.fromColor(ink);
    var mask: [40 * 24]u8 = undefined;
    try rasterMask(40, 24, &mask);
    try std.testing.expectEqualSlices(u8, &.{ 255, 255, 255, 0, 0, 183, 255, 255, 71, 0, 111, 255, 255, 143, 0, 39, 255, 255, 215, 0, 0, 219, 255, 255, 35, 0, 147, 255, 255, 107, 0, 75, 255, 255, 179, 0, 0, 255, 255, 255 }, mask[0..40]);
    try std.testing.expectEqual(@as(RGB, .{ 17, 43, 89 }), draw.over(.{ 17, 43, 89 }, 0));
    try std.testing.expectEqual(@as(RGB, .{ 76, 144, 188 }), draw.over(.{ 17, 43, 89 }, 255));
    try std.testing.expectEqual(@as(RGB, .{ 69, 135, 163 }), draw.over(.{ 0, 19, 26 }, 255));
    try std.testing.expectEqual(@as(RGB, .{ 60, 109, 131 }), draw.over(.{ 0, 0, 0 }, 219));
}

test "exact paired Chromium crop bytes across 14 actual opaque predecessor colors" {
    const ink = cascade.ColorCSSOM.resolveOpaqueSdrSourceOver("color-mix(in oklab,lab(80.3307% -20.2945 -31.385) 60%,transparent)", .{}).?;
    const draw = try Drawing.fromColor(ink);
    var mask: [40 * 24]u8 = undefined;
    try rasterMask(40, 24, &mask);
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for ([_]u8{ 0, 1, 17, 43, 56, 71, 89, 109, 127, 175, 221, 244, 253, 255 }) |v| {
        for (mask) |coverage| hash.update(&draw.over(@splat(v), coverage));
    }
    const digest = std.fmt.bytesToHex(hash.finalResult(), .lower);
    try std.testing.expectEqualStrings("20e2b5a4e713ebb4b3e2737269101c0f8bb4c63de673d61b184806086cdba069", &digest);
}
