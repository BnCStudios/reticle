//! Device-pixel aperture for a square border-box, repeat, auto-size
//! background. The full padding-box tiling domain survives viewport crop.
const std = @import("std");

pub const Rect = struct { left: i64, top: i64, right: i64, bottom: i64 };
pub const Bounds = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Edges = struct { top: u32 = 0, right: u32 = 0, bottom: u32 = 0, left: u32 = 0 };
pub const Used = struct {
    tile: Bounds,
    crop: Bounds,

    pub fn at(u: Used, x: u32, y: u32) [2]u32 {
        return .{
            @intCast(@mod(@as(i64, u.crop.x) + x - u.tile.x, u.tile.w)),
            @intCast(@mod(@as(i64, u.crop.y) + y - u.tile.y, u.tile.h)),
        };
    }
};
const hold = error.UnprovedConicAperture;
pub const max_pixels = 262144;
const arc_limit = 8192;

pub fn resolve(box64: Rect, border: Edges, width: u32, height: u32) !?Used {
    if (width == 0 or height == 0 or width > arc_limit or height > arc_limit or
        box64.left < 0 or box64.top < 0 or box64.right <= box64.left or box64.bottom <= box64.top or
        box64.right > 32768 * 64 or box64.bottom > 32768 * 64 or
        border.top > 8 or border.left > 8 or border.right > 8 or border.bottom > 8)
        return hold;
    const x0: u32 = @intCast(@divFloor(box64.left + 32, 64));
    const y0: u32 = @intCast(@divFloor(box64.top + 32, 64));
    const x1: u32 = @intCast(@divFloor(box64.right + 32, 64));
    const y1: u32 = @intCast(@divFloor(box64.bottom + 32, 64));
    if (x1 <= x0 or y1 <= y0 or x1 - x0 > arc_limit or y1 - y0 > arc_limit or x1 - x0 <= border.left + border.right or y1 - y0 <= border.top + border.bottom)
        return hold;
    if (x0 >= width or y0 >= height) return null;
    const cropped = Bounds{ .x = x0, .y = y0, .w = @min(width, x1) - x0, .h = @min(height, y1) - y0 };
    if (@as(u64, cropped.w) * cropped.h > max_pixels) return hold;
    return .{
        .tile = .{ .x = x0 + border.left, .y = y0 + border.top, .w = x1 - x0 - border.left - border.right, .h = y1 - y0 - border.top - border.bottom },
        .crop = cropped,
    };
}

test "crop retains the full tile, including the real repeated border pixel" {
    const p = (try resolve(.{ .left = 0, .top = 38891, .right = 81920, .bottom = 105297 }, .{ .top = 1 }, 1280, 800)).?;
    try std.testing.expectEqual(Bounds{ .x = 0, .y = 609, .w = 1280, .h = 1036 }, p.tile);
    try std.testing.expectEqual(Bounds{ .x = 0, .y = 608, .w = 1280, .h = 192 }, p.crop);
    try std.testing.expectEqual([2]u32{ 0, 1035 }, p.at(0, 0));
    try std.testing.expectEqual([2]u32{ 1279, 190 }, p.at(1279, 191));
}
test "offscreen remains no paint and oversized visible raster refuses" {
    try std.testing.expectEqual(@as(?Used, null), try resolve(.{ .left = 0, .top = 800 * 64, .right = 1280 * 64, .bottom = 900 * 64 }, .{}, 1280, 800));
    try std.testing.expectError(hold, resolve(.{ .left = 0, .top = 0, .right = 1280 * 64, .bottom = 800 * 64 }, .{}, 1280, 800));
}
