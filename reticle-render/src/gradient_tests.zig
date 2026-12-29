//! Colour stops and directions of gradients.

const std = @import("std");
const layout_mod = @import("layout");
const gradient_stops = @import("gradient_stops.zig");
const linear_gradient = @import("linear_gradient.zig");

const testing = std.testing;
const Stop = gradient_stops.ColorStop;
const Position = gradient_stops.StopPosition;
const Direction = linear_gradient.Direction;
const black = layout_mod.Color.black;
const inf = std.math.inf(f32);
const nan = std.math.nan(f32);
const huge = std.math.floatMax(f32);

fn expectStops(positions: []const Position, line: f32, expected: []const f32) !void {
    var stops: [gradient_stops.max_stops]Stop = undefined;
    for (positions, stops[0..positions.len], 0..) |pos, *stop, i| stop.* = .{ .color = .{ .r = @intCast(i) }, .pos = pos };
    var out: [gradient_stops.max_stops]gradient_stops.ResolvedStop = undefined;
    try testing.expectEqual(positions.len, gradient_stops.resolve(stops[0..positions.len], line, &out));
    for (out[0..positions.len], expected, 0..) |stop, t, i| {
        errdefer std.debug.print("stop {d} at {d} instead of {d}\n", .{ i, stop.t, t });
        try testing.expectApproxEqAbs(t, stop.t, 1e-5);
        try testing.expectEqual(i, stop.color.r);
    }
}

test "missing and unordered stops are fixed as CSS has it" {
    try expectStops(&.{ .auto, .auto }, 50, &.{ 0, 1 });
    try expectStops(&.{ .{ .percent = 30 }, .{ .percent = 10 }, .auto }, 100, &.{ 0.3, 0.3, 1 });
    try expectStops(&.{ .auto, .auto, .auto, .{ .px = 60 }, .auto, .auto }, 80, &.{ 0, 0.25, 0.5, 0.75, 0.875, 1 });
    // A missing stop goes between its neighbours after they are in order.
    try expectStops(&.{ .{ .percent = 80 }, .auto, .{ .percent = 20 }, .{ .percent = 90 } }, 1, &.{ 0.8, 0.8, 0.8, 0.9 });
    // The last one may be beyond 100%, and the ones before that count.
    try expectStops(&.{ .auto, .{ .percent = 150 }, .auto }, 1, &.{ 0, 1.5, 1.5 });
    try expectStops(&.{ .{ .percent = -50 }, .auto, .auto }, 1, &.{ -0.5, 0.25, 1 });
    // Lengths on a line without a length.
    try expectStops(&.{ .{ .px = 5 }, .{ .px = 9 } }, 0, &.{ 0, 0 });
}

test "stops without sense count as missing" {
    try expectStops(&.{ .{ .percent = nan }, .{ .px = inf }, .{ .percent = -inf } }, 10, &.{ 0, 0.5, 1 });
    try expectStops(&.{ .{ .px = 5 }, .{ .px = nan }, .{ .px = 10 } }, 10, &.{ 0.5, 0.75, 1 });
    // Huge positions stay finite, also between two of them.
    try expectStops(&.{ .{ .px = -huge }, .auto, .{ .px = huge } }, 1e-3, &.{ -1e30, 0, 1e30 });
}

test "gradients along the sides do not tilt" {
    try testing.expectEqual(0, (Direction{ .angle_rad = std.math.pi }).resolveAxis(100, 1).dx);
    // Near a side is not along it.
    for ([_]f32{ 0.000001, -0.000001, std.math.pi - 0.001, std.math.pi / 2.0 + 0.000002, 16777216 }) |angle| {
        const axis = (Direction{ .angle_rad = angle }).resolveAxis(100, 1);
        try testing.expect(axis.dx != 0 and axis.dy != 0);
        try testing.expectApproxEqAbs(@sin(@as(f64, angle)), axis.dx, 1e-6);
        try testing.expectApproxEqAbs(-@cos(@as(f64, angle)), axis.dy, 1e-6);
    }
    // Every whole quarter, in each unit, however many turns. The next f32 is none.
    for ([_]f32{ 0, 40, -40, 1024, 4096, -65536 }) |more| for (0..4) |i| {
        const quarter = more + @as(f32, @floatFromInt(i));
        for ([_]struct { f32, []const u8 }{ .{ 90, "deg" }, .{ 100, "grad" }, .{ 0.25, "turn" } }) |unit| {
            const whole = quarter * unit[0];
            const axis = try parsedAxis(whole, unit[1]);
            try testing.expectEqual(([4]f32{ 0, 1, 0, -1 })[i], axis[0]);
            try testing.expectEqual(([4]f32{ -1, 0, 1, 0 })[i], axis[1]);
            if (whole == 0) continue;
            for ([_]f32{ inf, -inf }) |towards| {
                const near = try parsedAxis(std.math.nextAfter(f32, whole, towards), unit[1]);
                try testing.expect(near[0] != 0 and near[1] != 0);
            }
        }
    };
    // No number of radians is a quarter exactly, and the nearest one counts.
    for ([_]struct { f32, [2]f32 }{ .{ 6.2831855, .{ 0, -1 } }, .{ 12.566371, .{ 0, -1 } }, .{ -12.566371, .{ 0, -1 } }, .{ 14.137167, .{ 1, 0 } }, .{ 31.415926, .{ 0, -1 } }, .{ -7.8539815, .{ -1, 0 } } }) |c| {
        try testing.expectEqual(c[1], try parsedAxis(c[0], "rad"));
        const near = try parsedAxis(std.math.nextAfter(f32, c[0], inf), "rad");
        try testing.expect(near[0] != 0 and near[1] != 0);
    }
    for ([_]struct { f32, []const u8 }{ .{ 0.000001, "deg" }, .{ -0.000001, "deg" }, .{ 3600.0005, "deg" }, .{ 36000.003, "deg" }, .{ 16777216, "rad" } }) |c| {
        const near = try parsedAxis(c[0], c[1]);
        try testing.expect(near[0] != 0 and near[1] != 0);
    }
}

fn parsedAxis(number: f32, unit: []const u8) ![2]f32 {
    var text: [96]u8 = undefined;
    const css = try std.fmt.bufPrint(&text, "linear-gradient({d}{s}, red, blue)", .{ number, unit });
    errdefer std.debug.print("{s}\n", .{css});
    const parsed = linear_gradient.parseLinearGradient(css, black, .{}) orelse return error.NotParsed;
    const axis = parsed.direction.resolveAxis(100, 1);
    return .{ axis.dx, axis.dy };
}
