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

    pub fn plus(a: Axis, b: Axis) E!Axis {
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
/// Non-scalar rectangular footprints share one material admission gate.
/// A diagonal is never a legacy signed axis swap; its consumer must
/// explicitly handle both coefficients or refuse.
pub const Exchange = union(enum) {
    positive_positive,
    positive_negative,
    negative_positive,
    negative_negative,
    diagonal: [2]f64,
};
pub const Value = struct {
    enabled: bool = false,
    // A composite identity list is non-none and still carries a CSS
    // context obligation. Do not erase it when converting fonts or
    // combining it with the independent translate property.
    identity_context: bool = false,
    exchange: ?Exchange = null,
    planar_rotation_rad: ?f64 = null,
    reflect_x: bool = false,
    reflect_y: bool = false,
    x: Axis = .{},
    y: Axis = .{},
    pub fn plus(a: Value, b: Value) E!Value {
        if (b.reflected() or b.exchange != null or b.planar_rotation_rad != null) return error.UnsupportedValue;
        if (a.planar_rotation_rad != null and (!std.meta.eql(b.x, Axis{}) or !std.meta.eql(b.y, Axis{}) or b.enabled))
            return error.UnsupportedValue;
        return .{ .enabled = a.enabled or b.enabled, .identity_context = a.identity_context or b.identity_context, .exchange = a.exchange, .planar_rotation_rad = a.planar_rotation_rad, .reflect_x = a.reflect_x, .reflect_y = a.reflect_y, .x = try a.x.plus(b.x), .y = try a.y.plus(b.y) };
    }
    pub fn withFont(a: Value, em: f64, rem: f64) E!Value {
        return .{ .enabled = a.enabled, .identity_context = a.identity_context, .exchange = a.exchange, .planar_rotation_rad = a.planar_rotation_rad, .reflect_x = a.reflect_x, .reflect_y = a.reflect_y, .x = try a.x.withFont(em, rem), .y = try a.y.withFont(em, rem) };
    }
    pub fn reflected(t: Value) bool {
        return t.reflect_x or t.reflect_y;
    }
    /// The bounds of a uniform rectangle under T(pivot) S(-1) T(-pivot).
    pub fn boundaryShift(t: Value, origin: ?Origin.Value, w: f64, h: f64) E![2]i64 {
        // The shift-only renderer cannot implicitly take ownership of
        // a non-none identity context even when numerical displacement is 0.
        if (t.exchange != null or t.identity_context or t.planar_rotation_rad != null) return error.UnsupportedValue;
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
pub fn axis(raw: []const u8) E!Axis {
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
    return listImpl(raw, false);
}

pub fn listArchiveLocal(raw: []const u8) E!Value {
    return listImpl(raw, true);
}

fn listImpl(raw: []const u8, normalize_neutral_terms: bool) E!Value {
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
    var exact_neutral = false;
    while (source.len > 0) {
        if (count == 8) return error.UnsupportedValue;
        const open = std.mem.indexOfScalar(u8, source, '(') orelse return error.UnsupportedValue;
        const close = std.mem.indexOfScalarPos(u8, source, open + 1, ')') orelse return error.UnsupportedValue;
        const name = source[0..open];
        // Only the shared exact identity classifier may reduce a
        // non-translation term. Nonzero rotations/skews, near-one scales,
        // unresolved variables and invalid units still refuse.
        if (normalize_neutral_terms) if (identity.classify(source[0 .. close + 1])) |role| {
            if (role != .identity_transform) return error.UnsupportedValue;
            exact_neutral = true;
            source = trim(source[close + 1 ..]);
            count += 1;
            continue;
        } else |_| {};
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
    if (exact_neutral and std.meta.eql(out.x, Axis{}) and std.meta.eql(out.y, Axis{})) out.identity_context = true;
    return out;
}
/// A nonzero 2D rotation with only independently proved identity terms.
/// The ordinary shift parser remains closed. CSS cascade retains this token
/// only for an explicit affine owner; plain layout/paint must still refuse.
pub fn listWithPlanarRotation(raw: []const u8) E!Value {
    var rest = trim(raw);
    var radians: ?f64 = null;
    var count: usize = 0;
    while (rest.len != 0) {
        if (count == 8) return error.UnsupportedValue;
        count += 1;
        const open = std.mem.indexOfScalar(u8, rest, '(') orelse return error.UnsupportedValue;
        const close = std.mem.indexOfScalarPos(u8, rest, open + 1, ')') orelse return error.UnsupportedValue;
        const term = rest[0 .. close + 1];
        if (identity.classify(term)) |role| {
            if (role != .identity_transform) return error.UnsupportedValue;
        } else |_| {
            const name = rest[0..open];
            if (identity.exactPlanarTranslation(name, rest[open + 1 .. close])) {
                rest = trim(rest[close + 1 ..]);
                continue;
            }
            if (!eq(name, "rotate") or radians != null) return error.UnsupportedValue;
            const arg = trim(rest[open + 1 .. close]);
            if (arg.len > 32) return error.UnsupportedValue;
            const Unit = struct { []const u8, f64 };
            for ([_]Unit{ .{ "grad", std.math.pi / 200.0 }, .{ "deg", std.math.pi / 180.0 }, .{ "rad", 1 }, .{ "turn", 2.0 * std.math.pi } }) |u| {
                if (!std.ascii.endsWithIgnoreCase(arg, u[0])) continue;
                const val = font.number(arg[0 .. arg.len - u[0].len]) orelse return error.UnsupportedValue;
                if (!std.math.isFinite(val) or val == 0 or @abs(val) > 32768) return error.UnsupportedValue;
                const r = val * u[1];
                if (!std.math.isFinite(r) or r == 0 or @abs(r) > 1024) return error.UnsupportedValue;
                radians = r;
                break;
            }
            if (radians == null) return error.UnsupportedValue;
        }
        rest = trim(rest[close + 1 ..]);
    }
    return .{ .enabled = true, .planar_rotation_rad = radians orelse return error.UnsupportedValue };
}

test "authored nonzero planar rotation retains context and refuses a scalar shift" {
    const typed = try listWithPlanarRotation("translate(0,0) rotate(2deg) skewX(0) skewY(0) scaleX(1) scaleY(1)");
    try std.testing.expect(typed.enabled and !typed.identity_context and typed.planar_rotation_rad != null);
    try std.testing.expectApproxEqAbs(@as(f64, std.math.pi / 90.0), typed.planar_rotation_rad.?, 1.e-12);
    try std.testing.expectError(error.UnsupportedValue, typed.boundaryShift(null, 100, 30));
    try std.testing.expectError(error.UnsupportedValue, typed.plus(try individual("8px 0")));
    for ([_][]const u8{ "rotate(0)", "rotate(2deg) rotate(-1deg)", "translateX(1px) rotate(2deg)", "rotate(2deg) scaleX(2)", "none rotate(2deg)", "rotate(2foo)" }) |bad|
        try std.testing.expectError(error.UnsupportedValue, listWithPlanarRotation(bad));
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
test "archive-local translated lists compose proved neutral rotation skew and scale" {
    const t = std.testing;
    const moved = try listArchiveLocal("translate(-8px,0) rotate(0) skewX(0rad) skewY(-0) scaleX(1) scaleY(+1.000)");
    try t.expect(moved.enabled and !moved.identity_context);
    try t.expectEqual([2]i64{ -8, 0 }, try moved.boundaryShift(null, 24, 24));
    const stationary = try listArchiveLocal("translateX(4px) rotate(0deg) translateX(-4px) scaleY(1)");
    try t.expect(stationary.enabled and stationary.identity_context);
    try t.expectError(error.UnsupportedValue, stationary.boundaryShift(null, 24, 24));
    for ([_][]const u8{
        "translate(-8px,0) rotate(1deg)", "translate(-8px,0) skewX(.1deg)",     "translate(-8px,0) scaleY(1.000000000000001)",
        "translate(-8px,0) rotate(0bad)", "translate(-8px,0) scaleX(var(--n))", "translate(-8px,0) none",
    }) |invalid| try t.expectError(error.UnsupportedValue, listArchiveLocal(invalid));
}
