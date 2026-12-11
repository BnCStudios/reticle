//! Compact typed transform origins; coordinates are relative to their real reference box.
const std = @import("std");
const cssom = @import("cssom_values.zig");
const font = @import("font_length.zig");
const E = error{UnsupportedValue};
const Unit = enum(u2) { px, em, rem, percent };
const Axis = packed struct(u32) {
    value: i30,
    unit: Unit,
    fn init(n: f64, u: Unit) E!Axis {
        const q = n * 4096;
        if (!std.math.isFinite(q) or @abs(q) > @as(f64, @floatFromInt(std.math.maxInt(i30))) or @abs(q - @round(q)) > 1e-7)
            return error.UnsupportedValue;
        return .{ .value = @intFromFloat(@round(q)), .unit = u };
    }
    fn parse(raw: []const u8) E!Axis {
        for ([_]struct { []const u8, f64 }{ .{ "left", 0 }, .{ "top", 0 }, .{ "center", 50 }, .{ "right", 100 }, .{ "bottom", 100 } }) |pair|
            if (std.ascii.eqlIgnoreCase(raw, pair[0])) return init(pair[1], .percent);
        const length = font.parse(raw) orelse return error.UnsupportedValue;
        return init(length.magnitude, @fromBackingInt(@intCast(@backingInt(length.unit))));
    }
    fn number(a: Axis) f64 {
        return @as(f64, @floatFromInt(a.value)) / 4096;
    }
    fn compute(a: Axis, em: f64, rem: f64) E!Axis {
        return switch (a.unit) {
            .em => init(a.number() * em, .px),
            .rem => init(a.number() * rem, .px),
            else => a,
        };
    }
    fn used(a: Axis, extent: f64) E!f64 {
        return switch (a.unit) {
            .px => a.number(),
            .percent => a.number() * extent / 100,
            else => error.UnsupportedValue,
        };
    }
};
pub const Value = packed struct(u64) {
    x: Axis,
    y: Axis,
    pub const center: Value = .{ .x = .{ .value = 50 * 4096, .unit = .percent }, .y = .{ .value = 50 * 4096, .unit = .percent } };
    pub const zero: Value = .{ .x = .{ .value = 0, .unit = .percent }, .y = .{ .value = 0, .unit = .percent } };
    pub noinline fn parse(raw: []const u8) E!Value {
        const serial = switch (cssom.specified("transform-origin", raw)) {
            .valid => |known| known,
            else => return error.UnsupportedValue,
        };
        var terms = std.mem.tokenizeScalar(u8, serial.slice(), ' ');
        const x = terms.next() orelse return error.UnsupportedValue;
        const y = terms.next() orelse return error.UnsupportedValue;
        // CSSOM normalizes an explicit zero Z away; nonzero Z is not 2D.
        if (terms.next() != null) return error.UnsupportedValue;
        return .{ .x = try Axis.parse(x), .y = try Axis.parse(y) };
    }
    pub fn compute(a: Value, em: f64, rem: f64) E!Value {
        return .{ .x = try a.x.compute(em, rem), .y = try a.y.compute(em, rem) };
    }
};
pub const Point = struct { x: f64, y: f64 };
pub const Reference = union(enum) {
    // Includes outer SVG hosts with an associated CSS layout box.
    css_border: struct { width: f64, height: f64 },
    svg_view_box: struct { x: f64, y: f64, width: f64, height: f64 },
};
pub fn used(specified: ?Value, reference: Reference) E!Point {
    const a: [4]f64 = switch (reference) {
        .css_border => |b| .{ b.width, b.height, 0, 0 },
        .svg_view_box => |b| .{ b.width, b.height, b.x, b.y },
    };
    for (a) |n| if (!std.math.isFinite(n) or @abs(n) > 32768) return error.UnsupportedValue;
    if (a[0] < 0 or a[1] < 0) return error.UnsupportedValue;
    const v = specified orelse if (reference == .svg_view_box) Value.zero else Value.center;
    return .{ .x = a[2] + try v.x.used(a[0]), .y = a[3] + try v.y.used(a[1]) };
}
test "outer SVG uses CSS box; descendant origin uses authored viewBox offset" {
    const outer: Reference = .{ .css_border = .{ .width = 100, .height = 60 } };
    const inner: Reference = .{ .svg_view_box = .{ .x = -30, .y = 10, .width = 50, .height = 40 } };
    try std.testing.expectEqual(Point{ .x = 50, .y = 30 }, try used(null, outer));
    try std.testing.expectEqual(Point{ .x = -30, .y = 10 }, try used(null, inner));
    try std.testing.expectEqual(Point{ .x = -5, .y = 30 }, try used(try Value.parse("center"), inner));
    try std.testing.expectEqual(Point{ .x = 100, .y = 0 }, try used(try Value.parse("top right 0px"), outer));
    try std.testing.expectError(error.UnsupportedValue, Value.parse("center center 1px"));
}
