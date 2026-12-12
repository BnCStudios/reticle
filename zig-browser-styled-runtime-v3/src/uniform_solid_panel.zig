//! Lower an isolated opaque fill and uniform solid border over one
//! known, uniform device-pixel underlay. This module owns composition,
//! not discovery or the document's paint order.
const std = @import("std");

pub const Rgb = [3]u8;
pub const Area = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    fn right(a: Area) u64 {
        return @as(u64, a.x) + a.width;
    }

    fn bottom(a: Area) u64 {
        return @as(u64, a.y) + a.height;
    }

    pub fn intersects(a: Area, b: Area) bool {
        return a.width != 0 and a.height != 0 and b.width != 0 and b.height != 0 and
            a.x < b.right() and b.x < a.right() and a.y < b.bottom() and b.y < a.bottom();
    }

    pub fn contains(a: Area, b: Area) bool {
        return b.width != 0 and b.height != 0 and a.x <= b.x and a.y <= b.y and a.right() >= b.right() and a.bottom() >= b.bottom();
    }
};

pub const Tile = struct { occupied: Area, rgb: Rgb };
pub const Panel = struct { fill: Rgb, edge: Rgb };

/// The full opaque group follows stock raster 256-weight interpolation
/// (Skia opaque pixel lerp), not the fill-only or transparent SRC_OVER
/// route. It is valid only where material in the current prefix is known.
pub fn interpolate(fill: Rgb, backdrop: Rgb, alpha8: u8) Rgb {
    const lhs: u32 = @as(u32, alpha8) + 1;
    const rhs: u32 = 256 - lhs;
    var result: Rgb = undefined;
    for (fill, backdrop, &result) |a, b, *out|
        out.* = @intCast((@as(u32, a) * lhs + @as(u32, b) * rhs) >> 8);
    return result;
}

pub fn project(actual_visible: Area, underlay: Tile, fill: Rgb, edge: Rgb, opacity: f64) ?Panel {
    if (!underlay.occupied.contains(actual_visible) or !std.math.isFinite(opacity) or opacity <= 0 or opacity >= 1)
        return null;
    // Authored opacity at or below half a byte could round to zero in
    // Skia; don't replace that untouched underlay with a 1/256 tint.
    const a8: u8 = @intFromFloat(@floor(opacity * 255 + 0.5));
    if (a8 == 0) return null;
    return .{ .fill = interpolate(fill, underlay.rgb, a8), .edge = interpolate(edge, underlay.rgb, a8) };
}

test "isolated solid filled edge uses the stock fixed step, including white and tinted tiles" {
    const source: Area = .{ .x = 4, .y = 7, .width = 20, .height = 10 };
    const view: Area = .{ .x = 0, .y = 0, .width = 25, .height = 25 };
    const actual = project(source, .{ .occupied = view, .rgb = @splat(255) }, @splat(128), @splat(0), 0.5).?;
    try std.testing.expectEqual(Panel{ .fill = @splat(191), .edge = @splat(126) }, actual);
    const tinted = project(source, .{ .occupied = view, .rgb = .{ 29, 173, 216 } }, .{ 23, 101, 222 }, .{ 232, 154, 33 }, 0.5).?;
    try std.testing.expectEqual(Panel{ .fill = .{ 25, 136, 219 }, .edge = .{ 131, 163, 123 } }, tinted);
    try std.testing.expect(project(view, .{ .occupied = source, .rgb = @splat(255) }, @splat(0), @splat(255), 0.5) == null);
    try std.testing.expect(project(source, .{ .occupied = view, .rgb = @splat(255) }, @splat(0), @splat(255), 0.001) == null);
    try std.testing.expect(!source.intersects(.{ .x = 24, .y = 7, .width = 10, .height = 10 }));
}
