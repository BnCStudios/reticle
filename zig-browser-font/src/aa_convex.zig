//! Coverage of a shape between a left and a right edge, row by row, as Skia's
//! analytic antialiasing computes it for convex shapes: the exact area of each
//! pixel, with Skia's fixed-point rounding.
//!
//! Derived from Skia (SkScan_AAAPath.cpp), Copyright 2016 The Android Open
//! Source Project; see LICENSE.skia beside this package's sources.

const std = @import("std");
const aa_edge = @import("aa_edge.zig");
const trapezoid = @import("aa_trapezoid.zig");

const Edge = aa_edge.Edge;
const Fixed = aa_edge.Fixed;
const one = aa_edge.one;
const mul = aa_edge.mul;
const floorInt = aa_edge.floorInt;
const ceilInt = aa_edge.ceilInt;
const fromInt = aa_edge.fromInt;
const partOf = trapezoid.partOf;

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

pub const Bounds = struct { left: i32, right: i32, bottom: i32 };

/// Walks sorted edges that end with `Edge.tail` and calls `sink.row(Row)` for
/// every row with coverage, from top to bottom. A row's slices are only valid
/// during the call. `masked` selects how Skia adds up small shapes.
pub fn walk(sink: anytype, edges: []Edge, bounds: Bounds, masked: bool) void {
    std.debug.assert(bounds.right - bounds.left <= trapezoid.max_width);
    if (edges.len < 3) return;
    var walker: Walker(@TypeOf(sink)) = .{
        .sink = sink,
        .masked = masked,
        .left = bounds.left,
        .right = bounds.right,
        .bottom = bounds.bottom,
    };
    @memset(walker.storage(), 0);
    walker.run(edges);
    walker.flush();
}

fn Walker(comptime Sink: type) type {
    return struct {
        sink: Sink,
        masked: bool,
        left: i32,
        right: i32,
        bottom: i32,

        /// The pending row.
        y: ?i32 = null,
        /// Coverage added in parts, which Skia rounds to nothing or all near the ends.
        summed: bool = false,
        full_start: i32 = 0,
        full_end: i32 = 0,
        pairs: [2]?i32 = .{ null, null },
        pair_count: usize = 0,
        /// One cell of slack on both sides for rounding.
        buffer: [trapezoid.max_width + 2]u8 = undefined,

        const Self = @This();

        fn storage(self: *Self) []u8 {
            return self.buffer[0..@intCast(self.right - self.left + 2)];
        }

        fn cell(self: *Self, x: i32) ?*u8 {
            if (x < self.left - 1 or x > self.right) return null;
            return &self.buffer[@intCast(x - self.left + 1)];
        }

        fn flush(self: *Self) void {
            const y = self.y orelse return;
            self.y = null;
            const all = self.storage();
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
            const start = self.left;
            self.sink.row(.{
                .y = y,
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

        fn run(self: *Self, edges: []Edge) void {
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
                        self.begin(floorInt(y));
                        trapezoid.draw(self, .{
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

        pub fn covered(self: *Self, x0: i32, x1: i32, full: u8) void {
            if (full == 255) return self.setFull(x0, x1);
            var x = x0;
            while (x < x1) : (x += 1) self.add(x, full);
        }

        pub fn cells(self: *Self, start: i32, alphas: []const u8, full: u8) void {
            for (alphas, 0..) |a, i| {
                const x = start + @as(i32, @intCast(i));
                if (full == 255 and !self.masked) self.set(x, a) else self.add(x, a);
            }
        }

        pub fn single(self: *Self, x: i32, alpha: u8, full: u8) void {
            if (full == 255) return self.set(x, alpha);
            self.add(x, trapezoid.scaledBy(alpha, full));
        }

        pub fn pair(self: *Self, x: i32, a: u8, b: u8, full: u8) void {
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
