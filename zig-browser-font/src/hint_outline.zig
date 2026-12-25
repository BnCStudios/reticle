//! The points of a glyph as the automatic hinter sees them: which way the
//! outline runs at each point, and which points only follow their neighbours.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations
//! Developers (see LICENSE.skrifa beside this package's sources), which follows
//! FreeType's.

const std = @import("std");
const ttf = @import("ttf.zig");

pub const Direction = enum(i8) {
    none = 4,
    right = 1,
    left = -1,
    up = 2,
    down = -2,

    /// The axis along which the vector runs, if it runs along one.
    fn of(dx: i32, dy: i32) Direction {
        const dir: Direction, const long: i32, const short: i32 = if (dy >= dx)
            (if (dy >= -dx) .{ .up, dy, dx } else .{ .left, -dx, dy })
        else if (dy >= -dx)
            .{ .right, dx, dy }
        else
            .{ .down, -dy, dx };
        return if (long <= 14 * @as(i64, @abs(short))) .none else dir;
    }

    pub fn opposes(a: Direction, b: Direction) bool {
        return @backingInt(a) + @backingInt(b) == 0;
    }

    fn transposed(self: Direction) Direction {
        return switch (self) {
            .none => .none,
            .right => .up,
            .up => .right,
            .left => .down,
            .down => .left,
        };
    }

    pub fn horizontal(self: Direction) bool {
        return self == .left or self == .right;
    }
};

pub const Point = struct {
    /// Font units.
    fx: i32,
    fy: i32,
    on_curve: bool,
    /// 1/64 pixels: scaled, then hinted.
    ox: i32 = 0,
    oy: i32 = 0,
    x: i32 = 0,
    y: i32 = 0,
    in_dir: Direction = .none,
    out_dir: Direction = .none,
    /// The points that this one's direction leads to and comes from.
    u: u16 = 0,
    v: u16 = 0,
    weak: bool = false,
    touched: bool = false,
    next: u16 = 0,
    prev: u16 = 0,
};

pub const Contour = struct {
    first: u16,
    last: u16,

    pub fn next(self: Contour, i: u16) u16 {
        return if (i >= self.last) self.first else i + 1;
    }

    pub fn previous(self: Contour, i: u16) u16 {
        return if (i <= self.first) self.last else i - 1;
    }
};

pub const Outline = struct {
    units_per_em: i32,
    points: []Point,
    contours: []Contour,
    clockwise: bool = false,

    pub fn init(arena: std.mem.Allocator, source: ttf.Outline, units_per_em: u16) error{OutOfMemory}!Outline {
        const points = try arena.alloc(Point, source.points.len);
        for (points, source.points) |*p, s| p.* = .{ .fx = unit(s.x), .fy = unit(s.y), .on_curve = s.on_curve };
        const contours = try arena.alloc(Contour, source.contour_ends.len);
        var first: u16 = 0;
        for (contours, source.contour_ends) |*c, end| {
            c.* = .{ .first = first, .last = end };
            first = end + 1;
        }
        return .{ .units_per_em = units_per_em, .points = points, .contours = contours };
    }

    pub fn unit(v: f32) i32 {
        return @intFromFloat(std.math.clamp(@round(v), std.math.minInt(i16), std.math.maxInt(i16)));
    }

    pub fn analyze(self: *Outline) void {
        const near_limit = @divTrunc(20 * self.units_per_em, 2048);
        for (self.contours) |contour| {
            self.connect(contour);
            self.findDirections(contour, near_limit);
        }
        self.skipSmoothPoints();
        self.markWeakPoints();
        self.clockwise = self.windsClockwise();
    }

    /// Swaps across and up, so that code for heights can fit widths.
    pub fn transpose(self: *Outline) void {
        for (self.points) |*p| {
            std.mem.swap(i32, &p.fx, &p.fy);
            std.mem.swap(i32, &p.ox, &p.oy);
            std.mem.swap(i32, &p.x, &p.y);
            p.in_dir = p.in_dir.transposed();
            p.out_dir = p.out_dir.transposed();
            p.touched = false;
        }
        self.clockwise = !self.clockwise;
    }

    fn connect(self: *Outline, contour: Contour) void {
        var i = contour.first;
        while (true) : (i += 1) {
            const p = &self.points[i];
            p.prev = contour.previous(i);
            p.next = contour.next(i);
            if (i == contour.last) break;
        }
    }

    fn findDirections(self: *Outline, contour: Contour, near_limit: i32) void {
        const points = self.points;
        var first = contour.first;
        var before = contour.previous(first);
        var i = first;
        while (before != contour.first) {
            const p = points[i];
            const q = points[before];
            if (length(p.fx - q.fx, p.fy - q.fy) >= 2 * near_limit - 1) break;
            i = before;
            before = contour.previous(before);
        }
        first = i;
        points[first].u = first;
        points[first].v = first;
        var next = first;
        var dx: i32 = 0;
        var dy: i32 = 0;
        while (true) {
            const here = next;
            next = contour.next(here);
            dx += points[next].fx - points[here].fx;
            dy += points[next].fy - points[here].fy;
            if (length(dx, dy) < near_limit) {
                points[next].weak = true;
                if (next == first) break;
                continue;
            }
            const dir: Direction = .of(dx, dy);
            points[next].in_dir = dir;
            points[next].v = i;
            points[i].u = next;
            points[i].out_dir = dir;
            var between = contour.next(i);
            while (between != next) : (between = contour.next(between)) {
                points[between].in_dir = dir;
                points[between].out_dir = dir;
            }
            i = next;
            points[i].u = first;
            points[first].v = i;
            dx = 0;
            dy = 0;
            if (next == first) break;
        }
    }

    /// Points in the middle of a curve that keeps its quadrant.
    fn skipSmoothPoints(self: *Outline) void {
        for (self.points) |*p| {
            if (p.weak or p.in_dir != .none or p.out_dir != .none) continue;
            const u = &self.points[p.u];
            const v = &self.points[p.v];
            if ((p.fx - v.fx) ^ (u.fx - p.fx) >= 0 and (p.fy - v.fy) ^ (u.fy - p.fy) >= 0) {
                p.weak = true;
                const after = p.u;
                const before = p.v;
                self.points[before].u = after;
                self.points[after].v = before;
            }
        }
    }

    fn markWeakPoints(self: *Outline) void {
        for (self.points) |*p| {
            if (p.weak) continue;
            if (!p.on_curve) {
                p.weak = true;
            } else if (p.in_dir == p.out_dir) {
                if (p.out_dir != .none) {
                    p.weak = true;
                    continue;
                }
                const after = p.u;
                const before = p.v;
                const u = &self.points[after];
                const v = &self.points[before];
                if (flatCorner(p.fx - v.fx, p.fy - v.fy, u.fx - p.fx, u.fy - p.fy)) {
                    p.weak = true;
                    self.points[before].u = after;
                    self.points[after].v = before;
                }
            } else if (p.in_dir.opposes(p.out_dir)) {
                p.weak = true;
            }
        }
    }

    pub fn windsClockwise(self: *const Outline) bool {
        var sum: i64 = 0;
        for (self.contours) |contour| {
            var before = self.points[contour.last];
            for (self.points[contour.first .. @as(usize, contour.last) + 1]) |p| {
                sum += @as(i64, p.fy - before.fy) * (p.fx + before.fx);
                before = p;
            }
        }
        return sum > 0;
    }

    /// Moves the points that no edge moved, along with their neighbours that did.
    pub fn alignWeakPoints(self: *Outline) void {
        for (self.contours) |contour| {
            const points = self.points[contour.first .. @as(usize, contour.last) + 1];
            const first = for (points, 0..) |p, i| {
                if (p.touched) break i;
            } else continue;
            var from = first;
            for (first + 1..points.len) |i| if (points[i].touched) {
                interpolate(points[from + 1 .. i], points[from], points[i]);
                from = i;
            };
            if (from == first) {
                const delta = points[first].y -| points[first].oy;
                for (points, 0..) |*p, i| if (i != first) {
                    p.y = p.oy +| delta;
                };
                continue;
            }
            const a = points[from];
            const b = points[first];
            interpolate(points[from + 1 ..], a, b);
            interpolate(points[0..first], a, b);
        }
    }

    fn interpolate(points: []Point, a: Point, b: Point) void {
        const lo, const hi = if (a.oy > b.oy) .{ b, a } else .{ a, b };
        const below = lo.y -| lo.oy;
        const above = hi.y -| hi.oy;
        const level = lo.y == hi.y or lo.oy == hi.oy;
        const scale = if (level) 0 else divide(hi.y -| lo.y, hi.oy -| lo.oy);
        for (points) |*p| p.y = if (p.oy <= lo.oy)
            p.oy +| below
        else if (p.oy >= hi.oy)
            p.oy +| above
        else
            lo.y +| multiply(p.oy - lo.oy, scale);
    }
};

fn length(dx: i32, dy: i32) i32 {
    return @intCast(@abs(dx) + @abs(dy));
}

fn flatCorner(in_x: i32, in_y: i32, out_x: i32, out_y: i32) bool {
    const direct = hypotenuse(in_x + out_x, in_y + out_y);
    return hypotenuse(in_x, in_y) + hypotenuse(out_x, out_y) - direct < direct >> 4;
}

fn hypotenuse(dx: i32, dy: i32) i32 {
    const x: i32 = @intCast(@abs(dx));
    const y: i32 = @intCast(@abs(dy));
    return if (x > y) x + ((3 * y) >> 3) else y + ((3 * x) >> 3);
}

/// `a * b` for 16.16 numbers, halves rounded away from zero.
pub fn multiply(a: i32, b: i32) i32 {
    const ab = @as(i64, a) * b;
    return clamped((ab + 0x8000 - @intFromBool(ab < 0)) >> 16);
}

/// `a / b` as a 16.16 number.
pub fn divide(a: i32, b: i32) i32 {
    return scaled(a, 1 << 16, b);
}

/// `a * b / c`, halves rounded away from zero.
pub fn scaled(a: i32, b: i32, c: i32) i32 {
    const negative = ((a < 0) != (b < 0)) != (c < 0);
    if (c == 0) return if (negative) -std.math.maxInt(i32) else std.math.maxInt(i32);
    const n = @as(u64, @abs(a)) * @abs(b);
    const d: u64 = @abs(c);
    const q: i64 = @intCast(@min((n + d / 2) / d, std.math.maxInt(i32)));
    return @intCast(if (negative) -q else q);
}

fn clamped(v: i64) i32 {
    return @intCast(std.math.clamp(v, std.math.minInt(i32), std.math.maxInt(i32)));
}
