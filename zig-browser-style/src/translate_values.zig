//! Affine-only translation profile: CSS transforms may compose translations;
//! other transforms and nonzero z remain unsupported. Percentages are
//! deliberately retained symbolically until the actual border box is known.
const std = @import("std");
const font = @import("font_length.zig");
const Origin = @import("transform_origin.zig");
const Tokens = @import("visual_values.zig").Tokens;
const E = error{UnsupportedValue};
const identity = @import("transform_identity.zig");
pub const Axis = struct {
    px: f64 = 0,
    percent: f64 = 0,
    em: f64 = 0,
    rem: f64 = 0,

    fn plus(a: Axis, b: Axis) E!Axis {
        const n: Axis = .{ .px = a.px + b.px, .percent = a.percent + b.percent, .em = a.em + b.em, .rem = a.rem + b.rem };
        if (@abs(n.px) > 32768 or @abs(n.percent) > 10000 or @abs(n.em) > 32768 or @abs(n.rem) > 32768) return error.UnsupportedValue;
        return n;
    }
    pub fn withFont(a: Axis, em: f64, rem: f64) E!Axis {
        return (Axis{ .px = a.px, .percent = a.percent }).plus(.{ .px = a.em * em + a.rem * rem });
    }
    pub fn resolve(a: Axis, border: f64) E!i64 {
        if (a.em != 0 or a.rem != 0 or border < 0 or !std.math.isFinite(border)) return error.UnsupportedValue;
        const px = a.px + a.percent * border / 100;
        const exact = @round(px);
        if (!std.math.isFinite(px) or @abs(px) > 32768 or @abs(px - exact) > 0.000001) return error.UnsupportedValue;
        return @intFromFloat(exact);
    }
};
pub const Exchange = enum { positive_positive, positive_negative, negative_positive, negative_negative };
pub const Value = struct {
    enabled: bool = false,
    // A composite identity list is non-none and still carries a CSS
    // context obligation. Do not erase it when converting fonts or
    // combining it with the independent translate property.
    identity_context: bool = false,
    exchange: ?Exchange = null,
    reflect_x: bool = false,
    reflect_y: bool = false,
    x: Axis = .{},
    y: Axis = .{},
    pub fn plus(a: Value, b: Value) E!Value {
        if (b.reflected() or b.exchange != null) return error.UnsupportedValue;
        return .{ .enabled = a.enabled or b.enabled, .identity_context = a.identity_context or b.identity_context, .exchange = a.exchange, .reflect_x = a.reflect_x, .reflect_y = a.reflect_y, .x = try a.x.plus(b.x), .y = try a.y.plus(b.y) };
    }
    pub fn withFont(a: Value, em: f64, rem: f64) E!Value {
        return .{ .enabled = a.enabled, .identity_context = a.identity_context, .exchange = a.exchange, .reflect_x = a.reflect_x, .reflect_y = a.reflect_y, .x = try a.x.withFont(em, rem), .y = try a.y.withFont(em, rem) };
    }
    pub fn reflected(t: Value) bool {
        return t.reflect_x or t.reflect_y;
    }
    /// The bounds of a uniform rectangle under T(pivot) S(-1) T(-pivot).
    pub fn boundaryShift(t: Value, origin: ?Origin.Value, w: f64, h: f64) E![2]i64 {
        // The shift-only renderer cannot implicitly take ownership of
        // a non-none identity context even when numerical displacement is 0.
        if (t.exchange != null or t.identity_context) return error.UnsupportedValue;
        const x = try t.x.resolve(w);
        const y = try t.y.resolve(h);
        if (!t.reflected()) return .{ x, y };
        const p = try Origin.used(origin, .{ .css_border = .{ .width = w, .height = h } });
        return .{ x + try (Axis{ .px = if (t.reflect_x) 2 * p.x - w else 0 }).resolve(0), y + try (Axis{ .px = if (t.reflect_y) 2 * p.y - h else 0 }).resolve(0) };
    }
};
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t\r\n\x0c");
}
fn axis(raw: []const u8) E!Axis {
    const n = font.parse(trim(raw)) orelse return error.UnsupportedValue;
    const v = switch (n.unit) {
        .px => Axis{ .px = n.magnitude },
        .percent => Axis{ .percent = n.magnitude },
        .em => Axis{ .em = n.magnitude },
        .rem => Axis{ .rem = n.magnitude },
    };
    return (Axis{}).plus(v);
}
pub fn individual(raw: []const u8) E!Value {
    if (eq(trim(raw), "none")) return .{};
    var tokens: Tokens = .{ .raw = raw };
    const x = (tokens.next() catch return error.UnsupportedValue) orelse return error.UnsupportedValue;
    const y = tokens.next() catch return error.UnsupportedValue;
    const z = tokens.next() catch return error.UnsupportedValue;
    if (z) |c| {
        const n = try axis(c);
        if (n.percent != 0 or std.mem.endsWith(u8, c, "%") or n.px != 0 or n.em != 0 or n.rem != 0) return error.UnsupportedValue;
        if ((tokens.next() catch return error.UnsupportedValue) != null) return error.UnsupportedValue;
    }
    return .{ .enabled = true, .x = try axis(x), .y = if (y) |b| try axis(b) else .{} };
}
pub fn list(raw: []const u8) E!Value {
    var source = trim(raw);
    if (eq(source, "none")) return .{};
    if (identity.classify(source)) |role| {
        if (role == .identity_transform) return .{ .enabled = true, .identity_context = true };
    } else |_| {}
    if (std.mem.indexOfScalar(u8, source, '(')) |open| reflection: {
        const name = source[0..open];
        const x_only = eq(name, "scaleX");
        const y_only = eq(name, "scaleY");
        if (!x_only and !y_only and !eq(name, "scale")) break :reflection;
        if (source[source.len - 1] != ')' or std.mem.indexOfScalarPos(u8, source, open + 1, ')') != source.len - 1)
            return error.UnsupportedValue;
        var args = std.mem.splitScalar(u8, source[open + 1 .. source.len - 1], ',');
        const x = font.number(trim(args.next().?)) orelse return error.UnsupportedValue;
        const y = if (args.next()) |second| blk: {
            if (x_only or y_only) return error.UnsupportedValue;
            break :blk font.number(trim(second)) orelse return error.UnsupportedValue;
        } else x;
        if (args.next() != null or (x != 1 and x != -1) or (y != 1 and y != -1) or (x == 1 and y == 1)) return error.UnsupportedValue;
        return .{ .enabled = true, .reflect_x = !y_only and x == -1, .reflect_y = !x_only and y == -1 };
    }
    var out: Value = .{ .enabled = true };
    var count: u8 = 0;
    while (source.len > 0) {
        if (count == 8) return error.UnsupportedValue;
        const open = std.mem.indexOfScalar(u8, source, '(') orelse return error.UnsupportedValue;
        const close = std.mem.indexOfScalarPos(u8, source, open + 1, ')') orelse return error.UnsupportedValue;
        const name = source[0..open];
        var args = std.mem.splitScalar(u8, source[open + 1 .. close], ',');
        const a = try axis(args.next() orelse return error.UnsupportedValue);
        const b = args.next();
        if (eq(name, "translateX") or eq(name, "translateY")) {
            if (b != null) return error.UnsupportedValue;
            if (eq(name, "translateX")) out.x = try out.x.plus(a) else out.y = try out.y.plus(a);
        } else if (eq(name, "translate")) {
            out.x = try out.x.plus(a);
            if (b) |second| out.y = try out.y.plus(try axis(second));
            if (args.next() != null) return error.UnsupportedValue;
        } else return error.UnsupportedValue;
        source = trim(source[close + 1 ..]);
        count += 1;
    }
    if (count == 0) return error.UnsupportedValue;
    return out;
}
test "translate lists preserve independent typed coefficients and order-neutral translation sums" {
    const t = try (try list("translate(25%, 5px) translateX(-1em) translateY(2rem)")).withFont(20, 16);
    try std.testing.expectEqual(@as(i64, 30), try t.x.resolve(200));
    try std.testing.expectEqual(@as(i64, 37), try t.y.resolve(20));
    const n = try individual("-10% 20px 0px");
    try std.testing.expectEqual(@as(i64, -10), try n.x.resolve(100));
    try std.testing.expectError(error.UnsupportedValue, n.x.resolve(99));
    try std.testing.expectError(error.UnsupportedValue, list("translate(10px) rotate(2deg)"));
    try std.testing.expectError(error.UnsupportedValue, individual("1px 2px 1px"));
}

test "identity context survives font resolution and individual translate" {
    const t = std.testing;
    const identity_value = try list("translate3d(0,0,0) rotate(0deg) skewX(0) skewY(0) scaleX(1) scaleY(1)");
    const none = try list("none");
    try t.expect(identity_value.enabled and identity_value.identity_context);
    try t.expect(!none.enabled and !none.identity_context);
    const combo = try (try identity_value.plus(try individual("2em 0"))).withFont(16, 16);
    try t.expect(combo.enabled and combo.identity_context);
    try t.expectEqual(@as(i64, 32), try combo.x.resolve(0));
    try t.expectError(error.UnsupportedValue, combo.boundaryShift(null, 100, 50));
    try t.expectError(error.UnsupportedValue, list("translate3d(4px,0,0) rotate(0deg)"));
    try t.expectError(error.UnsupportedValue, list("rotate(1deg) scaleX(1)"));
    const legacy = try list("translateX(4px)");
    try t.expect(legacy.enabled and !legacy.identity_context);
    try t.expectEqual([2]i64{ 4, 0 }, try legacy.boundaryShift(null, 100, 50));
}
