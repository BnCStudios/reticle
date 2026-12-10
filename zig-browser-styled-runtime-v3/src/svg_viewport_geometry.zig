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
