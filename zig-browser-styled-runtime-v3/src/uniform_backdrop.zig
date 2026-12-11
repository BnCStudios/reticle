const std = @import("std");

pub const Rgb = [3]u8;

/// Opaque, spatially constant sRGB surface after a full-width, top-edge
/// mirrored crop. This is the color portion of blur(16px) saturate(s).
/// Blur preserves the certified constant; no samples are assumed beyond
/// the actual clip. A caller must prove geometry, root and prefix once
/// at the same ordered paint cursor before calling this function.
pub fn filteredConstant(ink: Rgb, sigma: f32, saturation: f32) !Rgb {
    if (sigma != 16 or !std.math.isFinite(saturation) or saturation < 0 or saturation > 2 or
        saturation * 4 != @trunc(saturation * 4))
        return error.UnprovedBackdropKernel;
    const amount: i32 = @intFromFloat(saturation * 4);
    // The standard saturate matrix uses these rational sRGB coefficients;
    // quarter steps let us represent the entire signed expression exactly.
    const y = @as(i32, ink[0]) * 213 + @as(i32, ink[1]) * 715 + @as(i32, ink[2]) * 72;
    var result: Rgb = undefined;
    for (ink, &result) |component, *out| {
        const value = @as(i32, component) * amount * 1000 + y * (4 - amount);
        if (value <= 0) {
            out.* = 0;
            continue;
        }
        if (value >= 255 * 4000) {
            out.* = 255;
            continue;
        }
        const remainder = @mod(value, 4000);
        // Skia evaluates a float32 matrix. Hold narrow ties, where source
        // color kernel rounding can depend on intermediate precision.
        if (remainder >= 1996 and remainder <= 2004)
            return error.UnprovedBackdropQuantization;
        out.* = @intCast(@divTrunc(value + 2000, 4000));
    }
    return result;
}

test "active matrix, neutral invariants and clipping" {
    try std.testing.expectEqual(Rgb{ 248, 68, 148 }, try filteredConstant(.{ 180, 90, 130 }, 16, 2));
    try std.testing.expectEqual(Rgb{ 137, 200, 137 }, try filteredConstant(.{ 0, 255, 0 }, 16, 0.25));
    try std.testing.expectEqual(Rgb{ 255, 0, 0 }, try filteredConstant(.{ 255, 0, 0 }, 16, 2));
    try std.testing.expectEqual(Rgb{ 120, 120, 120 }, try filteredConstant(@splat(120), 16, 2));
    try std.testing.expectEqual(Rgb{ 6, 0, 15 }, try filteredConstant(.{ 5, 0, 12 }, 16, 1.25));
}

test "unverified profile and fractional step held" {
    try std.testing.expectError(error.UnprovedBackdropKernel, filteredConstant(.{ 5, 10, 15 }, 8, 2));
    try std.testing.expectError(error.UnprovedBackdropKernel, filteredConstant(.{ 5, 10, 15 }, 16, 1.200));
    try std.testing.expectError(error.UnprovedBackdropKernel, filteredConstant(.{ 5, 10, 15 }, 16, 2.25));
    try std.testing.expectError(error.UnprovedBackdropKernel, filteredConstant(.{ 5, 10, 15 }, 16, std.math.nan(f32)));
}


test "half-way quantization is held rather than assuming Skia precision" {
    try std.testing.expectError(error.UnprovedBackdropQuantization, filteredConstant(.{ 0, 0, 125 }, 16, 0.5));
}
