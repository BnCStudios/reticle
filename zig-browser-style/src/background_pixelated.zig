//! Pixelated opaque interior sampling over an independently resolved device tile.
//! Not a snapping, default-filter, antialiased clip or paint-order authority.
const std = @import("std");
const geometry = @import("background_geometry.zig");
const png = @import("indexed_png.zig");
const held = error.UnprovedPixelatedBackgroundSample;

pub const SamplingGeometry = geometry;

/// Use only after a producer has actually established snapped device geometry
/// and the explicit pixelated-filter scope. Partial or excluded corners never
/// yield a color or a transparent substitute.
pub fn sampleOpaqueInterior(g: geometry.Geometry, image: png.Image, left: i32, top: i32, step: u32) ![3]u8 {
    if (step != 16 and step != 32 and step != 64) return held;
    if (image.width == 0 or image.height == 0 or image.width != g.source.w or
        image.height != g.source.h or image.pixels.len != @as(usize, image.width) * image.height) return held;
    const extent: i32 = @intCast(step);
    const right = std.math.add(i32, left, extent) catch return held;
    const bottom = std.math.add(i32, top, extent) catch return held;
    // A convex round rect and rectangular image tile both contain every
    // point of the device pixel if all four corners are strictly in scope.
    if (g.phaseAt(left, top) == null or g.phaseAt(right, top) == null or
        g.phaseAt(left, bottom) == null or g.phaseAt(right, bottom) == null) return held;
    const p = g.phaseAt(left + @divExact(extent, 2), top + @divExact(extent, 2)) orelse return held;
    const ix: usize = @intCast(p.x.n / p.x.d);
    const iy: usize = @intCast(p.y.n / p.y.d);
    if (ix >= image.width or iy >= image.height) return held;
    const c = image.pixels[iy * image.width + ix];
    if (c[3] != 255) return held;
    return .{ c[0], c[1], c[2] };
}
