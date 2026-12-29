const std = @import("std");
const path = @import("path.zig");
const svg = @import("svg.zig");
const transform = @import("transform.zig");
const trig = @import("trig.zig");
const Work = @import("work.zig").Work;

pub const Error = error{ PointLimitExceeded, RenderWorkLimitExceeded, OutOfMemory };

/// The outline of a stroke as closed polygons. All of them wind the same way, so
/// that filling them with the nonzero rule gives their union. `dashes` are in
/// user units. Everything is charged to `work` before it is made.
pub fn expandStroke(
    allocator: std.mem.Allocator,
    subpaths: []const path.Subpath,
    pres: *const svg.Presentation,
    dashes: svg.Dashes,
    plimits: path.PathLimits,
    work: *Work,
) Error![]path.Subpath {
    const hw = pres.stroke_width * 0.5;
    const fineness = plimits.fineness();
    var self: Stroker = .{
        .allocator = allocator,
        .work = work,
        .points_left = plimits.max_total_points *| 64,
        .hw = hw,
        .least = 1e-5 / fineness,
        .bevel_cos = 1.0 - path.tolerance / (hw * fineness),
        .cap = pres.stroke_linecap,
        .join = pres.stroke_linejoin,
        .miter_limit = pres.stroke_miterlimit,
    };
    defer self.dash_points.deinit(allocator);
    errdefer {
        for (self.out.items) |sp| allocator.free(sp.points);
        self.out.deinit(allocator);
    }
    if (hw <= self.least) return self.out.toOwnedSlice(allocator);
    if (self.cap == .round or self.join == .round) self.makeCircle(plimits);

    const pattern: ?Pattern = .init(dashes, self.least);
    var dash_points_left = plimits.max_total_points *| 4;
    for (subpaths) |sp| {
        if (!sp.drawn or sp.points.len == 0) continue;
        if (sp.points.len == 1) {
            // Without any direction, the caps follow the x axis.
            if (pattern == null or pattern.?.drawing()) try self.dot(sp.points[0], sp.start_direction orelse .{ .x = 1.0, .y = 0.0 });
        } else if (pattern) |start| {
            try self.dash(sp, start, @min(plimits.max_total_points, dash_points_left), &dash_points_left);
        } else {
            try self.line(withoutRepeatedStart(sp, 10.0 * self.least));
        }
    }

    return self.out.toOwnedSlice(allocator);
}

/// A closed subpath that returns to its start before closing has one segment of
/// no length there, which would take the join at that corner with it.
fn withoutRepeatedStart(sp: path.Subpath, least: f32) path.Subpath {
    var len = sp.points.len;
    if (sp.closed) {
        const first = sp.points[0];
        while (len > 2 and @abs(sp.points[len - 1].x - first.x) < least and
            @abs(sp.points[len - 1].y - first.y) < least) len -= 1;
    }
    var out = sp;
    out.points = sp.points[0..len];
    return out;
}

/// A place in a dash pattern.
const Pattern = struct {
    dashes: svg.Dashes,
    /// Lengths until the pattern repeats: an odd list repeats twice.
    count: usize,
    index: usize = 0,
    /// What is left of the dash or gap.
    rest: f32,
    /// The sum of the list.
    total: f32,

    /// Where the offset puts the start of a subpath. Null for a list without
    /// length, which gives a solid line.
    fn init(dashes: svg.Dashes, least: f32) ?Pattern {
        var total: f32 = 0.0;
        for (dashes.values[0..dashes.len]) |v| total += v;
        if (!(total > 0.0)) return null;

        const odd = dashes.len % 2 == 1;
        const period = if (odd) total * 2.0 else total;
        var off = @mod(dashes.offset, period);
        if (off < 0.0) off += period;
        // The period of huge dashes is infinite, and so would the offset be.
        if (!std.math.isFinite(off)) off = 0.0;

        var self: Pattern = .{
            .dashes = dashes,
            .count = if (odd) dashes.len * 2 else dashes.len,
            .rest = dashes.values[0],
            .total = total,
        };
        // A dash that ends at the start leaves no dot there, but one without length does.
        var skips: usize = 0;
        while (off > 0.0 and off >= self.rest - least and skips < self.count) : (skips += 1) {
            off = @max(0.0, off - self.rest);
            self.next();
        }
        self.rest = @max(0.0, self.rest - off);
        return self;
    }

    fn next(self: *Pattern) void {
        self.index = (self.index + 1) % self.count;
        self.rest = self.dashes.values[self.index % self.dashes.len];
    }

    fn drawing(self: *const Pattern) bool {
        return self.index % 2 == 0;
    }
};

/// The most points of a circle.
const max_circle = 256;

const Stroker = struct {
    allocator: std.mem.Allocator,
    work: *Work,
    out: std.ArrayList(path.Subpath) = .empty,
    /// The dash being drawn.
    dash_points: std.ArrayList(path.Point) = .empty,
    /// Where it sets off and where it goes.
    dash_start: path.Point = undefined,
    dash_end: path.Point = undefined,
    points_left: usize,
    hw: f32,
    /// Lengths up to this are none.
    least: f32,
    /// A round join looks like a bevel when half its turn has at least this cosine.
    bevel_cos: f32,
    cap: svg.LineCap,
    join: svg.LineJoin,
    miter_limit: f32,
    /// A circle around zero with the radius `hw`.
    circle: [max_circle]path.Point = undefined,
    circle_len: usize = 0,

    fn polygon(self: *Stroker, points: []const path.Point) Error!void {
        try self.work.charge(8 + points.len);
        if (points.len > self.points_left) return error.PointLimitExceeded;
        self.points_left -= points.len;
        try self.out.ensureUnusedCapacity(self.allocator, 1);
        self.out.appendAssumeCapacity(.{ .points = try self.allocator.dupe(path.Point, points), .closed = true });
    }

    /// Dashes along one subpath, of at most `max_points` points.
    fn dash(self: *Stroker, sp: path.Subpath, start: Pattern, max_points: usize, total_left: *usize) Error!void {
        // More dashes than there is room for, which rounding would run together.
        if (start.total <= self.least) return error.PointLimitExceeded;
        var pattern = start;
        var produced: usize = 0;
        self.dash_points.clearRetainingCapacity();

        const seg_count = if (sp.closed) sp.points.len else sp.points.len - 1;
        for (0..seg_count) |si| {
            const p0 = sp.points[si];
            const p1 = sp.points[(si + 1) % sp.points.len];
            const dx = p1.x - p0.x;
            const dy = p1.y - p0.y;
            const seg_len = transform.length(dx, dy);
            if (seg_len < self.least) continue;
            // Dashes cannot be counted along a segment without end.
            if (!std.math.isFinite(seg_len)) return error.PointLimitExceeded;
            const along: path.Point = .{ .x = dx / seg_len, .y = dy / seg_len };

            var pos: f32 = 0.0;
            while (seg_len - pos > self.least) {
                try self.work.charge(8);
                const step = @min(pattern.rest, seg_len - pos);
                const t0 = pos / seg_len;
                const t1 = (pos + step) / seg_len;

                if (pattern.drawing()) {
                    const needed: usize = if (self.dash_points.items.len == 0) 2 else 1;
                    if (needed > max_points - produced) return error.PointLimitExceeded;
                    produced += needed;
                    if (needed == 2) {
                        const at_start = si == 0 and pos == 0.0 and !sp.closed;
                        self.dash_start = if (at_start) sp.start_direction orelse along else along;
                    }
                    self.dash_end = along;
                    if (needed == 2) try self.dash_points.append(self.allocator, .{ .x = p0.x + dx * t0, .y = p0.y + dy * t0 });
                    if (step > self.least) try self.dash_points.append(self.allocator, .{ .x = p0.x + dx * t1, .y = p0.y + dy * t1 });
                }

                pos += step;
                pattern.rest -= step;
                if (pattern.rest <= self.least) {
                    if (pattern.drawing()) try self.endDash();
                    pattern.next();
                }
            }
        }
        if (!sp.closed) if (sp.end_direction) |u| {
            self.dash_end = u;
        };
        try self.endDash();
        total_left.* -= produced;
    }

    fn endDash(self: *Stroker) Error!void {
        const points = self.dash_points.items;
        switch (points.len) {
            0 => return,
            1 => try self.dot(points[0], self.dash_start),
            else => try self.line(.{
                .points = points,
                .start_direction = self.dash_start,
                .end_direction = self.dash_end,
            }),
        }
        self.dash_points.clearRetainingCapacity();
    }

    /// The caps of a line without length, which would point along `u`.
    fn dot(self: *Stroker, p: path.Point, u: path.Point) Error!void {
        switch (self.cap) {
            .butt => {},
            .round => try self.disc(p),
            .square => try self.segment(p, p, u, self.hw, self.hw),
        }
    }

    /// A segment in the direction `u`, longer by `ext0` and `ext1` at its ends.
    fn segment(self: *Stroker, p0: path.Point, p1: path.Point, u: path.Point, ext0: f32, ext1: f32) Error!void {
        const nx = -u.y * self.hw;
        const ny = u.x * self.hw;
        const s0 = path.Point{ .x = p0.x - u.x * ext0, .y = p0.y - u.y * ext0 };
        const s1 = path.Point{ .x = p1.x + u.x * ext1, .y = p1.y + u.y * ext1 };
        try self.polygon(&.{
            .{ .x = s0.x + nx, .y = s0.y + ny },
            .{ .x = s1.x + nx, .y = s1.y + ny },
            .{ .x = s1.x - nx, .y = s1.y - ny },
            .{ .x = s0.x - nx, .y = s0.y - ny },
        });
    }

    /// Two or more points, with caps if they are not closed.
    fn line(self: *Stroker, sp: path.Subpath) Error!void {
        const seg_count = if (sp.closed) sp.points.len else sp.points.len - 1;
        var i: usize = 0;
        while (i < seg_count) : (i += 1) {
            const p0 = sp.points[i];
            const p1 = sp.points[(i + 1) % sp.points.len];
            const dx = p1.x - p0.x;
            const dy = p1.y - p0.y;
            const len = transform.length(dx, dy);
            if (len < self.least) continue;

            const first = !sp.closed and i == 0;
            const last = !sp.closed and i + 1 == seg_count;
            const u: path.Point = .{ .x = dx / len, .y = dy / len };
            const starts = if (first and self.cap == .square) sp.start_direction orelse u else null;
            const ends = if (last and self.cap == .square) sp.end_direction orelse u else null;
            const turned_start = starts != null and !same(starts.?, u);
            const turned_end = ends != null and !same(ends.?, u);
            const ext0: f32 = if (starts != null and !turned_start) self.hw else 0.0;
            const ext1: f32 = if (ends != null and !turned_end) self.hw else 0.0;
            try self.segment(p0, p1, u, ext0, ext1);
            if (turned_start) {
                try self.segment(p0, p0, starts.?, self.hw, 0.0);
                try self.corner(p0, starts.?, u);
            }
            if (turned_end) {
                try self.segment(p1, p1, ends.?, 0.0, self.hw);
                try self.corner(p1, u, ends.?);
            }
            if (first and self.cap == .round) try self.disc(p0);
            if (last and self.cap == .round) try self.disc(p1);

            // Join between segment i and segment (i+1)
            if (!last) try self.appendJoin(p0, p1, sp.points[(i + 2) % sp.points.len]);
        }
    }

    /// Within the rounding of a direction.
    fn same(a: path.Point, b: path.Point) bool {
        return @abs(a.x - b.x) < 1e-6 and @abs(a.y - b.y) < 1e-6;
    }

    fn makeCircle(self: *Stroker, plimits: path.PathLimits) void {
        const wanted = plimits.arcSegments(12, self.hw, 2.0 * std.math.pi);
        // Points on both axes keep the extent of the circle.
        self.circle_len = @min((wanted +| 3) / 4 * 4, max_circle);
        for (self.circle[0..self.circle_len], 0..) |*p, k| {
            const ang = (2.0 * std.math.pi) * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(self.circle_len));
            p.* = .{ .x = self.hw * trig.cos(ang), .y = self.hw * trig.sin(ang) };
        }
    }

    fn disc(self: *Stroker, center: path.Point) Error!void {
        var pts: [max_circle]path.Point = undefined;
        const len = self.circle_len;
        // Stored backwards, so that the disc winds the same way as the segments.
        for (self.circle[0..len], 0..) |p, k| pts[len - 1 - k] = .{ .x = center.x + p.x, .y = center.y + p.y };
        try self.polygon(pts[0..len]);
    }

    fn appendJoin(self: *Stroker, p0: path.Point, p1: path.Point, p2: path.Point) Error!void {
        const dx1 = p1.x - p0.x;
        const dy1 = p1.y - p0.y;
        const l1 = transform.length(dx1, dy1);
        const dx2 = p2.x - p1.x;
        const dy2 = p2.y - p1.y;
        const l2 = transform.length(dx2, dy2);
        if (l1 < self.least or l2 < self.least) return if (self.join == .round) self.disc(p1);

        try self.corner(p1, .{ .x = dx1 / l1, .y = dy1 / l1 }, .{ .x = dx2 / l2, .y = dy2 / l2 });
    }

    /// The join at `p1` from the direction `from` to `to`.
    fn corner(self: *Stroker, p1: path.Point, from: path.Point, to: path.Point) Error!void {
        const hw = self.hw;
        const u1x = from.x;
        const u1y = from.y;
        const u2x = to.x;
        const u2y = to.y;
        const cross = u1x * u2y - u1y * u2x;
        const dot_product = std.math.clamp(u1x * u2x + u1y * u2y, -1.0, 1.0);
        const cos_half_turn = @sqrt(@max(0.0, (1.0 + dot_product) * 0.5));
        if (self.join == .round and !(cos_half_turn >= self.bevel_cos)) return self.disc(p1);
        if (@abs(cross) < 1e-4) return;

        const sign: f32 = if (cross > 0.0) -1.0 else 1.0;
        const n1 = path.Point{ .x = -u1y * hw * sign, .y = u1x * hw * sign };
        const n2 = path.Point{ .x = -u2y * hw * sign, .y = u2x * hw * sign };
        const a = path.Point{ .x = p1.x + n1.x, .y = p1.y + n1.y };
        const b = path.Point{ .x = p1.x + n2.x, .y = p1.y + n2.y };

        if (self.join == .miter) {
            if (cos_half_turn > 1e-4 and (1.0 / cos_half_turn) <= self.miter_limit) {
                const denom = u1x * u2y - u1y * u2x;
                if (@abs(denom) > 1e-5) {
                    const t = ((b.x - a.x) * u2y - (b.y - a.y) * u2x) / denom;
                    const m = path.Point{ .x = a.x + u1x * t, .y = a.y + u1y * t };
                    return self.polygon(&.{ p1, if (cross > 0.0) b else a, m, if (cross > 0.0) a else b });
                }
            }
        }

        try self.polygon(&.{ p1, if (cross > 0.0) b else a, if (cross > 0.0) a else b });
    }
};
