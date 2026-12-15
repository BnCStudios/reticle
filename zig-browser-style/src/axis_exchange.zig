//! Isolated geometry primitive for a CSS signed axis exchange.
//! Not a cascade admission or compositing proof. CSS applies the rightmost
//! matrix first and wraps the entire list in transform-origin translations.
const std = @import("std");
const translate = @import("translate_values.zig");
const Origin = @import("transform_origin.zig");
const font = @import("font_length.zig");
const unit = 64;
const E = error{UnsupportedAxisExchange};
const ws = " \t\r\n\x0c";
pub const Point64 = struct { x: i64, y: i64 };
const Sign = enum(i2) { negative = -1, positive = 1 };
pub const Transform = struct {
    // CSS matrix(a,b,c,d,e,f): the x coefficient of y is c, not b.
    x_from_y: Sign,
    y_from_x: Sign,
    outer_translation: Point64,

    pub fn parse(raw: []const u8) E!Transform {
        const s = trim(raw);
        if (s.len > 256) return error.UnsupportedAxisExchange;
        const at = std.ascii.findIgnoreCase(s, "matrix(") orelse return error.UnsupportedAxisExchange;
        if (s[s.len - 1] != ')') return error.UnsupportedAxisExchange;
        var args = std.mem.splitScalar(u8, s[at + 7 .. s.len - 1], ',');
        var n: [6]f64 = undefined;
        for (&n) |*v| v.* = font.number(trim(args.next() orelse return error.UnsupportedAxisExchange)) orelse return error.UnsupportedAxisExchange;
        if (args.next() != null or n[0] != 0 or n[3] != 0 or n[4] != 0 or n[5] != 0 or
            @abs(n[1]) != 1 or @abs(n[2]) != 1) return error.UnsupportedAxisExchange;
        const prefix = trim(s[0..at]);
        if (std.ascii.eqlIgnoreCase(prefix, "none")) return error.UnsupportedAxisExchange;
        const outer = if (prefix.len != 0) (translate.list(prefix) catch return error.UnsupportedAxisExchange) else translate.Value{};
        return .{
            .outer_translation = .{ .x = try axis64(outer, outer.x), .y = try axis64(outer, outer.y) },
            .x_from_y = if (n[2] < 0) .negative else .positive,
            .y_from_x = if (n[1] < 0) .negative else .positive,
        };
    }

    pub fn fromTyped(value: translate.Value) E!Transform {
        const exchange = value.exchange orelse return error.UnsupportedAxisExchange;
        if (exchange == .diagonal) return error.UnsupportedAxisExchange;
        return .{
            .x_from_y = switch (exchange) {
                .negative_positive, .negative_negative => .negative,
                else => .positive,
            },
            .y_from_x = switch (exchange) {
                .positive_negative, .negative_negative => .negative,
                else => .positive,
            },
            .outer_translation = .{ .x = try axis64(value, value.x), .y = try axis64(value, value.y) },
        };
    }

    pub fn typed(t: Transform) translate.Value {
        const exchange: translate.Exchange = switch (t.x_from_y) {
            .positive => if (t.y_from_x == .positive) .positive_positive else .positive_negative,
            .negative => if (t.y_from_x == .positive) .negative_positive else .negative_negative,
        };
        return .{
            .enabled = true,
            .exchange = exchange,
            .x = .{ .px = @as(f64, @floatFromInt(t.outer_translation.x)) / unit },
            .y = .{ .px = @as(f64, @floatFromInt(t.outer_translation.y)) / unit },
        };
    }

    pub fn determinant(t: Transform) i8 {
        return -@as(i8, @backingInt(t.x_from_y)) * @as(i8, @backingInt(t.y_from_x));
    }

    /// This plan is valid only after normal flow supplies the real border
    /// geometry; it carries both spaces so clips cannot be resolved in the
    /// transposed bounding box by mistake.
    pub fn bind(t: Transform, origin: ?Origin.Value, border_in_page: Point64, width: i64, height: i64) E!Plan {
        if (width <= 0 or height <= 0 or width > 32768 * unit or height > 32768 * unit) return error.UnsupportedAxisExchange;
        const w: f64 = @floatFromInt(width);
        const h: f64 = @floatFromInt(height);
        const p = Origin.used(origin, .{ .css_border = .{ .width = w / unit, .height = h / unit } }) catch return error.UnsupportedAxisExchange;
        const pivot: Point64 = .{ .x = try fixed64(p.x), .y = try fixed64(p.y) };
        const first = try t.pagePoint(.{ .x = 0, .y = 0 }, pivot, border_in_page);
        const far = try t.pagePoint(.{ .x = width, .y = height }, pivot, border_in_page);
        return .{
            .axis = t,
            .base = first,
            .min = .{ .x = @min(first.x, far.x), .y = @min(first.y, far.y) },
            .max = .{ .x = @max(first.x, far.x), .y = @max(first.y, far.y) },
        };
    }

    pub fn pagePoint(t: Transform, local: Point64, pivot: Point64, border_in_page: Point64) E!Point64 {
        const x = @as(i128, border_in_page.x) + pivot.x + t.outer_translation.x +
            @as(i128, @backingInt(t.x_from_y)) * (@as(i128, local.y) - pivot.y);
        const y = @as(i128, border_in_page.y) + pivot.y + t.outer_translation.y +
            @as(i128, @backingInt(t.y_from_x)) * (@as(i128, local.x) - pivot.x);
        return .{
            .x = std.math.cast(i64, x) orelse return error.UnsupportedAxisExchange,
            .y = std.math.cast(i64, y) orelse return error.UnsupportedAxisExchange,
        };
    }
};
pub const Plan = struct {
    axis: Transform,
    base: Point64,
    min: Point64,
    max: Point64,

    pub fn pagePoint(p: Plan, local: Point64) E!Point64 {
        return .{
            .x = std.math.cast(i64, @as(i128, p.base.x) + @as(i128, @backingInt(p.axis.x_from_y)) * local.y) orelse return error.UnsupportedAxisExchange,
            .y = std.math.cast(i64, @as(i128, p.base.y) + @as(i128, @backingInt(p.axis.y_from_x)) * local.x) orelse return error.UnsupportedAxisExchange,
        };
    }
    pub fn localPoint(p: Plan, page: Point64) E!Point64 {
        return .{
            .x = std.math.cast(i64, (@as(i128, page.y) - p.base.y) * @as(i128, @backingInt(p.axis.y_from_x))) orelse return error.UnsupportedAxisExchange,
            .y = std.math.cast(i64, (@as(i128, page.x) - p.base.x) * @as(i128, @backingInt(p.axis.x_from_y))) orelse return error.UnsupportedAxisExchange,
        };
    }
};
fn fixed64(px: f64) E!i64 {
    const n = px * unit;
    if (!std.math.isFinite(n) or @abs(n) > 32768 * unit or @trunc(n) != n) return error.UnsupportedAxisExchange;
    return @intFromFloat(n);
}
fn trim(in: []const u8) []const u8 {
    return std.mem.trim(u8, in, ws);
}
fn axis64(value: translate.Value, a: translate.Axis) E!i64 {
    if (value.reflected() or a.em != 0 or a.rem != 0 or a.percent != 0) return error.UnsupportedAxisExchange;
    return fixed64(a.px);
}

test "page vertices match pinned original reflected peel at its measured border and pivot" {
    const t = try Transform.parse("translate(-112px, -112px) matrix(-0.0000, -1.0000, -1.0000, -0.0000, 0, 0)");
    const border: Point64 = .{ .x = 25 * unit, .y = 3665 * unit + 42 };
    const pivot: Point64 = .{ .x = 605 * unit, .y = 580 * unit };
    const local = [_]Point64{
        .{ .x = 605 * unit, .y = 468 * unit },
        .{ .x = 605 * unit, .y = 580 * unit },
        .{ .x = 493 * unit, .y = 580 * unit },
        .{ .x = 0, .y = 0 },
    };
    const oracle = [_]Point64{
        .{ .x = 630 * unit, .y = 4133 * unit + 42 },
        .{ .x = 518 * unit, .y = 4133 * unit + 42 },
        .{ .x = 518 * unit, .y = 4245 * unit + 42 },
        .{ .x = 1098 * unit, .y = 4738 * unit + 42 },
    };
    for (local, oracle) |vertex, point| try std.testing.expectEqual(point, try t.pagePoint(vertex, pivot, border));
}
test "matrix indices are distinct; unsupported nonuniform, reversed order and unresolved lengths hold" {
    const t = try Transform.parse("translate(0.5px,-1px) matrix(0,1,-1,0,0,0)");
    try std.testing.expectEqual(Point64{ .x = 4 * 64 + 32, .y = 4 * 64 }, try t.pagePoint(
        .{ .x = 4 * 64, .y = 1 * 64 },
        .{ .x = 1 * 64, .y = 2 * 64 },
        .{ .x = 2 * 64, .y = 0 },
    ));
    for ([_][]const u8{
        "matrix(0,1,2,0,0,0)",
        "matrix(0,1,-1,0,4,0)",
        "matrix(0,1,-1,0,0,0) translate(-112px,-112px)",
        "translate(10%,10px) matrix(0,1,-1,0,0,0)",
        "translate(10.01px,0) matrix(0,1,-1,0,0,0)",
        "scaleX(-1) matrix(0,1,-1,0,0,0)",
    }) |raw| try std.testing.expectError(error.UnsupportedAxisExchange, Transform.parse(raw));
}
