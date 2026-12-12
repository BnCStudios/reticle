//! Bounded native A8 contour experiment for integral, uniform circular corners.
//! No selection of browser paint routes, tiling or compositing is implied.
const std = @import("std");
const unit: i64 = 65536;
const tick = unit / 4;
const Point = @Vector(2, f32);
const Quad = [3]Point;
const V = @Vector(2, i64);
const Error = error{ Bounds, Capacity };

const Span = struct { x: i64, y: i64, end_y: i64, slope: i64, inv: i64 = std.math.maxInt(i32), smooth: ?bool = null };
const Edge = struct {
    spans: [512]Span = undefined,
    count: usize = 0,
    fn append(self: *Edge, s: Span) Error!void {
        if (self.count == self.spans.len) return error.Capacity;
        self.spans[self.count] = s;
        self.count += 1;
    }
    fn constSlice(self: *const Edge) []const Span {
        return self.spans[0..self.count];
    }
};
pub const Box = struct { x: u16, y: u16, w: u16, h: u16, radius: u16 };

fn snap(value: i64, grid: i64) i64 {
    return @divFloor(value + @divExact(grid, 2), grid) * grid;
}
fn divide(dx: i64, dy: i64) i64 {
    if (@abs(dy) >= 8 and @abs(dy) < 1024 and @abs(dx) < 4096)
        return @divFloor(dx * @divTrunc(@as(i64, 1 << 22), dy), 64);
    return @divTrunc(dx * unit, dy);
}
fn flatten(out: *Edge, q: Quad, terminal: bool) Error!void {
    var qa = q[0];
    var qc = q[2];
    if (qa[1] > qc[1]) std.mem.swap(Point, &qa, &qc);
    const a: V = @intFromFloat(qa * @as(Point, @splat(256)));
    const b: V = @intFromFloat(q[1] * @as(Point, @splat(256)));
    const c: V = @intFromFloat(qc * @as(Point, @splat(256)));
    if (snap(a[1], 64) == snap(c[1], 64)) return;
    const delta = (a - b - b + c);
    const dx = @abs((-delta[0]) >> 2);
    const dy = @abs((-delta[1]) >> 2);
    const dist = (@max(dx, dy) + @min(dx, dy) / 2 + 16) >> 5;
    const shift: u6 = @intCast(@min(6, @max(1, (64 - @as(u8, @intCast(@clz(dist)))) / 2)));
    const adv: @Vector(2, u6) = @splat(shift - 1);
    const end: V = .{ c[0] * 256, snap(c[1] * 256, tick) };
    var cur: V = .{ a[0] * 256, snap(a[1] * 256, tick) };
    var raw = cur;
    var step = ((b - a) * @as(V, @splat(1024)) + ((delta * @as(V, @splat(512))) >> @as(@Vector(2, u6), @splat(shift)))) >> @as(@Vector(2, u6), @splat(2));
    const accel = ((delta * @as(V, @splat(512))) >> adv) >> @as(@Vector(2, u6), @splat(2));
    const count = @as(usize, 1) << shift;
    for (1..count + 1) |i| {
        var next = end;
        var dx_override: ?i64 = null;
        if (i != count) {
            raw += step >> adv;
            const whole = @abs(step[1] >> (shift - 1)) >= 2 * unit and @abs(step[1]) * 64 > @abs(step[0]);
            next = .{ raw[0], @min(end[1], snap(raw[1], if (whole) unit else tick)) };
            if (whole) {
                const d = (raw[1] - cur[1]) >> 10;
                if (d != 0) {
                    const slope = divide((raw[0] - cur[0]) >> 10, d);
                    next[0] -= (slope * (raw[1] - next[1])) >> 16;
                    dx_override = slope;
                }
            }
            step += accel;
        }
        if (next[1] <= cur[1]) continue;
        const ddx = (next[0] - cur[0]) >> 10;
        const ddy = (next[1] - cur[1]) >> 10;
        const slope = dx_override orelse divide(ddx, ddy);
        const slope6: i64 = @intCast(@abs(slope >> 10));
        const inv: i64 = if (ddx == 0 or slope == 0)
            std.math.maxInt(i32)
        else if (slope6 < 1024)
            @divTrunc(@as(i64, 1 << 22), slope6)
        else
            @intCast(@abs(divide(ddy, ddx)));
        // The last curve has no subsequent edge pair. Its derivative
        // estimate cannot authorize skipping a fractional join.
        const smooth: ?bool = if (terminal) false else if (i == count) null else @abs(step[0]) >> 1 >= @abs(accel[0]) and @abs(step[1]) >> 1 >= @abs(accel[1]) and ((step[1] - accel[1]) >> (shift - 1)) >= unit;
        try out.append(.{ .x = cur[0], .y = cur[1], .end_y = next[1], .slope = slope, .inv = inv, .smooth = smooth });
        cur = next;
    }
}
fn sub(out: *Edge, q: Quad, weight: f32, depth: u8, terminal: bool) Error!void {
    if (depth == 0) return flatten(out, q, terminal);
    const inv = 1 / (1 + weight);
    // Keep the weighted control in source space through the addition.
    // Distributing normalization first changes which Q8 cell is selected.
    const scale: Point = @splat(inv);
    const weighted = q[1] * @as(Point, @splat(weight));
    const mid = ((q[0] + weighted * @as(Point, @splat(2))) + q[2]) * scale * @as(Point, @splat(0.5));
    const start = (q[0] + weighted) * scale;
    const finish = (q[2] + weighted) * scale;
    const child = @sqrt((1 + weight) * 0.5);
    try sub(out, .{ q[0], start, mid }, child, depth - 1, false);
    try sub(out, .{ mid, finish, q[2] }, child, depth - 1, terminal);
}
fn ip(x: i64, y: i64) Point {
    return .{ @floatFromInt(x), @floatFromInt(y) };
}
fn straight(out: *Edge, x: i64, top: i64, bottom: i64) Error!void {
    if (top < bottom) try out.append(.{ .x = x * unit, .y = top * unit, .end_y = bottom * unit, .slope = 0 });
}

const strip = @import("strip.zig");
fn find(edge: *const Edge, y: i64) ?Span {
    for (edge.constSlice()) |s| if (s.y <= y and y < s.end_y) return s;
    return null;
}
fn xx(s: Span, y: i64) i64 {
    return snap(s.x + ((s.slope * (y - s.y)) >> 16), unit / 16);
}
fn smoothEnough(s: Span, edge: *const Edge) bool {
    if (s.smooth) |flag| return flag;
    const successor = find(edge, s.end_y) orelse return false;
    return @abs(successor.slope - s.slope) <= unit and successor.end_y - successor.y >= unit;
}
fn satAdd(a: u8, b: u8) u8 {
    return a +| b;
}
fn row(x0: usize, y: i64, left: *const Edge, right: *const Edge, maybe_bytes: ?[]u8) Error!void {
    var cursor = y;
    var partial = false;
    while (cursor < y + unit) {
        const l = find(left, cursor) orelse return error.Bounds;
        const r = find(right, cursor) orelse return error.Bounds;
        const edge_end = @min(l.end_y, r.end_y);
        const skip = if (l.end_y + unit < r.end_y) smoothEnough(l, left) else if (r.end_y + unit < l.end_y) smoothEnough(r, right) else smoothEnough(l, left) and smoothEnough(r, right);
        const end = if (skip) y + unit else @min(y + unit, edge_end);
        partial = partial or end - cursor != unit;
        const coverage = strip.Trapezoid{
            .l0 = xx(l, cursor),
            .l1 = xx(l, end),
            .r0 = xx(r, cursor),
            .r1 = xx(r, end),
            .inv_l = l.inv,
            .inv_r = r.inv,
            .height = end - cursor,
        };
        if (!coverage.valid()) return error.Bounds;
        if (maybe_bytes) |bytes| for (bytes, x0..) |*p, x| {
            p.* = satAdd(p.*, coverage.alpha(@intCast(x)) orelse unreachable);
        };
        cursor = end;
    }
    if (partial) if (maybe_bytes) |bytes| for (bytes) |*p| {
        // This draft resolves accumulated strips only; full-height may be
        // dispatched directly and is never subjected to this flush.
        p.* = if (p.* < 8) 0 else if (p.* > 247) 255 else p.*;
    };
}
// Caller owns the output aperture. Invalid geometry is rejected before writes.
pub fn raster(box: Box, width: usize, height: usize, output: []u8) Error!void {
    if (width > 2048 or height > 2048 or output.len != width * height or box.w == 0 or box.h == 0) return error.Bounds;
    const l: i64 = box.x;
    const t: i64 = box.y;
    const r = l + box.w;
    const b = t + box.h;
    const q: i64 = box.radius;
    if (r > width or b > height or q > 96 or 2 * q > @min(box.w, box.h)) return error.Bounds;
    comptime std.debug.assert(@sizeOf(Edge) * 2 <= 50 * 1024);
    var left: Edge = .{};
    var right: Edge = .{};
    if (q > 0) {
        const weight: f32 = @sqrt(@as(f32, 0.5));
        const k = (1 - weight) / (4 * (1 + weight));
        const radius: f32 = @floatFromInt(q);
        var delta = @sqrt(@as(f32, 2)) * radius * k;
        var depth: u8 = 0;
        while (delta > 0.25) : (depth += 1) delta *= 0.25;
        try sub(&left, .{ ip(l + q, t), ip(l, t), ip(l, t + q) }, weight, depth, false);
        try sub(&right, .{ ip(r - q, t), ip(r, t), ip(r, t + q) }, weight, depth, false);
        try sub(&left, .{ ip(l, b - q), ip(l, b), ip(l + q, b) }, weight, depth, true);
        try sub(&right, .{ ip(r, b - q), ip(r, b), ip(r - q, b) }, weight, depth, true);
    }
    try straight(&left, l, t + q, b - q);
    try straight(&right, r, t + q, b - q);
    // Preflight uses the exact same typed span schedule, before any write.
    // It does not sample the reference or infer support from output shape.
    for (@as(usize, box.y)..@as(usize, @intCast(b))) |yy|
        try row(box.x, @as(i64, @intCast(yy)) * unit, &left, &right, null);
    @memset(output, 0);
    for (@as(usize, box.y)..@as(usize, @intCast(b))) |yy| {
        const y = @as(i64, @intCast(yy)) * unit;
        try row(box.x, y, &left, &right, output[yy * width + box.x .. yy * width + @as(usize, @intCast(r))]);
    }
}
