//! Edges for the analytic antialiasing in `aa_fill`: straight lines and
//! quadratic curves, cut into short lines in 16.16 fixed point.
//!
//! Derived from Skia (SkAnalyticEdge.cpp, SkGeometry.cpp), Copyright 2006 The
//! Android Open Source Project; see LICENSE.skia beside this package's sources.

const std = @import("std");

pub const Fixed = i32;
pub const one: Fixed = 1 << 16;
pub const max_fixed: Fixed = std.math.maxInt(Fixed);

pub const Point = struct { x: f32, y: f32 };

/// Coordinates must stay below this, or the scaled values leave 32 bits.
pub const max_coordinate = 8000;

pub fn mul(a: Fixed, b: Fixed) Fixed {
    return @truncate((@as(i64, a) * b) >> 16);
}

pub fn floorInt(v: Fixed) i32 {
    return v >> 16;
}

pub fn ceilInt(v: Fixed) i32 {
    return (v +| (one - 1)) >> 16;
}

pub fn fromInt(v: i32) Fixed {
    return v *| one;
}

pub fn ceilFixed(v: Fixed) Fixed {
    return fromInt(ceilInt(v));
}

pub fn floorFixed(v: Fixed) Fixed {
    return fromInt(floorInt(v));
}

/// Rows start on quarters of a pixel.
fn snapY(y: Fixed) Fixed {
    return (y +| (one >> 3)) >> 14 << 14;
}

/// The inverse of a 26.6 number as Skia's table has it.
fn quickInverse(v: i32) Fixed {
    return if (v == 0) 0 else @divTrunc(1 << 22, v);
}

fn quickDiv(a: i32, b: i32) Fixed {
    if (@abs(b) >= 8 and @abs(b) < 1024 and @abs(a) < 4096) return (a * quickInverse(b)) >> 6;
    return @intCast(std.math.clamp(@divTrunc(@as(i64, a) << 16, b), -max_fixed, max_fixed));
}

pub const Edge = struct {
    x: Fixed,
    dx: Fixed,
    upper_x: Fixed,
    y: Fixed,
    upper_y: Fixed,
    lower_y: Fixed,
    /// |1 / dx|, or `max_fixed` for a vertical edge.
    dy: Fixed,
    curve: Curve = .{},

    /// What is left of a curve after the current line; none for a line.
    const Curve = struct {
        count: i32 = 0,
        shift: u5 = 0,
        qx: Fixed = 0,
        qy: Fixed = 0,
        qdx: Fixed = 0,
        qdy: Fixed = 0,
        qddx: Fixed = 0,
        qddy: Fixed = 0,
        last_x: Fixed = 0,
        last_y: Fixed = 0,
        snapped_x: Fixed = 0,
        snapped_y: Fixed = 0,
    };

    /// Sorts after every real edge.
    pub const tail: Edge = .{
        .x = max_fixed,
        .dx = 0,
        .upper_x = max_fixed,
        .y = max_fixed,
        .upper_y = max_fixed,
        .lower_y = max_fixed,
        .dy = max_fixed,
    };

    /// Null when the line does not reach from one row start to another.
    pub fn line(p0: Point, p1: Point) ?Edge {
        var a = p0;
        var b = p1;
        if (scaled(a.y) > scaled(b.y)) std.mem.swap(Point, &a, &b);
        const x0 = scaled(a.x) << 8;
        const x1 = scaled(b.x) << 8;
        const y0 = snapY(scaled(a.y) << 8);
        const y1 = snapY(scaled(b.y) << 8);
        const dy = (y1 - y0) >> 10;
        if (dy == 0) return null;
        const dx = (x1 - x0) >> 10;
        const slope = quickDiv(dx, dy);
        return .{
            .x = x0,
            .dx = slope,
            .upper_x = x0,
            .y = y0,
            .upper_y = y0,
            .lower_y = y1,
            .dy = steepness(dx, dy, slope, @intCast(@min(@abs(slope), max_fixed))),
        };
    }

    /// `pts` must be monotonic in y.
    pub fn quad(pts: [3]Point) ?Edge {
        var x0 = scaled(pts[0].x);
        var y0 = scaled(pts[0].y);
        const x1 = scaled(pts[1].x);
        const y1 = scaled(pts[1].y);
        var x2 = scaled(pts[2].x);
        var y2 = scaled(pts[2].y);
        if (y0 > y2) {
            std.mem.swap(i32, &x0, &x2);
            std.mem.swap(i32, &y0, &y2);
        }
        if ((y0 + 32) >> 6 == (y2 + 32) >> 6) return null;

        const shift: u5 = std.math.clamp(subdivisions((2 * x1 - x0 - x2) >> 2, (2 * y1 - y0 - y2) >> 2), 1, 6);
        // Derivatives are kept at half their value, scaled back by `shift - 1`.
        const ax = (x0 - 2 * x1 + x2) << 9;
        const ay = (y0 - 2 * y1 + y2) << 9;
        var self: Edge = .tail;
        self.curve = .{
            .count = @as(i32, 1) << shift,
            .shift = shift - 1,
            .qx = x0 << 8,
            .qy = snapY(y0 << 8),
            .qdx = (((x1 - x0) << 10) +% (ax >> shift)) >> 2,
            .qdy = (((y1 - y0) << 10) +% (ay >> shift)) >> 2,
            .qddx = (ax >> (shift - 1)) >> 2,
            .qddy = (ay >> (shift - 1)) >> 2,
            .last_x = x2 << 8,
            .last_y = snapY(y2 << 8),
            .snapped_x = x0 << 8,
            .snapped_y = snapY(y0 << 8),
        };
        return if (self.advance()) self else null;
    }

    /// Moves on to the curve's next line; false when there is none.
    pub fn advance(self: *Edge) bool {
        const c = &self.curve;
        while (c.count > 0) {
            c.count -= 1;
            var x = c.last_x;
            var y = c.last_y;
            var snapped_x = x;
            var snapped_y = y;
            var run = y;
            var coarse = false;
            if (c.count > 0) {
                x = c.qx +| (c.qdx >> c.shift);
                y = c.qy +| (c.qdy >> c.shift);
                run = y;
                snapped_x = x;
                coarse = @abs(c.qdy >> c.shift) >= 2 * one and @as(u64, @abs(c.qdy)) << 6 > @abs(c.qdx);
                if (coarse) {
                    snapped_y = @min(c.last_y, (y +| one / 2) >> 16 << 16);
                } else {
                    snapped_y = @min(c.last_y, snapY(y));
                    run = snapped_y;
                }
                c.qdx +|= c.qddx;
                c.qdy +|= c.qddy;
            }
            const rise = (run -| c.snapped_y) >> 10;
            const slope = if (rise != 0) quickDiv((x -| c.snapped_x) >> 10, rise) else max_fixed;
            if (coarse and slope < max_fixed) snapped_x = x -| mul(slope, y - snapped_y);
            c.qx = x;
            c.qy = y;
            // A piece without height is left out; the next one starts where it did.
            if (slope < max_fixed and self.setLine(c.snapped_x, c.snapped_y, snapped_x, snapped_y, slope)) {
                c.snapped_x = snapped_x;
                c.snapped_y = snapped_y;
                return true;
            }
        }
        return false;
    }

    fn setLine(self: *Edge, x0: Fixed, y0: Fixed, x1: Fixed, y1: Fixed, slope: Fixed) bool {
        const dx = (x1 -| x0) >> 10;
        const dy = (y1 -| y0) >> 10;
        if (dy <= 0) return false;
        self.x = x0;
        self.dx = slope;
        self.upper_x = x0;
        self.y = y0;
        self.upper_y = y0;
        self.lower_y = y1;
        self.dy = steepness(dx, dy, slope, @intCast(@abs(slope >> 10)));
        return true;
    }

    pub fn goTo(self: *Edge, y: Fixed) void {
        if (y == self.y) return;
        if (y == self.y +| one) {
            self.x +|= self.dx;
        } else {
            const moved = self.upper_x + ((@as(i64, self.dx) * (y -| self.upper_y)) >> 16);
            self.x = @intCast(std.math.clamp(moved, -max_fixed, max_fixed));
        }
        self.y = y;
    }

    pub fn before(_: void, a: Edge, b: Edge) bool {
        if (a.upper_y != b.upper_y) return a.upper_y < b.upper_y;
        if (a.x != b.x) return a.x < b.x;
        return a.dx < b.dx;
    }
};

fn steepness(dx: i32, dy: i32, slope: Fixed, abs_slope: i32) Fixed {
    if (dx == 0 or slope == 0) return max_fixed;
    if (abs_slope < 1024) return quickInverse(abs_slope);
    return @intCast(@min(@abs(quickDiv(dy, dx)), max_fixed));
}

/// Pixels to 1/256 pixels.
pub fn scaled(v: f32) i32 {
    return @intFromFloat(std.math.clamp(v, -max_coordinate, max_coordinate) * 256.0);
}

/// log2 of the lines needed for a curve whose middle is this far from its chord.
fn subdivisions(dx: i32, dy: i32) u5 {
    const ax: u32 = @abs(dx);
    const ay: u32 = @abs(dy);
    const distance = if (ax > ay) ax + (ay >> 1) else ay + (ax >> 1);
    return @intCast((32 - @clz((distance + 16) >> 5)) >> 1);
}

pub const Conic = struct {
    p: [3]Point,
    weight: f32,

    /// Appends the quadratic curves that stay within a quarter pixel of the
    /// conic. It must be monotonic in y.
    pub fn quads(self: Conic, out: *[max_quads][3]Point) [][3]Point {
        const a = self.weight - 1.0;
        const k = a / (4.0 * (2.0 + a));
        const x = k * (self.p[0].x - 2.0 * self.p[1].x + self.p[2].x);
        const y = k * (self.p[0].y - 2.0 * self.p[1].y + self.p[2].y);
        var err = @sqrt(x * x + y * y);
        var level: u3 = 0;
        while (level < max_level and err > 0.25) : (level += 1) err *= 0.25;
        var count: usize = 0;
        self.subdivide(level, out, &count);
        return out[0..count];
    }

    const max_level = 5;
    pub const max_quads = 1 << max_level;

    fn subdivide(self: Conic, level: u3, out: *[max_quads][3]Point, count: *usize) void {
        if (level == 0) {
            out[count.*] = self.p;
            count.* += 1;
            return;
        }
        const scale = 1.0 / (1.0 + self.weight);
        var c1: Point = undefined;
        var mid: Point = undefined;
        var c2: Point = undefined;
        inline for (.{ "x", "y" }) |axis| {
            const p0 = @field(self.p[0], axis);
            const p1 = @field(self.p[1], axis) * self.weight;
            const p2 = @field(self.p[2], axis);
            @field(c1, axis) = (p0 + p1) * scale;
            @field(mid, axis) = (p0 + 2.0 * p1 + p2) * scale * 0.5;
            @field(c2, axis) = (p1 + p2) * scale;
        }
        // Rounding must not break the order in y.
        const lo = @min(self.p[0].y, self.p[2].y);
        const hi = @max(self.p[0].y, self.p[2].y);
        mid.y = std.math.clamp(mid.y, lo, hi);
        if (!between(self.p[0].y, c1.y, mid.y)) c1.y = self.p[0].y;
        if (!between(mid.y, c2.y, self.p[2].y)) c2.y = self.p[2].y;
        const weight = @sqrt(0.5 + self.weight * 0.5);
        (Conic{ .p = .{ self.p[0], c1, mid }, .weight = weight }).subdivide(level - 1, out, count);
        (Conic{ .p = .{ mid, c2, self.p[2] }, .weight = weight }).subdivide(level - 1, out, count);
    }

    fn between(a: f32, b: f32, c: f32) bool {
        return (a - b) * (c - b) <= 0.0;
    }
};
