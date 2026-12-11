//! Detached reference-checked color math, not a CSS paint admission rule.
//! The caller must establish owner-local source color, corresponding image
//! branch, one contour coverage and the actual opaque backdrop independently.
const std = @import("std");

pub const Rgb = [3]u8;
pub const OwnerPaint = enum { solid_only, raster_without_inset, raster_with_inset };

pub fn overOpaque(paint: OwnerPaint, inside: Rgb, alpha: u8, matte: Rgb) error{UnprovedPartialInset}!Rgb {
    if (alpha == 0) return matte;
    if (alpha == 255) return inside;
    const source_scale: i32 = @as(i32, alpha) + 1;
    const matte_scale: i32 = 256 - @as(i32, alpha);
    var out: Rgb = undefined;
    for (inside, matte, &out) |src, dst, *channel| {
        const value: i32 = switch (paint) {
            .solid_only => (@as(i32, src) * source_scale >> 8) + (@as(i32, dst) * matte_scale >> 8),
            .raster_without_inset => @as(i32, dst) + @divFloor((@as(i32, src) - dst) * source_scale, 256),
            .raster_with_inset => return error.UnprovedPartialInset,
        };
        channel.* = @intCast(value);
    }
    return out;
}

test "opaque, absent and partial inset coverage remain distinct" {
    const rgb: Rgb = .{ 222, 43, 122 };
    const matte: Rgb = .{ 37, 101, 173 };
    try std.testing.expectEqual(matte, try overOpaque(.raster_with_inset, rgb, 0, matte));
    try std.testing.expectEqual(rgb, try overOpaque(.raster_with_inset, rgb, 255, matte));
    try std.testing.expectError(error.UnprovedPartialInset, overOpaque(.raster_with_inset, rgb, 1, matte));
    try std.testing.expectEqual(Rgb{ 36, 100, 172 }, try overOpaque(.solid_only, .{ 0, 0, 0 }, 1, matte));
    try std.testing.expectEqual(Rgb{ 36, 100, 171 }, try overOpaque(.raster_without_inset, .{ 0, 0, 0 }, 1, matte));
}
