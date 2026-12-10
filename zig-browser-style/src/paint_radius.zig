//! Typed specified/computed corner radii; percentages keep independent
//! horizontal and vertical border-box bases until real used geometry.
const std = @import("std");
const font = @import("font_length.zig");
const Tokens = @import("visual_values.zig").Tokens;

pub const Error = error{UnsupportedValue};
pub const Axis = union(enum) {
    percent: f64,
    px: f64,
    font_relative: font.Length,

    pub fn computed(axis: Axis, em: f64, rem: f64) Error!Axis {
        if (axis != .font_relative) return axis;
        const px = axis.font_relative.resolve(em, rem);
        if (!std.math.isFinite(px) or px < 0 or px > 1048576) return error.UnsupportedValue;
        return .{ .px = px };
    }
    pub fn used(axis: Axis, basis: f64) Error!f64 {
        return switch (axis) {
            .px => |n| n,
            .percent => |n| n * basis / 100,
            .font_relative => error.UnsupportedValue,
        };
    }
    pub fn isZero(axis: Axis) bool {
        return switch (axis) {
            .px, .percent => |n| n == 0,
            .font_relative => |n| n.magnitude == 0,
        };
    }
};
pub const Pair = struct {
    x: Axis = .{ .px = 0 },
    y: Axis = .{ .px = 0 },
    pub fn computed(p: Pair, em: f64, rem: f64) Error!Pair {
        return .{ .x = try p.x.computed(em, rem), .y = try p.y.computed(em, rem) };
    }
    pub fn square(p: Pair) bool {
        return p.x.isZero() or p.y.isZero();
    }
};
pub const Corner = struct { x: f64 = 0, y: f64 = 0 };
pub const Used = [4]Corner;
pub const Specified = [4]Pair;
pub const Side = enum { top_left, top_right, bottom_right, bottom_left };

pub fn squareAll(p: Specified) bool {
    for (p) |pair| if (!pair.square()) return false;
    return true;
}
// Radius axes are measured only after Chromium's absolute used CSS length
// range is applied. The stock reference exposes this exact ceiling via
// computedStyleMap(), even when the CSSOM string rounds it to 3.35544e+07px.
const large_absolute_px_ceiling: f64 = 33554428;

fn dim(raw: []const u8) Error!Axis {
    const d = font.parse(raw) orelse return error.UnsupportedValue;
    if (!std.math.isFinite(d.magnitude) or d.magnitude < 0) return error.UnsupportedValue;
    if (d.magnitude > 1048576) {
        if (d.unit != .px) return error.UnsupportedValue;
        // Clamp each authored computed length *before* the used common
        // collision scale. Never clamp to a box dimension or lose ratios
        // between still-distinct corners. Keep the previously admitted
        // small-unit path unchanged.
        const absolute: f32 = @floatCast(@min(d.magnitude, large_absolute_px_ceiling));
        return .{ .px = @floatCast(absolute) };
    }
    return switch (d.unit) {
        .px => .{ .px = d.magnitude },
        .percent => .{ .percent = d.magnitude },
        .em, .rem => .{ .font_relative = d },
    };
}
const List = struct {
    entries: [4]Axis = undefined,
    len: usize = 0,
    fn parse(raw: []const u8, cap: usize) Error!List {
        var it: Tokens = .{ .raw = raw };
        var out: List = .{};
        while (it.next() catch return error.UnsupportedValue) |token| {
            if (out.len == cap) return error.UnsupportedValue;
            out.entries[out.len] = try dim(token);
            out.len += 1;
        }
        if (out.len == 0) return error.UnsupportedValue;
        return out;
    }
    fn expanded(v: List) [4]Axis {
        return .{ v.entries[0], if (v.len >= 2) v.entries[1] else v.entries[0], if (v.len >= 3) v.entries[2] else v.entries[0], if (v.len >= 4) v.entries[3] else if (v.len >= 2) v.entries[1] else v.entries[0] };
    }
};
pub fn corner(raw: []const u8) Error!Pair {
    const a = try List.parse(raw, 2);
    return .{ .x = a.entries[0], .y = a.entries[a.len - 1] };
}
pub fn shorthand(raw: []const u8) Error!Specified {
    const slash = std.mem.indexOfScalar(u8, raw, '/');
    const xs = (try List.parse(if (slash) |i| raw[0..i] else raw, 4)).expanded();
    const ys = if (slash) |i| (try List.parse(raw[i + 1 ..], 4)).expanded() else xs;
    var out: Specified = undefined;
    for (&out, xs, ys) |*pair, x, y| pair.* = .{ .x = x, .y = y };
    return out;
}
fn factor(side: f64, sum: f64) f64 {
    return if (sum > side) side / sum else 1;
}
pub fn scaleCorners(raw: Used, width: f64, height: f64) Used {
    // One CSS common factor for all radii when adjacent corners overlap.
    const x = @min(factor(width, raw[0].x + raw[1].x), factor(width, raw[3].x + raw[2].x));
    const y = @min(factor(height, raw[0].y + raw[3].y), factor(height, raw[1].y + raw[2].y));
    const f = @min(x, y);
    var out = raw;
    for (&out) |*c| c.* = if (c.x == 0 or c.y == 0 or f == 0) .{} else .{ .x = c.x * f, .y = c.y * f };
    return out;
}
pub fn resolve(raw: Specified, width: f64, height: f64) Error!Used {
    var used: Used = undefined;
    for (raw, &used) |p, *target| target.* = if (p.square()) .{} else .{ .x = try p.x.used(width), .y = try p.y.used(height) };
    return scaleCorners(used, width, height);
}
test "four corner slash expansion preserves axis bases and one global scale" {
    const raw = try shorthand("20px 80% 40px / 10px 50%");
    const used = try resolve(raw, 100, 50);
    try std.testing.expectApproxEqAbs(@as(f64, 40) * 100 / 120, used[2].x, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 25) * 100 / 120, used[1].y, 0.00001);
    const zero = try resolve(try shorthand("0 / 50%"), 100, 50);
    for (zero) |c| try std.testing.expect(c.x == 0 and c.y == 0);
    try std.testing.expectError(error.UnsupportedValue, shorthand("5px /"));
    try std.testing.expectError(error.UnsupportedValue, corner("-1px"));
}

test "large absolute radii saturate before the common corner collision scale" {
    const cap = large_absolute_px_ceiling;
    const mixed = try shorthand("3.40282e38px 50000000px");
    for (mixed) |pair| {
        try std.testing.expectEqual(cap, pair.x.px);
        try std.testing.expectEqual(cap, pair.y.px);
    }
    const actual = try resolve(mixed, 160, 50);
    for (actual) |r| {
        try std.testing.expectApproxEqAbs(@as(f64, 25), r.x, 0.00001);
        try std.testing.expectApproxEqAbs(@as(f64, 25), r.y, 0.00001);
    }
    try std.testing.expectEqual(@as(f64, 1048576.125), (try corner("1048576.07px")).x.px);
    try std.testing.expectEqual(@as(f64, 16777216), (try corner("16777217px")).x.px);
    try std.testing.expectEqual(@as(f64, 33554424), (try corner("33554425px")).x.px);
    try std.testing.expectEqual(cap, (try corner("33554430px")).x.px);
    try std.testing.expectError(error.UnsupportedValue, corner("3.40282e38%"));
    try std.testing.expectError(error.UnsupportedValue, corner("-1e30px"));
}
