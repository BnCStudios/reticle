const std = @import("std");
const transform = @import("transform.zig");
const trig = @import("trig.zig");

pub const Point = transform.Point;

pub const Subpath = struct {
    points: []Point,
    closed: bool = false,
    /// Whether something was drawn or closed. A lone `moveTo` has no caps.
    drawn: bool = true,
    /// Where it sets off and arrives, if segments too short to keep say so. They
    /// turn its square caps.
    start_direction: ?Point = null,
    end_direction: ?Point = null,
};

/// How far a flattened curve may leave the true one, in pixels.
pub const tolerance: f32 = 0.05;

pub const PathLimits = struct {
    max_segments_per_curve: usize = 64,
    max_total_points: usize = 32_768,
    max_commands: usize = 65_536,
    /// Pixels in one user unit, at most. Curves are as smooth as this needs.
    scale: f32 = 1.0,
    /// Divides curves as if `scale` were one. Points stay as close as it allows.
    coarse: bool = false,

    /// At least one, so that shrinking coarsens nothing, and never without an order.
    pub fn fineness(self: PathLimits) f32 {
        return if (self.scale > 1.0) @min(self.scale, 1e6) else 1.0;
    }

    /// Lines for a curve that leaves `n` chords by `bend / (n * n)` user units,
    /// and no fewer than `coarse`.
    fn segments(self: PathLimits, coarse: usize, bend: f32, most: usize) usize {
        if (self.coarse) return coarse;
        const fine = segmentCount(@sqrt(bend * self.fineness() / tolerance), 0, 1, most);
        return @max(coarse, fine);
    }

    /// Lines for `turn` radians of a circle or an ellipse.
    pub fn arcSegments(self: PathLimits, coarse: usize, radius: f32, turn: f32) usize {
        return self.segments(coarse, radius * turn * turn / 8.0, self.max_segments_per_curve *| 4);
    }
};

pub const PathError = error{
    PointLimitExceeded,
    CommandLimitExceeded,
    InvalidPath,
    OutOfMemory,
};

pub const PathBuilder = struct {
    allocator: std.mem.Allocator,
    subpaths: std.ArrayList(Subpath) = .empty,
    cur_points: std.ArrayList(Point) = .empty,
    cur_closed: bool = false,
    cur_drawn: bool = false,
    /// The end of the last segment, kept or not.
    pen: Point = .{ .x = 0.0, .y = 0.0 },
    start_direction: ?Point = null,
    end_direction: ?Point = null,
    /// Where drawing resumes when no `moveTo` follows a closed subpath.
    resume_point: ?Point = null,
    total_points: usize = 0,
    limits: PathLimits,

    pub fn init(allocator: std.mem.Allocator, limits: PathLimits) PathBuilder {
        return .{ .allocator = allocator, .limits = limits };
    }

    pub fn deinit(self: *PathBuilder) void {
        for (self.subpaths.items) |sp| self.allocator.free(sp.points);
        self.subpaths.deinit(self.allocator);
        self.cur_points.deinit(self.allocator);
    }

    pub fn finish(self: *PathBuilder) PathError![]Subpath {
        try self.flushCurrent();
        return self.subpaths.toOwnedSlice(self.allocator);
    }

    fn flushCurrent(self: *PathBuilder) PathError!void {
        if (self.cur_points.items.len == 0) return;
        const pts = try self.cur_points.toOwnedSlice(self.allocator);
        errdefer self.allocator.free(pts);
        try self.subpaths.append(self.allocator, .{
            .points = pts,
            .closed = self.cur_closed,
            .drawn = self.cur_drawn,
            .start_direction = self.start_direction,
            .end_direction = self.end_direction,
        });
        self.start_direction = null;
        self.end_direction = null;
        self.cur_closed = false;
        self.cur_drawn = false;
    }

    pub fn moveTo(self: *PathBuilder, p: Point) PathError!void {
        try self.flushCurrent();
        self.resume_point = null;
        try self.pushPoint(p);
    }

    pub fn lineTo(self: *PathBuilder, p: Point) PathError!void {
        if (self.cur_points.items.len == 0) if (self.resume_point) |start| {
            self.resume_point = null;
            try self.pushPoint(start);
        };
        if (self.cur_points.items.len == 0) {
            try self.pushPoint(p);
            return;
        }
        self.cur_drawn = true;
        const prev = self.cur_points.items[self.cur_points.items.len - 1];
        if (self.near(prev, p)) {
            if (transform.direction(p.x - self.pen.x, p.y - self.pen.y)) |u| {
                if (self.cur_points.items.len == 1 and self.start_direction == null) self.start_direction = u;
                self.end_direction = u;
            }
            self.pen = p;
            return;
        }
        try self.pushPoint(p);
    }

    /// Whether a line between these is too short to keep.
    fn near(self: *const PathBuilder, a: Point, b: Point) bool {
        const least = 1e-4 / self.limits.fineness();
        return @abs(a.x - b.x) < least and @abs(a.y - b.y) < least;
    }

    pub fn closePath(self: *PathBuilder) PathError!void {
        if (self.cur_points.items.len == 0) return;
        self.resume_point = self.cur_points.items[0];
        self.cur_closed = true;
        self.cur_drawn = true;
        try self.flushCurrent();
    }

    pub fn quadTo(self: *PathBuilder, p0: Point, p1: Point, p2: Point) PathError!void {
        // Steps along such a curve would point where rounding leads.
        if (self.near(p0, p1) and self.near(p0, p2)) return self.lineTo(p2);
        const est = dist(p0, p1) + dist(p1, p2);
        const bend = secondDifference(p0, p1, p2) / 4.0;
        const segs = self.limits.segments(segmentCount(est * 0.5, 4, 4, self.limits.max_segments_per_curve), bend, self.limits.max_segments_per_curve);
        var step: usize = 1;
        while (step <= segs) : (step += 1) {
            const t = @as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(segs));
            const mt = 1.0 - t;
            const pt = Point{
                .x = mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
                .y = mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y,
            };
            try self.lineTo(pt);
        }
    }

    pub fn cubicTo(self: *PathBuilder, p0: Point, p1: Point, p2: Point, p3: Point) PathError!void {
        if (self.near(p0, p1) and self.near(p0, p2) and self.near(p0, p3)) return self.lineTo(p3);
        const est = dist(p0, p1) + dist(p1, p2) + dist(p2, p3);
        const bend = @max(secondDifference(p0, p1, p2), secondDifference(p1, p2, p3)) * 0.75;
        const segs = self.limits.segments(segmentCount(est * 0.5, 6, 6, self.limits.max_segments_per_curve), bend, self.limits.max_segments_per_curve);
        var step: usize = 1;
        while (step <= segs) : (step += 1) {
            const t = @as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(segs));
            const mt = 1.0 - t;
            const mt2 = mt * mt;
            const t2 = t * t;
            const pt = Point{
                .x = mt2 * mt * p0.x + 3.0 * mt2 * t * p1.x + 3.0 * mt * t2 * p2.x + t2 * t * p3.x,
                .y = mt2 * mt * p0.y + 3.0 * mt2 * t * p1.y + 3.0 * mt * t2 * p2.y + t2 * t * p3.y,
            };
            try self.lineTo(pt);
        }
    }

    /// SVG 1.1 F.6.5 endpoint-to-center elliptical arc conversion + bounded flattening.
    pub fn arcTo(
        self: *PathBuilder,
        p0: Point,
        rx_in: f32,
        ry_in: f32,
        x_rot_deg: f32,
        large_arc: bool,
        sweep: bool,
        p1: Point,
    ) PathError!void {
        const least = 1e-5 / self.limits.fineness();
        if (p0.x == p1.x and p0.y == p1.y) return;
        if (@abs(p0.x - p1.x) < least and @abs(p0.y - p1.y) < least) return self.lineTo(p1);
        const rx_abs = @abs(rx_in);
        const ry_abs = @abs(ry_in);
        if (rx_abs < least or ry_abs < least) {
            try self.lineTo(p1);
            return;
        }

        const phi = x_rot_deg * (std.math.pi / 180.0);
        const cos_phi = trig.cos(phi);
        const sin_phi = trig.sin(phi);
        const opposite = large_arc != sweep;
        // The fourth power of a large radius only fits into double precision.
        const arc = ArcCenter.find(f32, p0, p1, rx_abs, ry_abs, cos_phi, sin_phi, opposite) orelse
            ArcCenter.find(f64, p0, p1, rx_abs, ry_abs, cos_phi, sin_phi, opposite) orelse return;
        const rx = arc.rx;
        const ry = arc.ry;
        const cx = arc.cx;
        const cy = arc.cy;
        const ux = arc.ux;
        const uy = arc.uy;
        const vx = arc.vx;
        const vy = arc.vy;

        const theta1 = vecAngle(1.0, 0.0, ux, uy);
        var dtheta = vecAngle(ux, uy, vx, vy);
        if (!sweep and dtheta > 0.0) {
            dtheta -= 2.0 * std.math.pi;
        } else if (sweep and dtheta < 0.0) {
            dtheta += 2.0 * std.math.pi;
        }

        const arc_len_est = @abs(dtheta) * @max(rx, ry);
        const coarse = segmentCount(arc_len_est * 0.5, 4, 4, self.limits.max_segments_per_curve);
        const segs = self.limits.arcSegments(coarse, @max(rx, ry), @abs(dtheta));

        var step: usize = 1;
        while (step <= segs) : (step += 1) {
            const t = @as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(segs));
            const ang = theta1 + dtheta * t;
            const ca = trig.cos(ang);
            const sa = trig.sin(ang);
            const pt = Point{
                .x = cos_phi * rx * ca - sin_phi * ry * sa + cx,
                .y = sin_phi * rx * ca + cos_phi * ry * sa + cy,
            };
            try self.lineTo(pt);
        }
    }

    fn pushPoint(self: *PathBuilder, p: Point) PathError!void {
        if (self.total_points >= self.limits.max_total_points) return error.PointLimitExceeded;
        try self.cur_points.append(self.allocator, p);
        self.pen = p;
        self.end_direction = null;
        self.total_points += 1;
    }
};

/// An arc by its center, with radii large enough to reach both ends.
const ArcCenter = struct {
    rx: f32,
    ry: f32,
    cx: f32,
    cy: f32,
    /// From the center to the ends, where the ellipse is the unit circle.
    ux: f32,
    uy: f32,
    vx: f32,
    vy: f32,

    /// Calculates in `T`. Null if something does not fit into it or the result.
    fn find(comptime T: type, p0: Point, p1: Point, rx_in: T, ry_in: T, cos_phi: T, sin_phi: T, opposite: bool) ?ArcCenter {
        const x0: T = p0.x;
        const y0: T = p0.y;
        const x1: T = p1.x;
        const y1: T = p1.y;
        var rx = rx_in;
        var ry = ry_in;

        const dx = (x0 - x1) * 0.5;
        const dy = (y0 - y1) * 0.5;
        const x1p = cos_phi * dx + sin_phi * dy;
        const y1p = -sin_phi * dx + cos_phi * dy;

        const lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
        if (lambda > 1.0) {
            const s = @sqrt(lambda);
            rx *= s;
            ry *= s;
        }

        const rx2 = rx * rx;
        const ry2 = ry * ry;
        const x1p2 = x1p * x1p;
        const y1p2 = y1p * y1p;

        const whole = rx2 * ry2;
        const den = rx2 * y1p2 + ry2 * x1p2;
        if (!(std.math.isFinite(whole) and std.math.isFinite(den))) return null;
        const num = @max(0.0, whole - rx2 * y1p2 - ry2 * x1p2);
        const coef_mag = if (den > 0.0) @sqrt(num / den) else 0.0;
        const coef = if (opposite) coef_mag else -coef_mag;

        const cxp = coef * (rx * y1p / ry);
        const cyp = coef * -(ry * x1p / rx);

        const out: ArcCenter = .{
            .rx = @floatCast(rx),
            .ry = @floatCast(ry),
            .cx = @floatCast(cos_phi * cxp - sin_phi * cyp + (x0 + x1) * 0.5),
            .cy = @floatCast(sin_phi * cxp + cos_phi * cyp + (y0 + y1) * 0.5),
            .ux = @floatCast((x1p - cxp) / rx),
            .uy = @floatCast((y1p - cyp) / ry),
            .vx = @floatCast((-x1p - cxp) / rx),
            .vy = @floatCast((-y1p - cyp) / ry),
        };
        for ([_]f32{ out.rx, out.ry, out.cx, out.cy, out.ux, out.uy, out.vx, out.vy }) |v| if (!std.math.isFinite(v)) return null;
        return out;
    }
};

pub fn freeSubpaths(allocator: std.mem.Allocator, subpaths: []Subpath) void {
    for (subpaths) |sp| allocator.free(sp.points);
    allocator.free(subpaths);
}

pub fn parsePathData(allocator: std.mem.Allocator, d: []const u8, limits: PathLimits) PathError![]Subpath {
    var b = PathBuilder.init(allocator, limits);
    errdefer b.deinit();

    var i: usize = 0;
    var cmd: u8 = 0;
    var cur = Point{ .x = 0, .y = 0 };
    var start = Point{ .x = 0, .y = 0 };
    var last_ctrl = Point{ .x = 0, .y = 0 };
    var prev_cmd: u8 = 0;
    var commands: usize = 0;

    while (true) {
        skipSep(d, &i);
        if (i >= d.len) break;

        if (std.ascii.isAlphabetic(d[i])) {
            cmd = d[i];
            i += 1;
        } else if (cmd == 0) {
            return error.InvalidPath;
        }

        if (commands >= limits.max_commands) return error.CommandLimitExceeded;
        commands += 1;

        switch (cmd) {
            'M', 'm' => {
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                cur = if (cmd == 'm') .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                start = cur;
                try b.moveTo(cur);
                prev_cmd = cmd;
                cmd = if (cmd == 'm') 'l' else 'L';
            },
            'L', 'l' => {
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                cur = if (cmd == 'l') .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try b.lineTo(cur);
                prev_cmd = cmd;
            },
            'H', 'h' => {
                const x = readFloat(d, &i) orelse break;
                cur.x = if (cmd == 'h') cur.x + x else x;
                try b.lineTo(cur);
                prev_cmd = cmd;
            },
            'V', 'v' => {
                const y = readFloat(d, &i) orelse break;
                cur.y = if (cmd == 'v') cur.y + y else y;
                try b.lineTo(cur);
                prev_cmd = cmd;
            },
            'C', 'c' => {
                const x1 = readFloat(d, &i) orelse break;
                const y1 = readFloat(d, &i) orelse break;
                const x2 = readFloat(d, &i) orelse break;
                const y2 = readFloat(d, &i) orelse break;
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                const rel = cmd == 'c';
                const c1 = if (rel) Point{ .x = cur.x + x1, .y = cur.y + y1 } else Point{ .x = x1, .y = y1 };
                const c2 = if (rel) Point{ .x = cur.x + x2, .y = cur.y + y2 } else Point{ .x = x2, .y = y2 };
                const end = if (rel) Point{ .x = cur.x + x, .y = cur.y + y } else Point{ .x = x, .y = y };
                try b.cubicTo(cur, c1, c2, end);
                last_ctrl = c2;
                cur = end;
                prev_cmd = cmd;
            },
            'S', 's' => {
                const x2 = readFloat(d, &i) orelse break;
                const y2 = readFloat(d, &i) orelse break;
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                const rel = cmd == 's';
                const c1 = if (prev_cmd == 'C' or prev_cmd == 'c' or prev_cmd == 'S' or prev_cmd == 's')
                    Point{ .x = 2.0 * cur.x - last_ctrl.x, .y = 2.0 * cur.y - last_ctrl.y }
                else
                    cur;
                const c2 = if (rel) Point{ .x = cur.x + x2, .y = cur.y + y2 } else Point{ .x = x2, .y = y2 };
                const end = if (rel) Point{ .x = cur.x + x, .y = cur.y + y } else Point{ .x = x, .y = y };
                try b.cubicTo(cur, c1, c2, end);
                last_ctrl = c2;
                cur = end;
                prev_cmd = cmd;
            },
            'Q', 'q' => {
                const x1 = readFloat(d, &i) orelse break;
                const y1 = readFloat(d, &i) orelse break;
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                const rel = cmd == 'q';
                const c1 = if (rel) Point{ .x = cur.x + x1, .y = cur.y + y1 } else Point{ .x = x1, .y = y1 };
                const end = if (rel) Point{ .x = cur.x + x, .y = cur.y + y } else Point{ .x = x, .y = y };
                try b.quadTo(cur, c1, end);
                last_ctrl = c1;
                cur = end;
                prev_cmd = cmd;
            },
            'T', 't' => {
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                const rel = cmd == 't';
                const c1 = if (prev_cmd == 'Q' or prev_cmd == 'q' or prev_cmd == 'T' or prev_cmd == 't')
                    Point{ .x = 2.0 * cur.x - last_ctrl.x, .y = 2.0 * cur.y - last_ctrl.y }
                else
                    cur;
                const end = if (rel) Point{ .x = cur.x + x, .y = cur.y + y } else Point{ .x = x, .y = y };
                try b.quadTo(cur, c1, end);
                last_ctrl = c1;
                cur = end;
                prev_cmd = cmd;
            },
            'A', 'a' => {
                const rx = readFloat(d, &i) orelse break;
                const ry = readFloat(d, &i) orelse break;
                const rot = readFloat(d, &i) orelse break;
                const large = readFlag(d, &i) orelse break;
                const sweep = readFlag(d, &i) orelse break;
                const x = readFloat(d, &i) orelse break;
                const y = readFloat(d, &i) orelse break;
                const end = if (cmd == 'a') Point{ .x = cur.x + x, .y = cur.y + y } else Point{ .x = x, .y = y };
                try b.arcTo(cur, rx, ry, rot, large, sweep, end);
                cur = end;
                prev_cmd = cmd;
            },
            'Z', 'z' => {
                try b.closePath();
                cur = start;
                prev_cmd = cmd;
                cmd = 0;
            },
            else => return error.InvalidPath,
        }
    }

    return b.finish();
}

/// How many lines stand for a curve. `wanted` may be infinite or no number.
fn segmentCount(wanted: f32, extra: usize, least: usize, most: usize) usize {
    // `most` wins over `least`, and there is always one line.
    return @min(@max(std.math.lossyCast(usize, @ceil(wanted)) +| extra, least), @max(most, 1));
}

pub fn buildRect(
    allocator: std.mem.Allocator,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    rx_in: f32,
    ry_in: f32,
    limits: PathLimits,
) PathError![]Subpath {
    var b = PathBuilder.init(allocator, limits);
    errdefer b.deinit();
    if (w <= 0 or h <= 0) return b.finish();

    var rx = @max(0.0, rx_in);
    var ry = @max(0.0, ry_in);
    if (rx > 0 and ry == 0) ry = rx;
    if (ry > 0 and rx == 0) rx = ry;
    rx = @min(rx, w * 0.5);
    ry = @min(ry, h * 0.5);

    const least = 1e-4 / limits.fineness();
    if (rx <= least or ry <= least) {
        try b.moveTo(.{ .x = x, .y = y });
        try b.lineTo(.{ .x = x + w, .y = y });
        try b.lineTo(.{ .x = x + w, .y = y + h });
        try b.lineTo(.{ .x = x, .y = y + h });
        try b.closePath();
    } else {
        try b.moveTo(.{ .x = x + rx, .y = y });
        try b.lineTo(.{ .x = x + w - rx, .y = y });
        try b.arcTo(.{ .x = x + w - rx, .y = y }, rx, ry, 0, false, true, .{ .x = x + w, .y = y + ry });
        try b.lineTo(.{ .x = x + w, .y = y + h - ry });
        try b.arcTo(.{ .x = x + w, .y = y + h - ry }, rx, ry, 0, false, true, .{ .x = x + w - rx, .y = y + h });
        try b.lineTo(.{ .x = x + rx, .y = y + h });
        try b.arcTo(.{ .x = x + rx, .y = y + h }, rx, ry, 0, false, true, .{ .x = x, .y = y + h - ry });
        try b.lineTo(.{ .x = x, .y = y + ry });
        try b.arcTo(.{ .x = x, .y = y + ry }, rx, ry, 0, false, true, .{ .x = x + rx, .y = y });
        try b.closePath();
    }
    return b.finish();
}

pub fn buildEllipse(
    allocator: std.mem.Allocator,
    cx: f32,
    cy: f32,
    rx: f32,
    ry: f32,
    limits: PathLimits,
) PathError![]Subpath {
    var b = PathBuilder.init(allocator, limits);
    errdefer b.deinit();
    if (rx <= 0 or ry <= 0) return b.finish();

    const perim_est = 2.0 * std.math.pi * @max(rx, ry);
    const coarse = segmentCount(perim_est * 0.75, 12, 16, limits.max_segments_per_curve *| 4);
    const segs = @max(coarse, limits.arcSegments(0, @max(rx, ry), 2.0 * std.math.pi));
    var s: usize = 0;
    while (s < segs) : (s += 1) {
        const ang = (2.0 * std.math.pi) * @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(segs));
        const p = Point{ .x = cx + rx * trig.cos(ang), .y = cy + ry * trig.sin(ang) };
        if (s == 0) try b.moveTo(p) else try b.lineTo(p);
    }
    try b.closePath();
    return b.finish();
}

pub fn buildLine(allocator: std.mem.Allocator, x1: f32, y1: f32, x2: f32, y2: f32, limits: PathLimits) PathError![]Subpath {
    var b = PathBuilder.init(allocator, limits);
    errdefer b.deinit();
    try b.moveTo(.{ .x = x1, .y = y1 });
    try b.lineTo(.{ .x = x2, .y = y2 });
    return b.finish();
}

pub fn buildPoly(allocator: std.mem.Allocator, points_str: []const u8, closed: bool, limits: PathLimits) PathError![]Subpath {
    var b = PathBuilder.init(allocator, limits);
    errdefer b.deinit();

    var i: usize = 0;
    var first = true;
    while (true) {
        const x = readFloat(points_str, &i) orelse break;
        const y = readFloat(points_str, &i) orelse break;
        if (first) {
            try b.moveTo(.{ .x = x, .y = y });
            first = false;
        } else {
            try b.lineTo(.{ .x = x, .y = y });
        }
    }
    if (closed and !first) try b.closePath();
    return b.finish();
}

/// Twice the distance of `b` from the middle of `a` and `c`.
fn secondDifference(a: Point, b: Point, c: Point) f32 {
    return dist(.{ .x = 2.0 * b.x - a.x, .y = 2.0 * b.y - a.y }, c);
}

fn dist(a: Point, b: Point) f32 {
    return transform.length(b.x - a.x, b.y - a.y);
}

fn vecAngle(ux: f32, uy: f32, vx: f32, vy: f32) f32 {
    const dot = std.math.clamp(ux * vx + uy * vy, -1.0, 1.0);
    const det = ux * vy - uy * vx;
    const ang = std.math.acos(dot);
    return if (det < 0.0) -ang else ang;
}

fn isWs(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

fn skipSep(s: []const u8, i: *usize) void {
    while (i.* < s.len and (isWs(s[i.*]) or s[i.*] == ',')) : (i.* += 1) {}
}

fn readFlag(s: []const u8, i: *usize) ?bool {
    skipSep(s, i);
    if (i.* >= s.len) return null;
    const c = s[i.*];
    if (c == '0') {
        i.* += 1;
        return false;
    }
    if (c == '1') {
        i.* += 1;
        return true;
    }
    return null;
}

pub fn readFloat(s: []const u8, i: *usize) ?f32 {
    skipSep(s, i);
    if (i.* >= s.len) return null;
    const start = i.*;
    if (s[i.*] == '+' or s[i.*] == '-') i.* += 1;
    var saw_digit = false;
    while (i.* < s.len and std.ascii.isDigit(s[i.*])) : (i.* += 1) {
        saw_digit = true;
    }
    if (i.* < s.len and s[i.*] == '.') {
        i.* += 1;
        while (i.* < s.len and std.ascii.isDigit(s[i.*])) : (i.* += 1) {
            saw_digit = true;
        }
    }
    if (!saw_digit) return null;
    if (i.* < s.len and (s[i.*] == 'e' or s[i.*] == 'E')) {
        var look = i.* + 1;
        if (look < s.len and (s[look] == '+' or s[look] == '-')) look += 1;
        if (look < s.len and std.ascii.isDigit(s[look])) {
            i.* = look;
            while (i.* < s.len and std.ascii.isDigit(s[i.*])) : (i.* += 1) {}
        }
    }
    return std.fmt.parseFloat(f32, s[start..i.*]) catch null;
}
