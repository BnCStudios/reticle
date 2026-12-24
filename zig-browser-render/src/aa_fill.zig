//! Coverage of rounded rectangles, row by row, as Skia's analytic
//! antialiasing computes it: the exact area of each pixel between the left and
//! the right edge, with Skia's fixed-point rounding.
//!
//! Derived from Skia (SkScan_AAAPath.cpp), Copyright 2016 The Android Open
//! Source Project; see LICENSE.skia beside this package's sources.

const std = @import("std");
const layout_mod = @import("layout");
const corner_radii = @import("corner_radii.zig");
const aa_edge = @import("aa_edge.zig");

const Rect = layout_mod.Rect;
const Radii = corner_radii.ResolvedCornerRadii;
const Edge = aa_edge.Edge;
const Fixed = aa_edge.Fixed;
const one = aa_edge.one;
const mul = aa_edge.mul;
const floorInt = aa_edge.floorInt;
const ceilInt = aa_edge.ceilInt;
const fromInt = aa_edge.fromInt;

/// The covered part of one pixel row: `left` from `x0`, then full coverage up
/// to `full_end`, then `right`.
pub const Row = struct {
    y: i32,
    x0: i32,
    left: []const u8,
    full_end: i32,
    right: []const u8,
    /// First pixels of the edges that cross exactly two pixels in this row.
    pairs: [2]?i32 = .{ null, null },

    pub fn fullStart(self: Row) i32 {
        return self.x0 + @as(i32, @intCast(self.left.len));
    }

    pub fn end(self: Row) i32 {
        return self.full_end + @as(i32, @intCast(self.right.len));
    }

    pub fn at(self: Row, x: i32) u8 {
        if (x < self.x0 or x >= self.end()) return 0;
        if (x < self.fullStart()) return self.left[@intCast(x - self.x0)];
        return if (x < self.full_end) 255 else self.right[@intCast(x - self.full_end)];
    }
};

pub const Mode = enum {
    /// What Skia uses for a shape: `mask` if it is small, else `runs`.
    auto,
    runs,
    mask,
};

const max_width = aa_edge.max_coordinate / 2 + 4;

pub fn usesMask(rect: Rect) bool {
    const w = @ceil(rect.x + rect.w) - @floor(rect.x);
    const h = @ceil(rect.y + rect.h) - @floor(rect.y);
    return w <= 32 and @ceil(w / 4.0) * 4.0 * h <= 1024;
}

/// Whether `fill` can represent the shape at all.
pub fn supports(rect: Rect) bool {
    return rect.w > 0 and rect.h > 0 and rect.w < aa_edge.max_coordinate / 2 and rect.h < aa_edge.max_coordinate / 2 and
        std.math.isFinite(rect.x) and std.math.isFinite(rect.y) and @abs(rect.x) < 1e6 and @abs(rect.y) < 1e6;
}

/// Calls `sink.row(Row)` for every row with coverage, from top to bottom.
/// A row's slices are only valid during the call. Requires `supports(rect)`.
pub fn fill(rect: Rect, radii: Radii, mode: Mode, sink: anytype) void {
    std.debug.assert(supports(rect));
    // Whole pixels that move the shape into the range of the fixed-point math.
    const shift_x = originShift(rect.x, rect.w);
    const shift_y = originShift(rect.y, rect.h);
    const r: Rect = .{ .x = rect.x - shift_x, .y = rect.y - shift_y, .w = rect.w, .h = rect.h };

    var storage: [max_edges + 1]Edge = undefined;
    const edges = buildEdges(r, radii, &storage);
    if (edges.len < 3) return;

    var walker: Walker(@TypeOf(sink)) = .{
        .sink = sink,
        .masked = switch (mode) {
            .auto => usesMask(rect),
            .runs => false,
            .mask => true,
        },
        .left = @intFromFloat(@floor(r.x)),
        .right = @intFromFloat(@ceil(r.x + r.w)),
        .bottom = @intFromFloat(@ceil(r.y + r.h)),
        .shift_x = @intFromFloat(shift_x),
        .shift_y = @intFromFloat(shift_y),
    };
    @memset(walker.cells(), 0);
    walker.walk(edges);
    walker.flush();
}

fn originShift(start: f32, size: f32) f32 {
    return if (start >= 0 and start + size < aa_edge.max_coordinate / 2) 0 else @floor(start);
}

/// Four corners and two sides; horizontal lines have no edge.
const max_edges = 4 * aa_edge.Conic.max_quads + 2;

/// Sorted, with a sentinel at the end.
fn buildEdges(r: Rect, radii: Radii, storage: *[max_edges + 1]Edge) []Edge {
    const x0 = r.x;
    const y0 = r.y;
    const x1 = r.x + r.w;
    const y1 = r.y + r.h;
    var len: usize = 0;
    const corners = [4][3]aa_edge.Point{
        .{ .{ .x = x0, .y = y0 + radii.tl_y }, .{ .x = x0, .y = y0 }, .{ .x = x0 + radii.tl_x, .y = y0 } },
        .{ .{ .x = x1 - radii.tr_x, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y0 + radii.tr_y } },
        .{ .{ .x = x1, .y = y1 - radii.br_y }, .{ .x = x1, .y = y1 }, .{ .x = x1 - radii.br_x, .y = y1 } },
        .{ .{ .x = x0 + radii.bl_x, .y = y1 }, .{ .x = x0, .y = y1 }, .{ .x = x0, .y = y1 - radii.bl_y } },
    };
    for (corners) |p| {
        if (p[0].y == p[2].y or p[0].x == p[2].x) continue;
        var quads: [aa_edge.Conic.max_quads][3]aa_edge.Point = undefined;
        const conic: aa_edge.Conic = .{ .p = p, .weight = std.math.sqrt1_2 };
        for (conic.quads(&quads)) |q| {
            storage[len] = Edge.quad(q) orelse continue;
            len += 1;
        }
    }
    for ([2][2]aa_edge.Point{ .{ corners[0][0], corners[3][2] }, .{ corners[1][2], corners[2][0] } }) |side| {
        storage[len] = Edge.line(side[0], side[1]) orelse continue;
        len += 1;
    }
    std.mem.sortUnstable(Edge, storage[0..len], {}, Edge.before);
    storage[len] = .tail;
    return storage[0 .. len + 1];
}

fn Walker(comptime Sink: type) type {
    return struct {
        sink: Sink,
        masked: bool,
        left: i32,
        right: i32,
        bottom: i32,
        shift_x: i32,
        shift_y: i32,

        /// The pending row.
        y: ?i32 = null,
        /// Coverage added in parts, which Skia rounds to nothing or all near the ends.
        summed: bool = false,
        full_start: i32 = 0,
        full_end: i32 = 0,
        pairs: [2]?i32 = .{ null, null },
        pair_count: usize = 0,
        /// One cell of slack on both sides for rounding.
        buffer: [max_width + 2]u8 = undefined,

        const Self = @This();

        fn cells(self: *Self) []u8 {
            return self.buffer[0..@intCast(self.right - self.left + 2)];
        }

        fn cell(self: *Self, x: i32) ?*u8 {
            if (x < self.left - 1 or x > self.right) return null;
            return &self.buffer[@intCast(x - self.left + 1)];
        }

        fn flush(self: *Self) void {
            const y = self.y orelse return;
            self.y = null;
            const all = self.cells();
            defer {
                all[0] = 0;
                all[all.len - 1] = 0;
                self.full_start = 0;
                self.full_end = 0;
                self.pairs = .{ null, null };
                self.pair_count = 0;
                self.summed = false;
            }
            const inside = all[1 .. all.len - 1];
            if (self.summed and !self.masked) for (inside) |*a| {
                a.* = if (a.* > 247) 255 else if (a.* < 8) 0 else a.*;
            };
            const has_full = self.full_end > self.full_start;
            const split: usize = if (has_full) @intCast(self.full_start - self.left) else inside.len;
            const resume_at: usize = if (has_full) @intCast(self.full_end - self.left) else inside.len;
            const first = std.mem.findNone(u8, inside[0..split], &.{0}) orelse split;
            const last = std.mem.findLastNone(u8, inside[resume_at..], &.{0});
            const right = if (last) |l| inside[resume_at..][0 .. l + 1] else inside[resume_at..resume_at];
            const left_end = if (has_full) split else (std.mem.findLastNone(u8, inside, &.{0}) orelse return) + 1;
            defer {
                @memset(inside[first..left_end], 0);
                @memset(right, 0);
            }
            for (&self.pairs) |*p| if (p.*) |x| {
                p.* = x + self.shift_x;
            };
            const start = self.left + self.shift_x;
            self.sink.row(.{
                .y = y + self.shift_y,
                .x0 = start + @as(i32, @intCast(first)),
                .left = inside[first..left_end],
                .full_end = start + @as(i32, @intCast(if (has_full) resume_at else left_end)),
                .right = right,
                .pairs = self.pairs,
            });
        }

        fn begin(self: *Self, y: i32) void {
            if (self.y != y) self.flush();
            self.y = y;
        }

        fn walk(self: *Self, edges: []Edge) void {
            var left = &edges[0];
            var right = &edges[1];
            var next: usize = 2;
            const min_x = fromInt(self.left);
            const max_x = fromInt(self.right);
            const stop = fromInt(self.bottom);
            var y = @max(left.upper_y, right.upper_y);

            while (true) {
                while (left.lower_y <= y or right.lower_y <= y) {
                    for ([2]**Edge{ &left, &right }) |side| {
                        while (side.*.lower_y <= y) {
                            if (side.*.advance()) continue;
                            if (edges[next].upper_y >= stop) return;
                            side.* = &edges[next];
                            next += 1;
                        }
                    }
                    y = @max(y, left.upper_y, right.upper_y);
                }
                if (y >= stop) return;

                left.goTo(y);
                right.goTo(y);
                if (left.x > right.x or (left.x == right.x and left.dx > right.dx)) std.mem.swap(*Edge, &left, &right);

                var bottom = @min(left.lower_y, right.lower_y);
                if (smooth(left, right, edges[next..], stop)) bottom = aa_edge.ceilFixed(bottom);
                bottom = @min(bottom, stop);

                var x0 = std.math.clamp(left.x, min_x, max_x);
                var x1 = std.math.clamp(right.x, min_x, max_x);
                if (left.dx == 0 and right.dx == 0) {
                    self.rectangle(x0, x1, y, bottom);
                    y = bottom;
                } else {
                    // Edges are drawn at sixteenths of a pixel.
                    const half = one >> 5;
                    x0 += half;
                    x1 += half;
                    while (y < bottom) {
                        const next_y = @min(bottom, aa_edge.ceilFixed(y + 1));
                        const height = next_y - y;
                        const n0 = std.math.clamp(x0 +| mul(left.dx, height), min_x + half, max_x + half);
                        const n1 = std.math.clamp(x1 +| mul(right.dx, height), min_x + half, max_x + half);
                        self.trapezoid(floorInt(y), .{
                            .ul = x0 & -(one >> 4),
                            .ur = x1 & -(one >> 4),
                            .ll = n0 & -(one >> 4),
                            .lr = n1 & -(one >> 4),
                            .left_dy = left.dy,
                            .right_dy = right.dy,
                            .full = partOf(255, height),
                        });
                        x0 = n0;
                        x1 = n1;
                        y = next_y;
                    }
                    x0 -= half;
                    x1 -= half;
                }
                left.x = x0;
                right.x = x1;
                left.y = y;
                right.y = y;
            }
        }

        fn rectangle(self: *Self, x0: Fixed, x1: Fixed, y0: Fixed, y1: Fixed) void {
            var y = y0;
            while (y < y1) {
                const next_y = @min(y1, aa_edge.ceilFixed(y + 1));
                self.rectangleRow(floorInt(y), x0, x1, next_y - y);
                y = next_y;
            }
        }

        fn rectangleRow(self: *Self, y: i32, x0: Fixed, x1: Fixed, height: Fixed) void {
            if (x1 <= x0) return;
            const a = ceilInt(x0);
            const b = floorInt(x1);
            self.begin(y);
            if (height == one) {
                if (b < a) return self.set(a - 1, partOf(255, x1 - x0));
                self.set(a - 1, partOf(255, fromInt(a) - x0));
                self.setFull(a, b);
                self.set(b, partOf(255, x1 - fromInt(b)));
                return;
            }
            if (b < a) return self.add(a - 1, partOf(255, mul(height, x1 - x0)));
            self.add(a - 1, partOf(255, mul(height, fromInt(a) - x0)));
            var x = a;
            while (x < b) : (x += 1) self.add(x, partOf(255, height));
            self.add(b, partOf(255, mul(height, x1 - fromInt(b))));
        }

        const Trapezoid = struct {
            ul: Fixed,
            ur: Fixed,
            ll: Fixed,
            lr: Fixed,
            left_dy: Fixed,
            right_dy: Fixed,
            /// Coverage of a pixel that is inside for the height of this part.
            full: u8,
        };

        fn trapezoid(self: *Self, y: i32, shape: Trapezoid) void {
            var t = shape;
            if (t.ul > t.ur) return;
            if (t.ll > t.lr) {
                t.ll = @divTrunc(@max(@min(t.ul, t.ll), @min(t.ur, t.lr)) + @min(@max(t.ul, t.ll), @max(t.ur, t.lr)), 2);
                t.lr = t.ll;
            }
            if (t.ul == t.ur and t.ll == t.lr) return;
            if (t.ul > t.ll) std.mem.swap(Fixed, &t.ul, &t.ll);
            if (t.ur > t.lr) std.mem.swap(Fixed, &t.ur, &t.lr);
            self.begin(y);

            const join_left = aa_edge.ceilFixed(t.ll);
            const join_right = aa_edge.floorFixed(t.ur);
            if (join_left > join_right) return self.wide(t);
            if (t.ul < join_left) switch (ceilInt(join_left - t.ul)) {
                1 => self.single(floorInt(t.ul), trapezoidAlpha(join_left - t.ul, join_left - t.ll), t.full),
                2 => {
                    const first = join_left - one - t.ul;
                    self.pair(floorInt(t.ul), triangleAlpha(first, t.left_dy), t.full -% triangleAlpha(t.ll - t.ul - first, t.left_dy), t.full);
                },
                else => {
                    var side = t;
                    side.ur = join_left;
                    side.lr = join_left;
                    side.right_dy = aa_edge.max_fixed;
                    self.wide(side);
                },
            };
            if (join_left < join_right) {
                if (t.full == 255) {
                    self.setFull(floorInt(join_left), floorInt(join_right));
                } else {
                    var x = floorInt(join_left);
                    while (x < floorInt(join_right)) : (x += 1) self.add(x, t.full);
                }
            }
            if (t.lr > join_right) switch (ceilInt(t.lr - join_right)) {
                1 => self.single(floorInt(join_right), trapezoidAlpha(t.ur - join_right, t.lr - join_right), t.full),
                2 => {
                    const first = join_right + one - t.ur;
                    self.pair(floorInt(join_right), t.full -% triangleAlpha(first, t.right_dy), triangleAlpha(t.lr - t.ur - first, t.right_dy), t.full);
                },
                else => {
                    var side = t;
                    side.ul = join_right;
                    side.ll = join_right;
                    side.left_dy = aa_edge.max_fixed;
                    self.wide(side);
                },
            };
        }

        /// A part in which every pixel may be cut by an edge.
        fn wide(self: *Self, t: Trapezoid) void {
            const start = floorInt(t.ul);
            const len: usize = @intCast(@max(0, ceilInt(t.lr) - start));
            if (len == 0) return;
            if (len == 1) return self.single(start, trapezoidAlpha(t.ur - t.ul, t.lr - t.ll), t.full);

            var alphas_buffer: [max_width]u8 = undefined;
            const alphas = alphas_buffer[0..@min(len, max_width)];
            @memset(alphas, t.full);

            const ul = floorInt(t.ul);
            const ll = ceilInt(t.ll);
            if (ul + 2 == ll) {
                const first = fromInt(ul) + one - t.ul;
                alphas[0] -|= t.full -% triangleAlpha(first, t.left_dy);
                alphas[1] -|= triangleAlpha(t.ll - t.ul - first, t.left_dy);
            } else if (ul < ll) {
                cutBelow(alphas[@intCast(ul - start)..], t.ul - fromInt(ul), t.ll - fromInt(ul), t.left_dy, t.full);
            }
            const ur = floorInt(t.ur);
            const lr = ceilInt(t.lr);
            if (ur + 2 == lr) {
                const first = fromInt(ur) + one - t.ur;
                alphas[len - 2] -|= triangleAlpha(first, t.right_dy);
                alphas[len - 1] -|= t.full -% triangleAlpha(t.lr - t.ur - first, t.right_dy);
            } else if (ur < lr) {
                cutAbove(alphas[@intCast(ur - start)..], t.ur - fromInt(ur), t.lr - fromInt(ur), t.right_dy, t.full);
            }
            for (alphas, 0..) |a, i| {
                const x = start + @as(i32, @intCast(i));
                if (t.full == 255 and !self.masked) self.set(x, a) else self.add(x, a);
            }
        }

        fn single(self: *Self, x: i32, alpha: u8, full: u8) void {
            if (full == 255) return self.set(x, alpha);
            self.add(x, scaledBy(alpha, full));
        }

        fn pair(self: *Self, x: i32, a: u8, b: u8, full: u8) void {
            if (full != 255 or self.masked) {
                self.add(x, a);
                self.add(x + 1, b);
                return;
            }
            self.set(x, a);
            self.set(x + 1, b);
            if (self.pair_count < 2) {
                self.pairs[self.pair_count] = x;
                self.pair_count += 1;
            }
        }

        fn set(self: *Self, x: i32, alpha: u8) void {
            if (self.cell(x)) |c| c.* = alpha;
        }

        fn add(self: *Self, x: i32, alpha: u8) void {
            self.summed = true;
            if (self.cell(x)) |c| c.* +|= alpha;
        }

        fn setFull(self: *Self, x0: i32, x1: i32) void {
            const a = @max(x0, self.left);
            const b = @min(x1, self.right);
            if (b <= a) return;
            self.full_start = a;
            self.full_end = b;
        }
    };
}

/// Whether the edges bend so little that rows may start on whole pixels.
fn smooth(left: *const Edge, right: *const Edge, next: []const Edge, stop: Fixed) bool {
    if (next[0].upper_y >= stop) return false;
    if (left.lower_y +| one < right.lower_y) return smoothInto(left, &next[0]);
    if (left.lower_y > right.lower_y +| one) return smoothInto(right, &next[0]);
    if (next[1].upper_y >= stop) return false;
    const swap = next[1].upper_x < next[0].upper_x;
    return smoothInto(left, &next[@intFromBool(swap)]) and smoothInto(right, &next[@intFromBool(!swap)]);
}

fn smoothInto(edge: *const Edge, next: *const Edge) bool {
    const c = &edge.curve;
    if (c.count > 0) {
        return @abs(c.qdx) >> 1 >= @abs(c.qddx) and @abs(c.qdy) >> 1 >= @abs(c.qddy) and
            (c.qdy -| c.qddy) >> c.shift >= one;
    }
    return @abs(next.dx -| edge.dx) <= one and next.lower_y -| next.upper_y >= one;
}

fn low8(v: anytype) u8 {
    return @truncate(@as(u32, @bitCast(@as(i32, v))));
}

/// Coverage of a pixel row of height one between two widths.
fn trapezoidAlpha(l1: Fixed, l2: Fixed) u8 {
    return low8(@divTrunc(l1 +| l2, 2) >> 8);
}

/// Coverage of the right triangle with base `a` and height `a * b`.
fn triangleAlpha(a: Fixed, b: Fixed) u8 {
    return low8(((a >> 11) *% (a >> 11) *% (b >> 11)) >> 8);
}

/// `alpha` for a part of the row `height` high.
fn partOf(alpha: u8, height: Fixed) u8 {
    return low8((@as(i32, alpha) *% height +% one / 2) >> 16);
}

fn scaledBy(alpha: u8, full: u8) u8 {
    return @intCast((@as(u16, alpha) * full) >> 8);
}

/// Takes away what lies right of the line from (l, top) to (r, bottom).
fn cutAbove(alphas: []u8, l: Fixed, r: Fixed, dy: Fixed, full: u8) void {
    const n: usize = @intCast(@max(0, ceilInt(r)));
    if (n == 0 or n > alphas.len) return;
    if (n == 1) {
        alphas[0] -|= scaledBy(low8((2 * one - l - r) >> 9), full);
        return;
    }
    const first = one - l;
    const last = r - fromInt(@intCast(n - 1));
    const first_height = mul(first, dy);
    alphas[0] -|= low8(mul(first, first_height) >> 9);
    var height = first_height +| (dy >> 1);
    for (alphas[1 .. n - 1]) |*a| {
        a.* -|= low8(height >> 8);
        height +|= dy;
    }
    alphas[n - 1] -|= full -% triangleAlpha(last, dy);
}

/// Takes away what lies left of the line from (l, top) to (r, bottom).
fn cutBelow(alphas: []u8, l: Fixed, r: Fixed, dy: Fixed, full: u8) void {
    const n: usize = @intCast(@max(0, ceilInt(r)));
    if (n == 0 or n > alphas.len) return;
    if (n == 1) {
        alphas[0] -|= scaledBy(trapezoidAlpha(l, r), full);
        return;
    }
    const first = one - l;
    const last = r - fromInt(@intCast(n - 1));
    const last_height = mul(last, dy);
    alphas[n - 1] -|= low8(mul(last, last_height) >> 9);
    var height = last_height +| (dy >> 1);
    var i = n - 2;
    while (i > 0) : (i -= 1) {
        alphas[i] -|= low8(height >> 8);
        height +|= dy;
    }
    alphas[0] -|= full -% triangleAlpha(first, dy);
}
