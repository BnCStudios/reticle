//! Self-owned passive 16px UA indicator. The artwork is not the Chromium
//! raster oracle; there is no URL, decode path, DOM node, or input action.
const std = @import("std");
const paint = @import("svg_symbols.zig");
const layout = @import("layout");
const ink = layout.ImageFallbackInk;

pub const size_64: u32 = 16 * layout.subpixels_per_px;

// All shapes are fills with an entire painted support inside the 16px
// viewport, including at least a 1px guard around the paths.
const shape = [_]paint.Path{
    .{ .data = "M1 1 H15 V15 H1 Z", .rule = .nonzero, .paint = .{ .r = 100, .g = 113, .b = 126, .a = 255 } },
    .{ .data = "M2 2 H14 V14 H2 Z", .rule = .nonzero, .paint = .{ .r = 238, .g = 245, .b = 252, .a = 255 } },
    .{ .data = "M3 12 L6 8 L8 10 L11 6 L13 9 V13 H3 Z", .rule = .nonzero, .paint = .{ .r = 62, .g = 120, .b = 100, .a = 255 } },
    .{ .data = "M4 11 L11 4 L12 5 L5 12 Z", .rule = .nonzero, .paint = .{ .r = 176, .g = 64, .b = 59, .a = 255 } },
};

pub fn picture() paint.Picture {
    var result: paint.Picture = .{ .view_box = .{ .x = 0, .y = 0, .width = 16, .height = 16 } };
    @memcpy(result.paths[0..shape.len], &shape);
    result.count = shape.len;
    return result;
}

pub fn localInk() ink.Bounds {
    const box: ink.Rect = .{ .left = 0, .top = 0, .right = size_64, .bottom = size_64 };
    return .{ .precise = box, .integer_pixel = box };
}

test "native path grammar and viewbox do not depend on archive markup" {
    const p = picture();
    try std.testing.expectEqual(@as(usize, 4), p.items().len);
    for (p.items()) |leaf| try paint.validatePath(leaf.data);
    try std.testing.expectEqual(@as(i64, 16 * 64), localInk().precise.right);
}
