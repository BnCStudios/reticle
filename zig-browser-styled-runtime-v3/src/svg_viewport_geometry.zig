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

pub const Positioned = struct {
    x: i64,
    y: i64,
    width: u32,
    height: u32,
    parent_y64: u32,
    view: [4]f64,
    viewport: [2]u32,
};

/// Only the ordinary integral-size SVG root with one genuine fractional
/// containing origin. Snap the resolved parent edge, then add the actual
/// integral local axes. Do not collapse the SVG viewBox into a paint crop.
pub fn positionedRootClip(input: Positioned) ?Rect64 {
    const x = std.math.cast(u32, input.x) orelse return null;
    const y = std.math.cast(u32, input.y) orelse return null;
    if (input.width == 0 or input.height == 0 or x % 64 != 0 or input.width % 64 != 0 or input.height % 64 != 0 or
        input.parent_y64 % 64 == 0 or input.parent_y64 > 32768 * 64 or input.width > 4096 * 64 or input.height > 4096 * 64)
        return null;
    const offset = @as(i64, y) - input.parent_y64;
    if (@mod(offset, 64) != 0) return null;
    const new_y = std.math.cast(u32, @as(i64, snapped64(input.parent_y64)) + offset) orelse return null;
    const view = [4]f64{ 0, 0, @floatFromInt(input.width / 64), @floatFromInt(input.height / 64) };
    if (!std.meta.eql(view, input.view)) return null;
    const bound_x: u64 = @as(u64, input.viewport[0]) * 64;
    const bound_y: u64 = @as(u64, input.viewport[1]) * 64;
    if (@as(u64, x) + input.width > bound_x or @as(u64, y) + input.height > bound_y or
        @as(u64, new_y) + input.height > bound_y) return null;
    return .{ .x = x, .y = new_y, .width = input.width, .height = input.height };
}

test "only used parent phase snaps a unit positioned SVG host" {
    var a: Positioned = .{ .x = 3008, .y = 4510, .width = 320, .height = 320, .parent_y64 = 3166, .view = .{ 0, 0, 5, 5 }, .viewport = .{ 616, 100 } };
    try std.testing.expectEqual(Rect64{ .x = 3008, .y = 4480, .width = 320, .height = 320 }, positionedRootClip(a).?);
    a.y = 4512;
    a.parent_y64 = 3168;
    try std.testing.expectEqual(Rect64{ .x = 3008, .y = 4544, .width = 320, .height = 320 }, positionedRootClip(a).?);
    a.parent_y64 = 3167;
    try std.testing.expect(positionedRootClip(a) == null);
    a.parent_y64 = 3168;
    a.view[0] = -1;
    try std.testing.expect(positionedRootClip(a) == null);
    a.view[0] = 0;
    a.viewport[1] = 75;
    try std.testing.expect(positionedRootClip(a) == null);
}
