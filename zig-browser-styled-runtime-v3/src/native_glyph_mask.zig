//! Consume the same typed TrueType contours as the trusted SVG writer.
//! No text remeasure, alternate face, or conversion through source strings.
//! This is the native engine's unhinted coverage, not a claim of FreeType
//! or Chromium bitmap equivalence.
const std = @import("std");
const intake = @import("intake");
const typed = @import("trusted_text");
const coverage = intake.SvgPathCoverage;
const path = intake.SvgSymbols;
pub const limit = path.max_path_segments;
const Position = struct {
    x_64: u32,
    x_sub64: u16 = 0,
    y_64: i64,
    px: f64,
    units_per_em: u16,
};

fn x(p: typed.Point) f64 {
    return @floatFromInt(p.x);
}
fn y(p: typed.Point) f64 {
    return -@as(f64, @floatFromInt(p.y));
}

pub fn transform(segments: []const typed.Segment, dest: []path.PathSegment) ![]const path.PathSegment {
    if (segments.len == 0 or segments.len > limit or dest.len < segments.len or segments[0] != .move)
        return error.UnprovedNativeGlyph;
    for (segments, dest[0..segments.len]) |s, *d| d.* = switch (s) {
        .move => |p| .{ .command = .move, .arguments = .{ x(p), y(p), 0, 0, 0, 0, 0 } },
        .line => |p| .{ .command = .line, .arguments = .{ x(p), y(p), 0, 0, 0, 0, 0 } },
        .quad => |q| .{ .command = .quadratic, .arguments = .{ x(q.control), y(q.control), x(q.end), y(q.end), 0, 0, 0 } },
        .close => .{ .command = .close, .arguments = @splat(0) },
    };
    return dest[0..segments.len];
}

/// Only the certified ordered plate uses the cubic-only coverage
/// flattener. Keep the public typed glyph transform in quadratic units
/// and lower the plate's private command buffer by exact degree elevation.
pub fn plateCommands(segments: []const typed.Segment, dest: []path.PathSegment) ![]const path.PathSegment {
    _ = try transform(segments, dest);
    var cursor: [2]f64 = .{ 0, 0 };
    var start = cursor;
    for (dest[0..segments.len]) |*cmd| switch (cmd.command) {
        .move => {
            cursor = .{ cmd.arguments[0], cmd.arguments[1] };
            start = cursor;
        },
        .line => cursor = .{ cmd.arguments[0], cmd.arguments[1] },
        .quadratic => {
            const ctrl: [2]f64 = .{ cmd.arguments[0], cmd.arguments[1] };
            const end: [2]f64 = .{ cmd.arguments[2], cmd.arguments[3] };
            cmd.* = .{ .command = .cubic, .arguments = .{
                cursor[0] + (ctrl[0] - cursor[0]) * 2.0 / 3.0,
                cursor[1] + (ctrl[1] - cursor[1]) * 2.0 / 3.0,
                end[0] + (ctrl[0] - end[0]) * 2.0 / 3.0,
                end[1] + (ctrl[1] - end[1]) * 2.0 / 3.0,
                end[0],
                end[1],
                0,
            } };
            cursor = end;
        },
        .close => cursor = start,
        else => unreachable, // transform emitted only the four typed glyph commands.
    };
    return dest[0..segments.len];
}

fn checkPosition(position: Position) !void {
    if (position.units_per_em == 0 or position.px < 1 or position.px > 128 or position.x_sub64 > 1023 or
        @abs(position.y_64) > 4096 * 64 or position.x_64 > 4096 * 64)
        return error.UnprovedNativeGlyph;
}

fn rasterCommands(commands: []const path.PathSegment, position: Position, sx: i32, sy: i32, width: u32, height: u32, mask: []u16) !void {
    try coverage.rasterize(commands, .{
        .x = @as(f64, @floatFromInt(position.x_64)) / 64 + @as(f64, @floatFromInt(position.x_sub64)) / 65536,
        .y = @as(f64, @floatFromInt(position.y_64)) / 64,
        .scale = position.px / (@as(f64, @floatFromInt(position.units_per_em)) * 2),
        .sx = sx,
        .sy = sy,
        .width = width,
        .height = height,
    }, .nonzero, mask);
}

pub fn sample(segments: []const typed.Segment, position: Position, sx: i32, sy: i32, width: u32, height: u32, storage: []path.PathSegment, mask: []u16) !void {
    try checkPosition(position);
    try rasterCommands(try transform(segments, storage), position, sx, sy, width, height, mask);
}

/// The plate reuses the bounded command list already checked for its hull.
pub fn samplePlate(commands: []const path.PathSegment, position: Position, sx: i32, sy: i32, width: u32, height: u32, mask: []u16) !void {
    try checkPosition(position);
    try rasterCommands(commands, position, sx, sy, width, height, mask);
}

test "true design-unit outlines and fractional pen go through typed winding coverage" {
    const design: []const typed.Segment = &.{
        .{ .move = .{ .x = 0, .y = 0 } },     .{ .line = .{ .x = 200, .y = 0 } },
        .{ .line = .{ .x = 200, .y = 200 } }, .{ .line = .{ .x = 0, .y = 200 } },
        .close,
    };
    var output: [15]u16 = undefined;
    var commands: [10]path.PathSegment = undefined;
    try sample(design, .{ .x_64 = 32, .y_64 = 128, .px = 2, .units_per_em = 100 }, 0, 0, 5, 3, &commands, &output);
    try std.testing.expectEqualSlices(u16, &.{ 32768, 65535, 32768, 0, 0, 32768, 65535, 32768, 0, 0, 0, 0, 0, 0, 0 }, &output);
    try std.testing.expectError(error.UnprovedNativeGlyph, sample(design[1..], .{ .x_64 = 32, .y_64 = 128, .px = 2, .units_per_em = 100 }, 0, 0, 5, 3, &commands, &output));
}

test "plate degree elevation leaves ordinary typed quadratics intact" {
    const contours: []const typed.Segment = &.{
        .{ .move = .{ .x = 0, .y = 0 } },
        .{ .quad = .{ .control = .{ .x = 150, .y = 300 }, .end = .{ .x = 300, .y = 0 } } },
        .close,
    };
    var storage: [3]path.PathSegment = undefined;
    const ordinary = try transform(contours, &storage);
    try std.testing.expectEqual(.quadratic, ordinary[1].command);
    const plate = try plateCommands(contours, &storage);
    try std.testing.expectEqual(.cubic, plate[1].command);
    try std.testing.expectEqual([7]f64{ 100, -200, 200, -200, 300, 0, 0 }, plate[1].arguments);
    _ = try coverage.visualHull(plate);
}
