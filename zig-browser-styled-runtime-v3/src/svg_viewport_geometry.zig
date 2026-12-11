//! Optional device-independent block SVG viewport geometry. The previous
//! pixel-aligned consumer is unchanged unless intake certifies this mode.
const std = @import("std");

pub const Rect64 = struct { x: u32, y: u32, width: u32, height: u32 };

pub fn exactBlockViewport(exact: ?Rect64, covers: bool, uses_inline_strut: bool) !Rect64 {
    if (covers or uses_inline_strut) return error.UnsupportedSvgViewport;
    const r = exact orelse return error.UnsupportedSvgViewport;
    if (r.width == 0 or r.height == 0 or r.width > 4096 * 64 or r.height > 4096 * 64)
        return error.UnsupportedSvgViewport;
    return r;
}

test "exact block SVG viewport keeps archive subpixels and refuses unrelated paths" {
    const orig: Rect64 = .{ .x = 24 * 64, .y = 18 * 64, .width = 10179, .height = 20 * 64 };
    try std.testing.expectEqualDeep(orig, try exactBlockViewport(orig, false, false));
    try std.testing.expectError(error.UnsupportedSvgViewport, exactBlockViewport(null, false, false));
    try std.testing.expectError(error.UnsupportedSvgViewport, exactBlockViewport(orig, true, false));
    try std.testing.expectError(error.UnsupportedSvgViewport, exactBlockViewport(orig, false, true));
}

/// Source/layout owns an untransformed inline SVG root and has proved it
/// fully inside the fixed top-level viewport. Retain the logical SVG view
/// size separately; only the host drawing clip uses these two rounded edges.
pub fn inlineRootHostClip(logical: Rect64) !Rect64 {
    const right = std.math.add(u32, logical.x, logical.width) catch return error.UnsupportedSvgViewport;
    const bottom = std.math.add(u32, logical.y, logical.height) catch return error.UnsupportedSvgViewport;
    const px = snapped64(logical.x);
    const py = snapped64(logical.y);
    const pr = snapped64(right);
    const pb = snapped64(bottom);
    if (pr <= px or pb <= py) return error.UnsupportedSvgViewport;
    return .{ .x = px, .y = py, .width = pr - px, .height = pb - py };
}

fn snapped64(value: u32) u32 {
    // The caller proved the capture viewport is bounded well below u32.
    return ((value / 64) + @as(u32, @intFromBool(value % 64 >= 32))) *| 64;
}

test "inline root clip snaps host origin and edges without changing view size" {
    const logical: Rect64 = .{ .x = 584 * 64 + 32, .y = 16 * 64, .width = 112 * 64, .height = 6451 };
    try std.testing.expectEqualDeep(Rect64{ .x = 585 * 64, .y = 16 * 64, .width = 112 * 64, .height = 101 * 64 }, try inlineRootHostClip(logical));
    try std.testing.expectEqual(@as(u32, 6451), logical.height);
    try std.testing.expectError(error.UnsupportedSvgViewport, inlineRootHostClip(.{ .x = std.math.maxInt(u32), .y = 0, .width = 64, .height = 64 }));
}
