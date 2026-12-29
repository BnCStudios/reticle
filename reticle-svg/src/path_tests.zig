//! Every path command, absolute and relative.

const std = @import("std");
const root = @import("root.zig");
const path = root.path;

const gpa = std.testing.allocator;

fn parse(d: []const u8) ![]path.Subpath {
    return path.parsePathData(gpa, d, .{});
}

fn expectSame(a_data: []const u8, b_data: []const u8) !void {
    errdefer std.debug.print("\"{s}\" against \"{s}\"\n", .{ a_data, b_data });
    const a = try parse(a_data);
    defer path.freeSubpaths(gpa, a);
    const b = try parse(b_data);
    defer path.freeSubpaths(gpa, b);
    try std.testing.expectEqual(a.len, b.len);
    for (a, b) |left, right| {
        try std.testing.expectEqual(left.closed, right.closed);
        try std.testing.expectEqual(left.points.len, right.points.len);
        for (left.points, right.points) |p, q| {
            try std.testing.expectApproxEqAbs(p.x, q.x, 1e-3);
            try std.testing.expectApproxEqAbs(p.y, q.y, 1e-3);
        }
    }
}

fn expectPoints(d: []const u8, expected: []const [2]f32) !void {
    errdefer std.debug.print("\"{s}\"\n", .{d});
    const subpaths = try parse(d);
    defer path.freeSubpaths(gpa, subpaths);
    try std.testing.expectEqual(@as(usize, 1), subpaths.len);
    try std.testing.expectEqual(expected.len, subpaths[0].points.len);
    for (expected, subpaths[0].points) |want, got| {
        try std.testing.expectApproxEqAbs(want[0], got.x, 1e-3);
        try std.testing.expectApproxEqAbs(want[1], got.y, 1e-3);
    }
}

/// Whether some point of the flattened path lies within `tolerance` of (x, y).
fn expectThrough(d: []const u8, x: f32, y: f32, tolerance: f32) !void {
    errdefer std.debug.print("\"{s}\" does not pass ({d}, {d})\n", .{ d, x, y });
    const subpaths = try parse(d);
    defer path.freeSubpaths(gpa, subpaths);
    for (subpaths) |sp| for (sp.points) |p| {
        if (@abs(p.x - x) <= tolerance and @abs(p.y - y) <= tolerance) return;
    };
    return error.TestExpectedPointNotFound;
}

test "move and line commands, absolute and relative" {
    try expectPoints("M 1 2 L 11 2 L 11 7", &.{ .{ 1, 2 }, .{ 11, 2 }, .{ 11, 7 } });
    try expectPoints("m 1 2 l 10 0 l 0 5", &.{ .{ 1, 2 }, .{ 11, 2 }, .{ 11, 7 } });
    try expectPoints("M1 2 11 2 11 7", &.{ .{ 1, 2 }, .{ 11, 2 }, .{ 11, 7 } });
    try expectPoints("m1 2 10 0 0 5", &.{ .{ 1, 2 }, .{ 11, 2 }, .{ 11, 7 } });
    try expectPoints("M1,2L11,2,11,7", &.{ .{ 1, 2 }, .{ 11, 2 }, .{ 11, 7 } });
}

test "horizontal and vertical commands, absolute and relative" {
    try expectPoints("M 1 1 H 5 V 9 H 2 V 3", &.{ .{ 1, 1 }, .{ 5, 1 }, .{ 5, 9 }, .{ 2, 9 }, .{ 2, 3 } });
    try expectPoints("M 1 1 h 4 v 8 h -3 v -6", &.{ .{ 1, 1 }, .{ 5, 1 }, .{ 5, 9 }, .{ 2, 9 }, .{ 2, 3 } });
    try expectPoints("M0 0H1 2 3", &.{ .{ 0, 0 }, .{ 1, 0 }, .{ 2, 0 }, .{ 3, 0 } });
}

test "cubic commands, absolute, relative and smooth" {
    // An odd number of segments straddles the middle.
    try expectThrough("M 0 0 C 0 10 10 10 10 0", 5, 7.5, 0.5);
    try expectSame("M 2 3 C 2 13 12 13 12 3", "M 2 3 c 0 10 10 10 10 0");
    // S mirrors the second control point of the curve before it.
    try expectSame("M0 0 C0 10 10 10 10 0 S20 -10 20 0", "M0 0 C0 10 10 10 10 0 C10 -10 20 -10 20 0");
    try expectSame("M0 0 C0 10 10 10 10 0 s10 -10 10 0", "M0 0 C0 10 10 10 10 0 C10 -10 20 -10 20 0");
    try expectSame("M0 0 S0 10 10 10 S20 0 20 0", "M0 0 C0 0 0 10 10 10 C20 10 20 0 20 0");
    // After anything but C or S the first control point is the current point.
    try expectSame("M0 0 Q5 5 10 0 S20 10 20 0", "M0 0 Q5 5 10 0 C10 0 20 10 20 0");
}

test "quadratic commands, absolute, relative and smooth" {
    try expectThrough("M 0 0 Q 5 10 10 0", 5, 5, 1e-3);
    try expectSame("M2 3 Q7 13 12 3", "M2 3 q5 10 10 0");
    try expectSame("M0 0 Q5 10 10 0 T20 0", "M0 0 Q5 10 10 0 Q15 -10 20 0");
    try expectSame("M0 0 Q5 10 10 0 t10 0", "M0 0 Q5 10 10 0 Q15 -10 20 0");
    try expectSame("M0 0 Q5 10 10 0 T20 0 T30 0", "M0 0 Q5 10 10 0 Q15 -10 20 0 Q25 10 30 0");
    try expectSame("M0 0 L10 0 T20 0", "M0 0 L10 0 Q10 0 20 0");
}

test "arc sweep and large arc flags pick the arc" {
    try expectThrough("M0 0 A10 10 0 0 1 20 0", 10, -10, 0.3);
    try expectThrough("M0 0 A10 10 0 0 0 20 0", 10, 10, 0.3);
    // The quarter circle and the three quarters between the same two points.
    try expectThrough("M0 0 A10 10 0 0 1 10 10", 7.07, 2.93, 0.5);
    try expectThrough("M0 0 A10 10 0 1 1 10 10", 20, 0, 1.0);
    try expectSame("M2 3 A10 10 0 1 1 12 13", "M2 3 a10 10 0 1 1 10 10");
    // Radii too small for the chord grow; negative radii count as positive.
    try expectThrough("M0 0 A1 1 0 0 1 20 0", 10, -10, 0.3);
    try expectSame("M0 0 A10 10 0 0 1 20 0", "M0 0 A-10 -10 0 0 1 20 0");
    // A turned ellipse: rx 10 and ry 5 turned a quarter lie the other way round.
    try expectThrough("M0 0 A10 5 90 0 1 0 20", 5, 10, 0.3);
    try expectPoints("M0 0 A0 10 0 0 1 8 8", &.{ .{ 0, 0 }, .{ 8, 8 } });
    try expectPoints("M3 3 A5 5 0 0 1 3 3", &.{.{ 3, 3 }});
}

test "arc flags may be written without separators" {
    try expectSame("M0 0 a10 10 0 0110 10", "M0 0 a10 10 0 0 1 10 10");
    try expectSame("M0 0 A10,10,0,1110,10", "M0 0 A10 10 0 1 1 10 10");
    try expectSame("M0 0a10 10 0 00-10-10", "M0 0 a10 10 0 0 0 -10 -10");
    try expectSame("M0 0 a5 5 0 015 5 5 5 0 015 5", "M0 0 a5 5 0 0 1 5 5 a5 5 0 0 1 5 5");
}

test "numbers may run into each other" {
    try expectPoints("M1.5.5-2-3", &.{ .{ 1.5, 0.5 }, .{ -2, -3 } });
    try expectPoints("M1e1+2L.5,-.5", &.{ .{ 10, 2 }, .{ 0.5, -0.5 } });
}

test "close path returns to the subpath start" {
    const subpaths = try parse("M5 5 L15 5 L15 15 Z m1 1 l2 0 z");
    defer path.freeSubpaths(gpa, subpaths);
    try std.testing.expectEqual(@as(usize, 2), subpaths.len);
    try std.testing.expect(subpaths[0].closed and subpaths[1].closed);
    try std.testing.expectEqual(@as(f32, 6), subpaths[1].points[0].x);
    try std.testing.expectEqual(@as(f32, 6), subpaths[1].points[0].y);
}

test "drawing after close path starts at the closed start point" {
    for ([_][]const u8{
        "M1 2 L10 2 L10 9 Z L20 20",
        "M1 2 L10 2 L10 9 z l19 18",
        "M1 2 L10 2 L10 9 Z Z L20 20",
    }) |d| {
        const subpaths = try parse(d);
        defer path.freeSubpaths(gpa, subpaths);
        try std.testing.expectEqual(@as(usize, 2), subpaths.len);
        try std.testing.expectEqual(@as(usize, 2), subpaths[1].points.len);
        try std.testing.expectEqual(@as(f32, 1), subpaths[1].points[0].x);
        try std.testing.expectEqual(@as(f32, 2), subpaths[1].points[0].y);
        try std.testing.expectEqual(@as(f32, 20), subpaths[1].points[1].x);
    }
    // Curves and arcs too: the flattened curve begins with the start point.
    for ([_][]const u8{
        "M1 2 H10 V9 Z C1 12 11 12 11 2",
        "M1 2 H10 V9 Z Q6 12 11 2",
        "M1 2 H10 V9 Z A5 5 0 0 1 11 2",
    }) |d| {
        const subpaths = try parse(d);
        defer path.freeSubpaths(gpa, subpaths);
        try std.testing.expectEqual(@as(f32, 1), subpaths[1].points[0].x);
        try std.testing.expectEqual(@as(f32, 2), subpaths[1].points[0].y);
    }
}

test "path data that cannot be read is an error" {
    for ([_][]const u8{ "10 10", ",", "M0 0 X 1 1", "M0 0 Z 5 5", "M0 0 L1 1 e" }) |d| {
        if (parse(d)) |subpaths| {
            defer path.freeSubpaths(gpa, subpaths);
            // A lone separator is empty data.
            try std.testing.expectEqualStrings(",", d);
            try std.testing.expectEqual(@as(usize, 0), subpaths.len);
        } else |err| try std.testing.expectEqual(error.InvalidPath, err);
    }
    // A command short of numbers ends the path where it is.
    try expectPoints("M0 0 L5 5 L7", &.{ .{ 0, 0 }, .{ 5, 5 } });
    try expectPoints("M0 0 A5 5 0 2 1 9 9", &.{.{ 0, 0 }});
}

test "path point, command and segment limits" {
    try std.testing.expectError(error.PointLimitExceeded, path.parsePathData(gpa, "M0 0 1 1 2 2", .{ .max_total_points = 2 }));
    try std.testing.expectError(error.CommandLimitExceeded, path.parsePathData(gpa, "M0 0 1 1 2 2", .{ .max_commands = 2 }));
    const at_limit = try path.parsePathData(gpa, "M0 0 1 1 2 2", .{ .max_commands = 3, .max_total_points = 3 });
    path.freeSubpaths(gpa, at_limit);
    // Fewer segments than a curve would like, down to none, never panics.
    for ([_]usize{ 0, 1, 3, 5, std.math.maxInt(usize) }) |most| {
        const curve = try path.parsePathData(gpa, "M0 0 C0 9 9 9 9 0 Q4 4 0 0 A5 5 0 0 1 9 9", .{ .max_segments_per_curve = most });
        path.freeSubpaths(gpa, curve);
        const ellipse = try path.buildEllipse(gpa, 0, 0, 9, 9, .{ .max_segments_per_curve = @min(most, 64) });
        path.freeSubpaths(gpa, ellipse);
    }
    const one = try path.parsePathData(gpa, "M0 0 C0 9 9 9 9 0", .{ .max_segments_per_curve = 1 });
    defer path.freeSubpaths(gpa, one);
    try std.testing.expectEqual(@as(usize, 2), one[0].points.len);
}

test "shape outlines" {
    const rect = try path.buildRect(gpa, 1, 2, 3, 4, 0, 0, .{});
    defer path.freeSubpaths(gpa, rect);
    try std.testing.expectEqual(@as(usize, 4), rect[0].points.len);
    try std.testing.expect(rect[0].closed);

    const empty = try path.buildRect(gpa, 1, 2, 0, 4, 0, 0, .{});
    defer path.freeSubpaths(gpa, empty);
    try std.testing.expectEqual(@as(usize, 0), empty.len);

    const poly = try path.buildPoly(gpa, "0,0 4,0 4,4 7", true, .{});
    defer path.freeSubpaths(gpa, poly);
    try std.testing.expectEqual(@as(usize, 3), poly[0].points.len);
    try std.testing.expect(poly[0].closed);

    const line = try path.buildLine(gpa, 0, 0, 4, 4, .{});
    defer path.freeSubpaths(gpa, line);
    try std.testing.expectEqual(@as(usize, 2), line[0].points.len);
}
