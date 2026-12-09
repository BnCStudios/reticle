//! Paint geometry for the CSS solid border of a zero-content-size box.
//! Geometry only: cascade, computed border widths, placement, and hit testing
//! belong to the caller. Transparent sides take up space but emit no paint.
const std = @import("std");
pub const max_coordinate: f32 = 65536;
pub const Side = struct { pixels: u16 = 0, rgb: ?[3]u8 = null };
pub const Border = struct {
    top: Side = .{},
    right: Side = .{},
    bottom: Side = .{},
    left: Side = .{},
};
pub const Point = [2]f32;
pub const Face = struct { vertices: [3]Point, rgb: [3]u8 };
pub const Mesh = struct {
    width: u32,
    height: u32,
    count: usize,
    faces: [4]Face,
};

pub fn make(origin: Point, border: Border) error{InvalidCoordinate}!Mesh {
    for (origin) |position| {
        if (!std.math.isFinite(position) or @abs(position) > max_coordinate) return error.InvalidCoordinate;
    }
    const w = @as(u32, border.left.pixels) + border.right.pixels;
    const h = @as(u32, border.top.pixels) + border.bottom.pixels;
    const x, const y = origin;
    const right = x + @as(f32, @floatFromInt(w));
    const bottom = y + @as(f32, @floatFromInt(h));
    if (right > max_coordinate or bottom > max_coordinate) return error.InvalidCoordinate;
    var out: Mesh = .{ .width = w, .height = h, .count = 0, .faces = undefined };
    const pivot = Point{ x + @as(f32, @floatFromInt(border.left.pixels)), y + @as(f32, @floatFromInt(border.top.pixels)) };
    const corners = [4]Point{ origin, .{ right, y }, .{ right, bottom }, .{ x, bottom } };
    for ([_]Side{ border.top, border.right, border.bottom, border.left }, 0..) |side, i| {
        if (side.pixels == 0 or (if (i % 2 == 0) w == 0 else h == 0)) continue;
        const color = side.rgb orelse continue;
        out.faces[out.count] = .{ .vertices = .{ corners[i], corners[(i + 1) % 4], pivot }, .rgb = color };
        out.count += 1;
    }
    return out;
}

test "transparent sides reserve width and unequal sides set the apex" {
    const m = try make(.{ 6, 5 }, .{
        .top = .{ .pixels = 4, .rgb = .{ 9, 17, 65 } },
        .left = .{ .pixels = 3 },
        .right = .{ .pixels = 8 },
    });
    try std.testing.expectEqual(11, m.width);
    try std.testing.expectEqual(4, m.height);
    try std.testing.expectEqual(1, m.count);
    try std.testing.expectEqual([3]Point{ .{ 6, 5 }, .{ 17, 5 }, .{ 9, 9 } }, m.faces[0].vertices);
}

test "reverse orientation has no width or height double count" {
    const m = try make(.{ 3, -9 }, .{
        .bottom = .{ .pixels = 4, .rgb = .{ 255, 0, 0 } },
        .left = .{ .pixels = 4 },
        .right = .{ .pixels = 4 },
    });
    try std.testing.expectEqual([3]Point{ .{ 11, -5 }, .{ 3, -5 }, .{ 7, -9 } }, m.faces[0].vertices);
}

test "zero extent, invalid origin and excessive extent are guarded" {
    const m = try make(.{ 0, 0 }, .{ .top = .{ .pixels = 4, .rgb = .{ 0, 0, 0 } } });
    try std.testing.expectEqual(0, m.count);
    try std.testing.expectError(error.InvalidCoordinate, make(.{ std.math.nan(f32), 0 }, .{}));
    try std.testing.expectError(error.InvalidCoordinate, make(.{ max_coordinate, 0 }, .{ .left = .{ .pixels = 1 } }));
}
