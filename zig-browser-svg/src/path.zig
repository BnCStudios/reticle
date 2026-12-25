const std = @import("std");
const transform = @import("transform.zig");

pub const Point = transform.Point;

pub const Subpath = struct {
    points: []Point,
    closed: bool = false,
};

pub const PathLimits = struct {
    max_segments_per_curve: usize = 64,
    max_total_points: usize = 32_768,
};

pub const PathError = error{
    PointLimitExceeded,
    InvalidPath,
    OutOfMemory,
};

pub const PathBuilder = struct {
    allocator: std.mem.Allocator,
    subpaths: std.ArrayList(Subpath) = .empty,
    cur_points: std.ArrayList(Point) = .empty,
    cur_closed: bool = false,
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
        });
        self.cur_closed = false;
    }

    pub fn moveTo(self: *PathBuilder, p: Point) PathError!void {
        try self.flushCurrent();
        try self.pushPoint(p);
    }

    pub fn lineTo(self: *PathBuilder, p: Point) PathError!void {
        if (self.cur_points.items.len == 0) {
            try self.pushPoint(p);
            return;
        }
        const prev = self.cur_points.items[self.cur_points.items.len - 1];
        if (@abs(prev.x - p.x) < 1e-4 and @abs(prev.y - p.y) < 1e-4) return;
        try self.pushPoint(p);
    }

    pub fn closePath(self: *PathBuilder) PathError!void {
        if (self.cur_points.items.len == 0) return;
        self.cur_closed = true;
        try self.flushCurrent();
    }

    pub fn quadTo(self: *PathBuilder, p0: Point, p1: Point, p2: Point) PathError!void {
        const est = dist(p0, p1) + dist(p1, p2);
        const segs = segmentCount(est * 0.5, 4, 4, self.limits.max_segments_per_curve);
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
        const est = dist(p0, p1) + dist(p1, p2) + dist(p2, p3);
        const segs = segmentCount(est * 0.5, 6, 6, self.limits.max_segments_per_curve);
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
        if (@abs(p0.x - p1.x) < 1e-5 and @abs(p0.y - p1.y) < 1e-5) return;
        var rx = @abs(rx_in);
        var ry = @abs(ry_in);
        if (rx < 1e-5 or ry < 1e-5) {
            try self.lineTo(p1);
            return;
        }

        const phi = x_rot_deg * (std.math.pi / 180.0);
        const cos_phi = @cos(phi);
        const sin_phi = @sin(phi);

        const dx = (p0.x - p1.x) * 0.5;
        const dy = (p0.y - p1.y) * 0.5;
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

        const num = @max(0.0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2);
        const den = rx2 * y1p2 + ry2 * x1p2;
        const coef_mag = if (den > 1e-12) @sqrt(num / den) else 0.0;
        const coef = if (large_arc == sweep) -coef_mag else coef_mag;

        const cxp = coef * (rx * y1p / ry);
        const cyp = coef * -(ry * x1p / rx);

        const cx = cos_phi * cxp - sin_phi * cyp + (p0.x + p1.x) * 0.5;
        const cy = sin_phi * cxp + cos_phi * cyp + (p0.y + p1.y) * 0.5;

        const ux = (x1p - cxp) / rx;
        const uy = (y1p - cyp) / ry;
        const vx = (-x1p - cxp) / rx;
        const vy = (-y1p - cyp) / ry;

        const theta1 = vecAngle(1.0, 0.0, ux, uy);
        var dtheta = vecAngle(ux, uy, vx, vy);
        if (!sweep and dtheta > 0.0) {
            dtheta -= 2.0 * std.math.pi;
        } else if (sweep and dtheta < 0.0) {
            dtheta += 2.0 * std.math.pi;
        }

        const arc_len_est = @abs(dtheta) * @max(rx, ry);
        const segs = segmentCount(arc_len_est * 0.5, 4, 4, self.limits.max_segments_per_curve);

        var step: usize = 1;
        while (step <= segs) : (step += 1) {
            const t = @as(f32, @floatFromInt(step)) / @as(f32, @floatFromInt(segs));
            const ang = theta1 + dtheta * t;
            const ca = @cos(ang);
            const sa = @sin(ang);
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
        self.total_points += 1;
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

    while (true) {
        skipSep(d, &i);
        if (i >= d.len) break;

        if (std.ascii.isAlphabetic(d[i])) {
            cmd = d[i];
            i += 1;
        } else if (cmd == 0) {
            return error.InvalidPath;
        }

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
    return std.math.clamp(std.math.lossyCast(usize, @ceil(wanted)) +| extra, least, most);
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

    if (rx <= 1e-4 or ry <= 1e-4) {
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
    const segs = segmentCount(perim_est * 0.75, 12, 16, limits.max_segments_per_curve * 4);
    var s: usize = 0;
    while (s < segs) : (s += 1) {
        const ang = (2.0 * std.math.pi) * @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(segs));
        const p = Point{ .x = cx + rx * @cos(ang), .y = cy + ry * @sin(ang) };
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

fn dist(a: Point, b: Point) f32 {
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    return @sqrt(dx * dx + dy * dy);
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
