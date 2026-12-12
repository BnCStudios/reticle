//! Scalar semantics for CSS Values math functions. Parsers retain their
//! own token boundaries, unit conversion and property range checks.
//! https://drafts.csswg.org/css-values-4/#math
const std = @import("std");
pub const Domain = enum { number, angle, quantity };
pub const Strategy = enum { nearest, up, down, to_zero };
pub const Fault = error{ Invalid, Unsupported };
pub const Op = enum {
    min,
    max,
    clamp,
    round,
    mod,
    rem,
    abs,
    sign,
    hypot,
    pow,
    sqrt,
    log,
    exp,
    sin,
    cos,
    tan,
    asin,
    acos,
    atan,
    atan2,

    pub fn starts(raw: []const u8) ?Op {
        const open = std.mem.indexOfScalar(u8, raw, '(') orelse return null;
        for (std.enums.values(Op)) |op| {
            if (std.ascii.eqlIgnoreCase(raw[0..open], @tagName(op))) return op;
        }
        return null;
    }

    pub fn arity(op: Op, n: usize) bool {
        return switch (op) {
            .min, .max, .hypot => n >= 1,
            .clamp => n == 3,
            .round, .log => n == 1 or n == 2,
            .mod, .rem, .pow, .atan2 => n == 2,
            else => n == 1,
        };
    }

    // Multi-argument functions other than log/pow need consistent types.
    // The calling parser still compares the actual CSS dimensions/basis.
    pub fn result(op: Op, domain: Domain) Fault!Domain {
        return switch (op) {
            .sin, .cos, .tan => if (domain != .quantity) .number else error.Invalid,
            .atan2 => .angle,
            .asin, .acos, .atan => if (domain == .number) .angle else error.Invalid,
            .exp, .log, .sqrt, .pow => if (domain == .number) .number else error.Invalid,
            .sign => .number,
            else => domain,
        };
    }
};

pub fn strategy(raw: []const u8) ?Strategy {
    const names = [_][]const u8{ "nearest", "up", "down", "to-zero" };
    for (names, std.enums.values(Strategy)) |s, v| if (std.ascii.eqlIgnoreCase(raw, s)) return v;
    return null;
}

fn negative(x: f64) bool {
    return std.math.signbit(x);
}

fn minmax(x: f64, y: f64, minimum: bool) f64 {
    if (std.math.isNan(x) or std.math.isNan(y)) return std.math.nan(f64);
    if (x == 0 and y == 0) {
        const minus = if (minimum) negative(x) or negative(y) else negative(x) and negative(y);
        return if (minus) -0.0 else 0.0;
    }
    return if (minimum) @min(x, y) else @max(x, y);
}

fn rounding(a: f64, b0: f64, how: Strategy) f64 {
    const b = @abs(b0);
    if (b == 0 or (std.math.isInf(a) and std.math.isInf(b))) return std.math.nan(f64);
    if (std.math.isInf(a)) return a;
    if (std.math.isInf(b)) return switch (how) {
        .nearest, .to_zero => std.math.copysign(@as(f64, 0.0), a),
        .up => if (a > 0) b else std.math.copysign(@as(f64, 0.0), a),
        .down => if (a < 0) -b else std.math.copysign(@as(f64, 0.0), a),
    };
    const q = a / b;
    if (!std.math.isFinite(q)) return a;
    const lower = @floor(q);
    const chosen = switch (how) {
        .nearest => if (q - lower >= 0.5) lower + 1 else lower,
        .up => @ceil(q),
        .down => lower,
        .to_zero => @trunc(q),
    };
    return if (chosen == 0) std.math.copysign(@as(f64, 0.0), a) else chosen * b;
}

fn remainder(a: f64, b: f64, modulus: bool) f64 {
    if (b == 0 or std.math.isInf(a)) return std.math.nan(f64);
    if (modulus and std.math.isInf(b) and negative(a) != negative(b))
        return std.math.nan(f64);
    if (std.math.isInf(b)) return a;
    const r = @rem(a, b);
    if (r == 0) return std.math.copysign(@as(f64, 0.0), if (modulus) b else a);
    return if (modulus and negative(r) != negative(b)) r + b else r;
}

fn trig(op: Op, domain: Domain, a: f64) f64 {
    if (!std.math.isFinite(a)) return std.math.nan(f64);
    if (domain == .angle) {
        // Canonical degrees prevent approximation error at exact
        // multiples of 90 degrees; do not snap nearby values.
        const d = @rem(a, 360.0);
        if (@rem(d, 90.0) == 0) {
            const quadrant: usize = @intFromFloat(@mod(d, 360.0) / 90);
            return switch (op) {
                .sin => ([_]f64{ 0, 1, 0, -1 })[quadrant],
                .cos => ([_]f64{ 1, 0, -1, 0 })[quadrant],
                .tan => if (quadrant % 2 == 0) 0 else if (quadrant == 1) std.math.inf(f64) else -std.math.inf(f64),
                else => unreachable,
            };
        }
        return trig(op, .number, d * (std.math.pi / 180.0));
    }
    return switch (op) {
        .sin => @sin(a),
        .cos => @cos(a),
        .tan => @tan(a),
        else => unreachable,
    };
}

pub fn evaluate(op: Op, domain: Domain, args: []const f64, how: Strategy) Fault!f64 {
    if (!op.arity(args.len) or (op == .round and args.len == 1 and domain != .number)) return error.Invalid;
    _ = try op.result(domain);
    for (args) |v| if (std.math.isNan(v)) return std.math.nan(f64);
    const a = args[0];
    const b = if (args.len >= 2) args[1] else 1;
    return switch (op) {
        .min, .max => value: {
            var result = a;
            for (args[1..]) |v| result = minmax(result, v, op == .min);
            break :value result;
        },
        .clamp => minmax(a, minmax(b, args[2], true), false),
        .round => rounding(a, b, how),
        .mod => remainder(a, b, true),
        .rem => remainder(a, b, false),
        .abs => @abs(a),
        .sign => if (a == 0) a else if (a < 0) -1 else 1,
        .hypot => value: {
            var scale: f64 = 0;
            for (args) |v| scale = @max(scale, @abs(v));
            if (scale == 0 or std.math.isInf(scale)) break :value scale;
            var squares: f64 = 0;
            for (args) |v| {
                const normalized = v / scale;
                squares += normalized * normalized;
            }
            break :value scale * @sqrt(squares);
        },
        .pow => if (@abs(a) == 1 and std.math.isInf(b)) std.math.nan(f64) else std.math.pow(f64, a, b),
        .sqrt => @sqrt(a),
        .exp => @exp(a),
        .log => if (args.len == 1) @log(a) else if (b == 1 or b <= 0 or a < 0)
            std.math.nan(f64)
        else if (a == 0)
            -std.math.inf(f64)
        else if (a == 1)
            0
        else if (std.math.isInf(a))
            a
        else
            @log(a) / @log(b),
        .sin, .cos, .tan => trig(op, domain, a),
        .asin => std.math.asin(a) * (180.0 / std.math.pi),
        .acos => std.math.acos(a) * (180.0 / std.math.pi),
        .atan => std.math.atan(a) * (180.0 / std.math.pi),
        .atan2 => std.math.atan2(a, b) * (180.0 / std.math.pi),
    };
}

test "dimensional function families retain directional and finite semantics" {
    try std.testing.expectEqual(2.0, try evaluate(.round, .number, &.{ 2.0, -1 }, .nearest));
    try std.testing.expectEqual(-2.0, try evaluate(.round, .quantity, &.{ -2.5, 1 }, .nearest));
    try std.testing.expectEqual(2.0, try evaluate(.mod, .quantity, &.{ -3, 5 }, .nearest));
    try std.testing.expectEqual(-3.0, try evaluate(.rem, .quantity, &.{ -3, 5 }, .nearest));
    try std.testing.expectEqual(-2.0, try evaluate(.mod, .quantity, &.{ 3, -5 }, .nearest));
    try std.testing.expect(negative(try evaluate(.round, .number, &.{-0.5}, .nearest)));
    try std.testing.expect(negative(try evaluate(.mod, .number, &.{ 5, -5 }, .nearest)));
    try std.testing.expectEqual(5.0, try evaluate(.hypot, .quantity, &.{ 3, 4 }, .nearest));
    try std.testing.expectEqual(90.0, try evaluate(.atan2, .quantity, &.{ 1, 0 }, .nearest));
    try std.testing.expectEqual(1.0, try evaluate(.sin, .angle, &.{90}, .nearest));
    try std.testing.expectEqual(0.0, try evaluate(.cos, .angle, &.{90}, .nearest));
    try std.testing.expectError(error.Invalid, evaluate(.cos, .quantity, &.{10}, .nearest));
    try std.testing.expectError(error.Invalid, evaluate(.pow, .number, &.{10}, .nearest));
    try std.testing.expect(std.math.isNan(try evaluate(.sqrt, .number, &.{-1}, .nearest)));
}
