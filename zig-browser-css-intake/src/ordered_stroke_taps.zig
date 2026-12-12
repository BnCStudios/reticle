//! Bounded ordered device hairline taps. Shared fixed-point line walk
//! from the independently checked physical hairline raster; a tap is
//! never flattened to coverage union/max or treated as a fill contour.
const std = @import("std");
const svg = @import("svg_symbols.zig");
const hold = error.UnprovedNativeStrokeCoverage;
const fix: i32 = 65_536;
const sub: i32 = 64;
const max_taps = 4096;
pub const XY = struct { x: f32, y: f32 };
pub const Tap = struct { x: u16, y: u16, coverage: u8 };
pub const Cubic = struct { from: XY, c0: XY, c1: XY, to: XY };
pub const CurveFeed = struct {
    ctx: *const anyopaque,
    // A caller still needs independent differential proof for its
    // subdivision profile. No curve policy is implicit in this kernel.
    flatten: *const fn (*const anyopaque, Cubic, []XY) anyerror!usize,
};
// This narrow device phase is derived from tangent geometry, not a
// shape name or sampled image: integral radius 1..3, half-device
// endpoints, two perpendicular tangent arms and conventional quarter
// cubic control distances. Other curves retain the normal refusal.
const quarter_context: u8 = 0;
pub fn quarterAtOnePhysicalPixel() CurveFeed {
    return .{ .ctx = &quarter_context, .flatten = flattenQuarter };
}

const quarter_kappa: f64 = 0.5522847498307936;
fn closeEnough(a: f64, b: f64) bool {
    // Authored quarter segments commonly preserve five or more decimals.
    // This bounds control-position error, not the accepted raster delta.
    return @abs(a - b) <= 0.00001;
}

fn halfPixel(px: f32) bool {
    return std.math.isFinite(px) and px - @floor(px) == 0.5;
}

fn bezier(a: f32, b: f32, c: f32, d: f32, t: f64) f32 {
    @setFloatMode(.strict);
    const o = 1 - t;
    return @floatCast(@as(f64, a) * o * o * o + 3 * @as(f64, b) * o * o * t + 3 * @as(f64, c) * o * t * t + @as(f64, d) * t * t * t);
}

fn flattenQuarter(_: *const anyopaque, c: Cubic, out: []XY) !usize {
    const refusal = error.UnprovedNativeStrokeCurve;
    const a = c.from;
    const b = c.to;
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const radius = @abs(dx);
    if (!halfPixel(a.x) or !halfPixel(a.y) or !halfPixel(b.x) or !halfPixel(b.y) or
        radius != @abs(dy) or radius != @floor(radius) or radius < 1 or radius > 3)
        return refusal;
    const k = quarter_kappa;
    const vertical_first = c.c0.x == a.x and c.c1.y == b.y and
        closeEnough(c.c0.y, @as(f64, a.y) + @as(f64, dy) * k) and closeEnough(c.c1.x, @as(f64, b.x) - @as(f64, dx) * k);
    const horizontal_first = c.c0.y == a.y and c.c1.x == b.x and
        closeEnough(c.c0.x, @as(f64, a.x) + @as(f64, dx) * k) and closeEnough(c.c1.y, @as(f64, b.y) - @as(f64, dy) * k);
    if (!(vertical_first or horizontal_first)) return refusal;
    const segments: usize = if (radius == 1) 2 else 4;
    if (out.len < segments) return refusal;
    for (0..segments - 1) |idx| {
        const t = @as(f64, @floatFromInt(idx + 1)) / @as(f64, @floatFromInt(segments));
        out[idx] = .{
            .x = bezier(a.x, c.c0.x, c.c1.x, b.x, t),
            .y = bezier(a.y, c.c0.y, c.c1.y, b.y, t),
        };
    }
    out[segments - 1] = b;
    return segments;
}

const Output = struct {
    width: u16,
    height: u16,
    taps: []Tap,
    used: usize = 0,

    fn cover(o: *Output, x: i32, y: i32, coverage: u8) !void {
        if (coverage == 0 or x < 0 or y < 0 or x >= o.width or y >= o.height) return;
        if (o.used == o.taps.len or o.used == max_taps) return hold;
        o.taps[o.used] = .{ .x = @intCast(x), .y = @intCast(y), .coverage = coverage };
        o.used += 1;
    }
};

fn valid(p: XY, width: u16, height: u16) bool {
    return std.math.isFinite(p.x) and std.math.isFinite(p.y) and p.x >= 0 and p.y >= 0 and
        p.x <= @as(f32, @floatFromInt(width)) and p.y <= @as(f32, @floatFromInt(height));
}
pub fn gather(path: []const svg.PathSegment, width: u16, height: u16, curves: ?CurveFeed, scratch: []Tap) ![]const Tap {
    if (width == 0 or height == 0 or width > 64 or height > 64 or path.len == 0 or path.len > 64 or scratch.len == 0)
        return hold;
    var out: Output = .{ .width = width, .height = height, .taps = scratch };
    var point: ?XY = null;
    for (path) |*cmd| {
        const o = cmd.operands();
        if (cmd.command == .move) {
            const next: XY = .{ .x = @floatCast(o[0]), .y = @floatCast(o[1]) };
            if (!valid(next, width, height)) return hold;
            point = next;
            continue;
        }
        const from = point orelse return hold;
        const to: XY = switch (cmd.command) {
            .line => .{ .x = @floatCast(o[0]), .y = @floatCast(o[1]) },
            .horizontal => .{ .x = @floatCast(o[0]), .y = from.y },
            .vertical => .{ .x = from.x, .y = @floatCast(o[0]) },
            .cubic => .{ .x = @floatCast(o[4]), .y = @floatCast(o[5]) },
            else => return hold,
        };
        if (!valid(to, width, height)) return hold;
        if (cmd.command == .cubic) {
            const provider = curves orelse return error.UnprovedNativeStrokeCurve;
            const c0: XY = .{ .x = @floatCast(o[0]), .y = @floatCast(o[1]) };
            const c1: XY = .{ .x = @floatCast(o[2]), .y = @floatCast(o[3]) };
            if (!valid(c0, width, height) or !valid(c1, width, height)) return hold;
            var strokes: [32]XY = undefined;
            const count = try provider.flatten(provider.ctx, .{ .from = from, .c0 = c0, .c1 = c1, .to = to }, &strokes);
            if (count == 0 or count > strokes.len or !std.meta.eql(strokes[count - 1], to)) return hold;
            var prior = from;
            for (strokes[0..count]) |end| {
                if (!valid(end, width, height)) return hold;
                try segment(prior, end, &out, 255);
                prior = end;
            }
        } else try segment(from, to, &out, 255);
        point = to;
    }
    if (out.used == 0) return hold;
    return out.taps[0..out.used];
}

const MajorMinor = struct { major: i32, minor: i32 };
fn segment(a: XY, b: XY, out: *Output, opacity: u8) !void {
    a_checked: {
        if (@abs(a.x) <= 4096 and @abs(a.y) <= 4096 and @abs(b.x) <= 4096 and @abs(b.y) <= 4096) break :a_checked;
        return hold;
    }
    const ax: i32 = @intFromFloat(a.x * sub);
    const ay: i32 = @intFromFloat(a.y * sub);
    const bx: i32 = @intFromFloat(b.x * sub);
    const by: i32 = @intFromFloat(b.y * sub);
    const horizontal = @abs(bx - ax) > @abs(by - ay);
    var start: MajorMinor = if (horizontal) .{ .major = ax, .minor = ay } else .{ .major = ay, .minor = ax };
    var end: MajorMinor = if (horizontal) .{ .major = bx, .minor = by } else .{ .major = by, .minor = bx };
    if (end.major < start.major) std.mem.swap(MajorMinor, &start, &end);
    if (start.major == end.major) return;
    const slope: i32 = @intCast(@divTrunc(@as(i64, end.minor - start.minor) * fix, end.major - start.major));
    const first = @divFloor(start.major, sub);
    const stop = @divFloor(end.major + sub - 1, sub);
    const phase = 32 - @mod(start.major, sub);
    var center: i32 = start.minor * 1024 + @divFloor(slope * phase + 32, sub) + fix / 2;
    var j = first;
    while (j < stop) : (j += 1) {
        const hit: u32 = @intCast(@max(0, @min(end.major, (j + 1) * sub) - @max(start.major, j * sub)));
        const lower = @divFloor(center, fix);
        const mix: u32 = @intCast(@mod(@divFloor(center, 256), 256));
        const up = alpha(255 - mix, hit, opacity);
        const down = alpha(mix, hit, opacity);
        if (horizontal) {
            try out.cover(j, lower - 1, up);
            try out.cover(j, lower, down);
        } else {
            try out.cover(lower - 1, j, up);
            try out.cover(lower, j, down);
        }
        center += slope;
    }
}
fn alpha(weight: u32, coverage: u32, opacity: u8) u8 {
    return @intCast((((weight * coverage) >> 6) * opacity + 127) / 255);
}

test "retained device taps keep repeated passes and refuse unmapped curves" {
    var storage: [16]svg.PathSegment = undefined;
    var taps: [256]Tap = undefined;
    const lines = try svg.decodePath("M.5 2.5H4.5M.5 2.5H4.5", &storage);
    const samples = try gather(lines, 8, 8, null, &taps);
    try std.testing.expect(samples.len > 0 and samples.len % 2 == 0);
    try std.testing.expectEqualSlices(Tap, samples[0 .. samples.len / 2], samples[samples.len / 2 ..]);
    const curve = try svg.decodePath("M1 1C1 2 2 3 4 4", &storage);
    try std.testing.expectError(error.UnprovedNativeStrokeCurve, gather(curve, 8, 8, null, &taps));
}

test "a local quarter stroke resolves radii and rejects offset, shear and non-quarter paths" {
    var points: [8]XY = undefined;
    const one: Cubic = .{ .from = .{ .x = 5.5, .y = 2.5 }, .c0 = .{ .x = 5.5, .y = 3.05228 }, .c1 = .{ .x = 5.94772, .y = 3.5 }, .to = .{ .x = 6.5, .y = 3.5 } };
    try std.testing.expectEqual(@as(usize, 2), try flattenQuarter(&quarter_context, one, &points));
    try std.testing.expectEqualDeep(one.to, points[1]);
    const two: Cubic = .{ .from = .{ .x = 2.5, .y = 4.5 }, .c0 = .{ .x = 2.5, .y = 3.39543 }, .c1 = .{ .x = 3.39543, .y = 2.5 }, .to = .{ .x = 4.5, .y = 2.5 } };
    try std.testing.expectEqual(@as(usize, 4), try flattenQuarter(&quarter_context, two, &points));
    var skew = two;
    skew.c1.y += 0.1;
    try std.testing.expectError(error.UnprovedNativeStrokeCurve, flattenQuarter(&quarter_context, skew, &points));
    var phase = one;
    phase.from.x -= 0.25;
    try std.testing.expectError(error.UnprovedNativeStrokeCurve, flattenQuarter(&quarter_context, phase, &points));
    try std.testing.expectError(error.UnprovedNativeStrokeCurve, flattenQuarter(&quarter_context, two, points[0..2]));
}
