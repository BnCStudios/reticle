//! Axis-preserving CSS transforms on a real used border box.
//! This is a symbolic composition, not a permit to paint. The intake
//! must prove a passive, rectangular, unclipped, non-overlapping leaf.
//! CSS Transforms 1 §3, §7, §9: apply the rightmost function first.
const std = @import("std");
const number = @import("font_length.zig").number;
const T = @import("translate_values.zig");
const Origin = @import("transform_origin.zig");
const E = error{UnsupportedValue};
const unsupported = error.UnsupportedValue;
const ws = " \t\r\n\x0c";
const eq = std.ascii.eqlIgnoreCase;
const Pair = [2]f64;
const min_factor: f64 = 0x1p-16;

const Axis = struct {
    factor: f64 = 1,
    displacement: T.Axis = .{},

    // [a t] [b u] = [a*b  t+a*u]. Percentages stay symbolic until
    // after layout; resolving them against an intermediate scale is wrong.
    fn append(a: *Axis, b: Axis) E!void {
        const f = a.factor * b.factor;
        if (!std.math.isFinite(f) or @abs(f) > 64 or @abs(f) < min_factor) return unsupported;
        const p = b.displacement;
        a.displacement = try a.displacement.plus(.{
            .px = a.factor * p.px,
            .percent = a.factor * p.percent,
            .em = a.factor * p.em,
            .rem = a.factor * p.rem,
        });
        a.factor = f;
    }
};
const Term = struct { x: Axis = .{}, y: Axis = .{} };

// Reject nonzero coefficients rounded to zero before proving planarity.
fn scalar(raw: []const u8) E!f64 {
    const n = number(raw) orelse return unsupported;
    if (n == 0) {
        for (raw) |ch| {
            if (ch == 'e' or ch == 'E') break;
            if (ch >= '1' and ch <= '9') return unsupported;
        }
    }
    return n;
}

fn ratio(raw: []const u8) E!f64 {
    const value = if (std.mem.endsWith(u8, raw, "%")) (try scalar(raw[0 .. raw.len - 1])) / 100 else try scalar(raw);
    if (@abs(value) > 64 or @abs(value) < min_factor) return unsupported;
    return value;
}

fn matrix(args: []const []const u8) E!Term {
    // No approximation of skew, rotation, perspective, or a collapsed
    // plane by an enclosing rectangle. Off-axis matrices have other owners.
    if (args.len != 6 or (try scalar(args[1])) != 0 or (try scalar(args[2])) != 0) return unsupported;
    return .{
        .x = .{ .factor = try scalar(args[0]), .displacement = .{ .px = try scalar(args[4]) } },
        .y = .{ .factor = try scalar(args[3]), .displacement = .{ .px = try scalar(args[5]) } },
    };
}

fn parseTerm(name: []const u8, contents: []const u8) E!Term {
    var fields: [6][]const u8 = undefined;
    var n: usize = 0;
    var it = std.mem.splitScalar(u8, contents, ',');
    while (it.next()) |raw| {
        if (n == fields.len) return unsupported;
        fields[n] = std.mem.trim(u8, raw, ws);
        if (fields[n].len == 0) return unsupported;
        n += 1;
    }
    if (n == 0) return unsupported;
    const args = fields[0..n];
    if (eq(name, "matrix")) return matrix(args);
    if (eq(name, "scale")) {
        if (n > 2) return unsupported;
        const x = try ratio(args[0]);
        return .{ .x = .{ .factor = x }, .y = .{ .factor = if (n == 2) try ratio(args[1]) else x } };
    }
    if (eq(name, "scaleX") and n == 1) return .{ .x = .{ .factor = try ratio(args[0]) } };
    if (eq(name, "scaleY") and n == 1) return .{ .y = .{ .factor = try ratio(args[0]) } };
    if (eq(name, "translate") and n <= 2) return .{
        .x = .{ .displacement = try T.axis(args[0]) },
        .y = .{ .displacement = if (n == 2) try T.axis(args[1]) else .{} },
    };
    if (eq(name, "translateX") and n == 1) return .{ .x = .{ .displacement = try T.axis(args[0]) } };
    if (eq(name, "translateY") and n == 1) return .{ .y = .{ .displacement = try T.axis(args[0]) } };
    return unsupported;
}

/// A fallback after the ordinary translation, signed exchange and rotation
/// parsers. Do not reclassify an unsupported translation as a new owner.
pub fn parse(raw: []const u8) E!T.Value {
    var rest = std.mem.trim(u8, raw, ws);
    if (rest.len > 512) return unsupported;
    var seen_linear = false;
    var count: usize = 0;
    var result: Term = .{};
    while (rest.len != 0) {
        if (count == 8) return unsupported;
        count += 1;
        const open = std.mem.indexOfScalar(u8, rest, '(') orelse return unsupported;
        const close = std.mem.indexOfScalarPos(u8, rest, open + 1, ')') orelse return unsupported;
        const name = rest[0..open];
        const term = try parseTerm(name, rest[open + 1 .. close]);
        if (eq(name, "matrix") or eq(name, "scale") or eq(name, "scaleX") or eq(name, "scaleY")) seen_linear = true;
        try result.x.append(term.x);
        try result.y.append(term.y);
        rest = std.mem.trim(u8, rest[close + 1 ..], ws);
    }
    if (!seen_linear) return unsupported;
    const sx = result.x.factor;
    const sy = result.y.factor;
    const x = result.x.displacement;
    const y = result.y.displacement;
    const identity = sx == 1 and sy == 1 and std.meta.eql(x, T.Axis{}) and std.meta.eql(y, T.Axis{});
    return .{ .enabled = true, .identity_context = identity, .exchange = .{ .diagonal = .{ sx, sy } }, .x = x, .y = y };
}

pub const Projection = struct {
    factors: Pair,
    offset: Pair,
    min: Pair,
    max: Pair,

    pub fn toLocal(self: Projection, point: Pair) Pair {
        return .{ (point[0] - self.offset[0]) / self.factors[0], (point[1] - self.offset[1]) / self.factors[1] };
    }
};

fn used(a: T.Axis, dimension: f64) E!f64 {
    if (a.em != 0 or a.rem != 0) return unsupported;
    const d = a.px + a.percent * dimension / 100;
    if (!std.math.isFinite(d) or @abs(d) > 32768) return unsupported;
    return d;
}

/// Resolve the origin once around the whole list. Keep the signed inverse
/// distinct from its painted coverage, including both reflection axes.
pub fn bind(t: T.Value, origin: ?Origin.Value, start: Pair, size: Pair) E!Projection {
    const shape = t.exchange orelse return unsupported;
    if (!t.enabled or t.identity_context or t.reflected() or t.planar_rotation_rad != null or shape != .diagonal)
        return unsupported;
    const factors = shape.diagonal;
    const p = try Origin.used(origin, .{ .css_border = .{ .width = size[0], .height = size[1] } });
    const pivot = Pair{ p.x, p.y };
    const delta = Pair{ try used(t.x, size[0]), try used(t.y, size[1]) };
    var out: Projection = .{ .factors = factors, .offset = undefined, .min = undefined, .max = undefined };
    inline for (0..2) |i| {
        const f = factors[i];
        if (size[i] <= 0 or !std.math.isFinite(f) or @abs(f) > 64 or @abs(f) < min_factor) return unsupported;
        const first = start[i] + delta[i] + (1 - f) * pivot[i];
        const last = first + size[i] * f;
        if (!std.math.isFinite(first) or !std.math.isFinite(last) or first == last) return unsupported;
        out.offset[i] = first;
        out.min[i] = @min(first, last);
        out.max[i] = @max(first, last);
    }
    return out;
}

test "diagonal order keeps font and percentage bases and uses one pivot" {
    const t = std.testing;
    const a = try (try parse("scale(200%, 50%) translate(25%, 1em) translateY(1rem)")).withFont(12, 16);
    const b = try (try parse("translate(25%, 1em) translateY(1rem) scale(2, .5)")).withFont(12, 16);
    const aa = try bind(a, Origin.Value.zero, .{ 10, 30 }, .{ 80, 40 });
    const bb = try bind(b, Origin.Value.zero, .{ 10, 30 }, .{ 80, 40 });
    try t.expectEqual(Pair{ 50, 44 }, aa.min);
    try t.expectEqual(Pair{ 30, 58 }, bb.min);
    try t.expectEqual(Pair{ 210, 64 }, aa.max);
    const centered = try bind(try parse("scale(.5)"), null, .{ 0, 0 }, .{ 100, 100 });
    try t.expectEqual(Pair{ 25, 25 }, centered.min);
    try t.expectEqual(Pair{ 75, 75 }, centered.max);
}

test "signed matrix keeps inverse and fractional offsets up to the raster boundary" {
    const t = std.testing;
    const projected = try bind(try parse("matrix(-2,0,0,.5,10.5,20)"), null, .{ 24, 0 }, .{ 12, 80 });
    try t.expectEqual(Pair{ 28.5, 40 }, projected.min);
    try t.expectEqual(Pair{ 52.5, 80 }, projected.max);
    try t.expectEqual(Pair{ 12, 0 }, projected.toLocal(projected.min));
    try t.expectEqual(Pair{ 0, 80 }, projected.toLocal(projected.max));
    const identity = try parse("scaleX(2) scaleX(.5)");
    try t.expect(identity.enabled and identity.identity_context);
    try t.expectError(error.UnsupportedValue, bind(identity, null, .{ 0, 0 }, .{ 10, 10 }));
}

test "mixed, invalid, singular, oversized and out-of-plane transforms cannot acquire a rectangle" {
    for ([_][]const u8{
        "scale(0)",                 "scaleX(1px)",                    "scaleY(100%,1)",            "scale(2 3)",                 "scale(2,)",
        "scale(99)",                "scaleX(2) scaleY(.0000001)",     "scale(1) none",             "scale(.5) rotate(45deg)",    "translate3d(1px,0,5px) scale(2)",
        "matrix(1,0,0,1,50px,0)",   "matrix(1,0,0,1,0,0,1)",          "matrix(1,1e-500,0,1,0,0)",  "matrix(1,0,.0000001,1,0,0)", "matrix(0,1,1,0,0,0)",
        "scale(2) translate(10,0)", "scale(2) translate(10px,0,1px)", "scale(2) scaleX(var(--k))",
    }) |raw| try std.testing.expectError(error.UnsupportedValue, parse(raw));
}
