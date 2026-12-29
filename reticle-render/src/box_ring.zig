//! The coverage of a rounded border. Chrome strokes the middle of a border
//! that is equally wide everywhere, and fills between two boxes otherwise.
//!
//! Derived from Skia (SkStroke.cpp), Copyright 2008 The Android Open Source
//! Project; see LICENSE.skia beside this package's sources.

const std = @import("std");
const layout_mod = @import("layout");
const font = @import("font");
const border_style = @import("border_style.zig");
const corner_radii = @import("corner_radii.zig");
const Mask = @import("folded_mask.zig").Mask;
const IntClip = @import("clip_state.zig").IntClip;

const Rect = layout_mod.Rect;
const Radii = corner_radii.ResolvedCornerRadii;
const Path = font.aa_path.Path;
const Point = font.aa_edge.Point;
const Conic = font.aa_edge.Conic;

/// The width of a border that Chrome strokes: equal on all sides, with
/// circular corners that are round inside too.
pub fn evenWidth(widths: border_style.BorderWidths, outer: Radii, inner: Radii) ?f32 {
    const w = widths.top;
    if (w <= 0 or widths.right != w or widths.bottom != w or widths.left != w) return null;
    inline for (corner_names) |corner| {
        const x = @field(outer, corner ++ "_x");
        const y = @field(outer, corner ++ "_y");
        if ((x != 0 or y != 0) and !(near(x, y) and near(x, @field(inner, corner ++ "_x") + w) and
            near(y, @field(inner, corner ++ "_y") + w))) return null;
    }
    return w;
}

const corner_names = .{ "tl", "tr", "br", "bl" };

fn near(a: f32, b: f32) bool {
    return @abs(a - b) < 1e-3;
}

/// Boxes at least this long keep their middle, so that the rasterizer treats a
/// folded box like the whole one.
const least_folded = 64;

/// All of a box is filled, however little of it is repainted.
const most_pixels = 1 << 18;

/// Null if the box is too large for that, or too small to have an outline.
pub fn coverage(
    allocator: std.mem.Allocator,
    rect: Rect,
    radii: Radii,
    widths: border_style.BorderWidths,
    inner: Rect,
    inner_radii: Radii,
    clip: IntClip,
) error{OutOfMemory}!?Mask {
    if (!std.math.isFinite(rect.x + rect.y + rect.w + rect.h) or !radii.isFinite() or !inner_radii.isFinite()) return null;
    const x = foldAxis(rect.x, rect.w, @max(radii.tl_x, radii.bl_x, widths.left), @max(radii.tr_x, radii.br_x, widths.right));
    const y = foldAxis(rect.y, rect.h, @max(radii.tl_y, radii.tr_y, widths.top), @max(radii.bl_y, radii.br_y, widths.bottom));
    const small: Rect = .{ .x = x.start, .y = y.start, .w = rect.w - x.less, .h = rect.h - y.less };

    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var path: Path = .{};
    if (evenWidth(widths, radii, inner_radii)) |width| {
        const middle: Rect = .{ .x = small.x + width / 2, .y = small.y + width / 2, .w = small.w - width, .h = small.h - width };
        var stroker: Stroker = .{ .arena = arena, .radius = width / 2 };
        path = try stroker.stroke(cornersOf(middle, radii.insetEdges(width / 2, width / 2, width / 2, width / 2, middle.w, middle.h)));
    } else {
        try addBox(arena, &path, cornersOf(small, radii), false);
        const inside: Rect = .{
            .x = small.x + (inner.x - rect.x),
            .y = small.y + (inner.y - rect.y),
            .w = inner.w - x.less,
            .h = inner.h - y.less,
        };
        if (inside.w > 0 and inside.h > 0) try addBox(arena, &path, cornersOf(inside, inner_radii), true);
    }
    const area = path.bounds() orelse return null;
    const size = @as(usize, area.width()) * area.height();
    if (area.width() > font.aa_edge.max_coordinate / 2 or size > most_pixels) return null;
    const bounds: IntClip = .{ .x0 = area.x0 + x.moved, .y0 = area.y0 + y.moved, .x1 = area.x1 + x.moved, .y1 = area.y1 + y.moved };
    const wider: i32 = @intFromFloat(x.less);
    const higher: i32 = @intFromFloat(y.less);
    const stretch: Mask.Stretch = .{ .column = x.middle, .row = y.middle, .wider = wider, .higher = higher };
    if (!stretch.fits(bounds)) return null;
    const alphas = try allocator.alloc(u8, size);
    errdefer allocator.free(alphas);
    const pairs = try allocator.alloc(bool, size);
    errdefer allocator.free(pairs);
    try font.aa_path.fillMarking(allocator, path, area, alphas, pairs);
    return .{
        .alphas = alphas,
        .pairs = pairs,
        .bounds = bounds,
        .visible = (IntClip{ .x0 = bounds.x0, .y0 = bounds.y0, .x1 = bounds.x1 + wider, .y1 = bounds.y1 + higher }).intersect(clip),
        .stretch = stretch,
    };
}

/// Fills `alphas`, which has the pixels of `bounds`, with what is in `outer`
/// and not in `hole`. False if the shape is too large for the rasterizer.
pub fn around(allocator: std.mem.Allocator, bounds: IntClip, outer: Rect, hole: Rect, hole_radii: Radii, alphas: []u8) error{OutOfMemory}!bool {
    const x: f32 = @floatFromInt(bounds.x0);
    const y: f32 = @floatFromInt(bounds.y0);
    const w: f32 = @floatFromInt(bounds.x1 - bounds.x0);
    const h: f32 = @floatFromInt(bounds.y1 - bounds.y0);
    const inside: Rect = .{ .x = hole.x - x, .y = hole.y - y, .w = hole.w, .h = hole.h };
    const limit = font.aa_edge.max_coordinate / 2;
    if (!(@max(w, h) <= limit and @min(inside.x, inside.y) >= -limit and @max(inside.x + inside.w, inside.y + inside.h) <= limit)) return false;
    // What is outside of the pixels does not matter.
    const x0 = @max(outer.x - x, -1);
    const y0 = @max(outer.y - y, -1);
    const around_it: Rect = .{ .x = x0, .y = y0, .w = @min(outer.x + outer.w - x, w + 1) - x0, .h = @min(outer.y + outer.h - y, h + 1) - y0 };
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var path: Path = .{};
    try addBox(arena.allocator(), &path, cornersOf(around_it, .{}), false);
    try addBox(arena.allocator(), &path, cornersOf(inside, hole_radii), true);
    try font.aa_path.fill(allocator, path, .{ .x0 = 0, .y0 = 0, .x1 = bounds.x1 - bounds.x0, .y1 = bounds.y1 - bounds.y0 }, alphas);
    return true;
}

const Fold = struct {
    /// Where the smaller box starts, less than a pixel from 0.
    start: f32,
    moved: i32,
    /// How many whole pixels are left out, all at the pixel `middle`.
    less: f32,
    middle: i32,
};

fn foldAxis(start: f32, size: f32, before: f32, after: f32) Fold {
    const whole = @floor(std.math.clamp(start, -1e6, 1e6));
    const kept = @max(least_folded, @ceil(before) + @ceil(after) + 8);
    return .{
        .start = start - whole,
        .moved = @intFromFloat(whole),
        .less = @floor(std.math.clamp(size - kept, 0, 1e6)),
        .middle = @intFromFloat(@min(@ceil(before) + 3, 1e6)),
    };
}

/// The corners clockwise from the top left, each as start, control point and end.
fn cornersOf(r: Rect, radii: Radii) [4][3]Point {
    const x1 = r.x + r.w;
    const y1 = r.y + r.h;
    return .{
        .{ .{ .x = r.x, .y = r.y + radii.tl_y }, .{ .x = r.x, .y = r.y }, .{ .x = r.x + radii.tl_x, .y = r.y } },
        .{ .{ .x = x1 - radii.tr_x, .y = r.y }, .{ .x = x1, .y = r.y }, .{ .x = x1, .y = r.y + radii.tr_y } },
        .{ .{ .x = x1, .y = y1 - radii.br_y }, .{ .x = x1, .y = y1 }, .{ .x = x1 - radii.br_x, .y = y1 } },
        .{ .{ .x = r.x + radii.bl_x, .y = y1 }, .{ .x = r.x, .y = y1 }, .{ .x = r.x, .y = y1 - radii.bl_y } },
    };
}

fn addBox(arena: std.mem.Allocator, path: *Path, corners: [4][3]Point, backwards: bool) error{OutOfMemory}!void {
    var box: Path = .{};
    try box.moveTo(arena, corners[3][2]);
    for (corners) |corner| {
        try box.lineTo(arena, corner[0]);
        if (std.meta.eql(corner[0], corner[2])) continue;
        var storage: [Conic.max_quads][3]Point = undefined;
        for ((Conic{ .p = corner, .weight = std.math.sqrt1_2 }).quads(&storage)) |q| try box.quadTo(arena, q[1], q[2]);
    }
    if (backwards) return addReversed(arena, path, box);
    try path.verbs.appendSlice(arena, box.verbs.items);
    try path.points.appendSlice(arena, box.points.items);
}

fn addReversed(arena: std.mem.Allocator, path: *Path, box: Path) error{OutOfMemory}!void {
    const p = box.points.items;
    if (p.len == 0) return;
    var at = p.len - 1;
    try path.moveTo(arena, p[at]);
    var i = box.verbs.items.len;
    while (i > 1) {
        i -= 1;
        switch (box.verbs.items[i]) {
            .move => unreachable,
            .line => {
                at -= 1;
                try path.lineTo(arena, p[at]);
            },
            .quad => {
                at -= 2;
                try path.quadTo(arena, p[at + 1], p[at]);
            },
        }
    }
}

/// Follows a rounded box at a distance on both sides.
const Stroker = struct {
    arena: std.mem.Allocator,
    radius: f32,
    outer: Path = .{},
    inner: Path = .{},
    /// The last point on the box and the direction there.
    at: Point = undefined,
    normal: ?Point = null,
    first_normal: Point = undefined,
    after_line: bool = false,

    const tolerance = 0.25;
    const most_splits = 16;

    /// Empty if every side is too short to have a direction.
    fn stroke(self: *Stroker, corners: [4][3]Point) error{OutOfMemory}!Path {
        self.at = corners[3][2];
        for (corners) |corner| {
            try self.line(corner[0]);
            if (@abs(corner[2].x - corner[0].x) > 1e-3) try self.curve(corner);
        }
        if (self.normal == null) return .{};
        try self.join(self.first_normal, self.after_line);
        try addReversed(self.arena, &self.outer, self.inner);
        return self.outer;
    }

    fn line(self: *Stroker, to: Point) !void {
        if (@abs(to.x - self.at.x) < 1e-3 and @abs(to.y - self.at.y) < 1e-3) return;
        const n = self.normalOf(minus(to, self.at));
        try self.join(n, true);
        try self.outer.lineTo(self.arena, plus(to, n));
        try self.inner.lineTo(self.arena, minus(to, n));
        self.at = to;
        self.normal = n;
        self.after_line = true;
    }

    fn curve(self: *Stroker, p: [3]Point) !void {
        try self.join(self.normalOf(minus(p[1], p[0])), false);
        const arc: Arc = .{ .p = p, .radius = self.radius };
        try arc.follow(self.arena, &self.outer, 1, arc.at(0, 1), arc.at(1, 1), 0, 1, 0);
        try arc.follow(self.arena, &self.inner, -1, arc.at(0, -1), arc.at(1, -1), 0, 1, 0);
        self.at = p[2];
        self.normal = self.normalOf(minus(p[2], p[1]));
        self.after_line = false;
    }

    /// Connects to a piece that starts with the normal `n`.
    fn join(self: *Stroker, n: Point, to_line: bool) !void {
        const before = self.normal orelse {
            self.first_normal = n;
            try self.outer.moveTo(self.arena, plus(self.at, n));
            try self.inner.moveTo(self.arena, minus(self.at, n));
            return;
        };
        if (before.x * n.x + before.y * n.y > 0.5 * self.radius * self.radius) return;
        const tip = plus(self.at, plus(before, n));
        if (self.after_line) {
            self.outer.points.items[self.outer.points.items.len - 1] = tip;
        } else try self.outer.lineTo(self.arena, tip);
        if (!to_line) try self.outer.lineTo(self.arena, plus(self.at, n));
        try self.inner.lineTo(self.arena, self.at);
        try self.inner.lineTo(self.arena, minus(self.at, n));
    }

    fn normalOf(self: *const Stroker, v: Point) Point {
        const u = withLength(v, self.radius);
        return .{ .x = u.y, .y = -u.x };
    }

    const Arc = struct {
        p: [3]Point,
        radius: f32,

        const Ray = struct { on: Point, tangent: Point };

        /// The point beside the curve at `t`, on the outside for `side` 1.
        fn at(self: Arc, t: f32, side: f32) Ray {
            const w: f32 = std.math.sqrt1_2;
            const p0 = self.p[0];
            const p1 = self.p[1];
            const p2 = self.p[2];
            var on: Point = undefined;
            var d: Point = undefined;
            const denominator = (-(2.0 * (w - 1.0)) * t + 2.0 * (w - 1.0)) * t + 1.0;
            inline for (.{ "x", "y" }) |axis| {
                const a = @field(p0, axis);
                const b = @field(p1, axis) * w;
                const c = @field(p2, axis);
                @field(on, axis) = (((c - 2.0 * b + a) * t + 2.0 * (b - a)) * t + a) / denominator;
                const chord = c - a;
                const start = w * (@field(p1, axis) - a);
                @field(d, axis) = ((w * chord - chord) * t + (chord - start - start)) * t + start;
            }
            const tangent = withLength(d, self.radius);
            return .{ .on = .{ .x = on.x + side * tangent.y, .y = on.y - side * tangent.x }, .tangent = tangent };
        }

        /// Appends curves that stay near the ones beside this arc.
        fn follow(self: Arc, arena: std.mem.Allocator, out: *Path, side: f32, from: Ray, to: Ray, t0: f32, t1: f32, depth: u32) error{OutOfMemory}!void {
            const t = (t0 + t1) * 0.5;
            const middle = self.at(t, side);
            switch (fit(from, to, middle, self.at(t, 0).on)) {
                .line => return out.lineTo(arena, to.on),
                .curve => |control| return out.quadTo(arena, control, to.on),
                .split => {},
            }
            if (depth == most_splits) return out.lineTo(arena, to.on);
            try self.follow(arena, out, side, from, middle, t0, t, depth + 1);
            try self.follow(arena, out, side, middle, to, t, t1, depth + 1);
        }

        const Fit = union(enum) { line, curve: Point, split };

        fn fit(from: Ray, to: Ray, middle: Ray, base: Point) Fit {
            // Rounded as Skia does, which keeps the ends of the tangents.
            const from_tangent = minus(plus(from.on, from.tangent), from.on);
            const to_tangent = minus(plus(to.on, to.tangent), to.on);
            const denominator = cross(from_tangent, to_tangent);
            if (denominator == 0) return .line;
            const across = minus(from.on, to.on);
            const a = cross(to_tangent, across);
            const b = cross(from_tangent, across);
            if ((a >= 0) == (b >= 0)) {
                return if (lengthSquared(across) <= tolerance * tolerance * tolerance * tolerance) .line else .split;
            }
            const k = a / denominator;
            const control = plus(from.on, .{ .x = from_tangent.x * k, .y = from_tangent.y * k });
            const q = [3]Point{ from.on, control, to.on };
            const half = quadAt(q, 0.5);
            if (lengthSquared(minus(middle.on, half)) <= tolerance * tolerance) return .{ .curve = control };
            const hit = crossing(middle.on, base, q) orelse return .split;
            const slack = tolerance * (1.0 - @abs(hit - 0.5) * 2.0);
            return if (lengthSquared(minus(middle.on, quadAt(q, hit))) <= slack * slack) .{ .curve = control } else .split;
        }
    };
};

/// Where the line through `a` and `b` meets the curve, if it does so once.
fn crossing(a: Point, b: Point, q: [3]Point) ?f32 {
    const v = minus(b, a);
    var r: [3]f64 = undefined;
    for (&r, q) |*to, p| to.* = cross(v, minus(p, a));
    const square = r[2] - 2.0 * r[1] + r[0];
    const linear = 2.0 * (r[1] - r[0]);
    var roots: [2]f64 = undefined;
    if (square == 0) {
        roots = .{ -r[0] / linear, -1 };
    } else {
        const inside = linear * linear - 4.0 * square * r[0];
        if (inside < 0) return null;
        const root = @sqrt(inside);
        const h = if (linear < 0) -(linear - root) * 0.5 else -(linear + root) * 0.5;
        roots = .{ h / square, r[0] / h };
    }
    var found: ?f32 = null;
    for (roots) |t| if (t > 0 and t < 1) {
        if (found != null) return null;
        found = @floatCast(t);
    };
    return found;
}

fn quadAt(q: [3]Point, t: f32) Point {
    return .{
        .x = ((q[2].x - 2.0 * q[1].x + q[0].x) * t + 2.0 * (q[1].x - q[0].x)) * t + q[0].x,
        .y = ((q[2].y - 2.0 * q[1].y + q[0].y) * t + 2.0 * (q[1].y - q[0].y)) * t + q[0].y,
    };
}

fn plus(a: Point, b: Point) Point {
    return .{ .x = a.x + b.x, .y = a.y + b.y };
}

fn minus(a: Point, b: Point) Point {
    return .{ .x = a.x - b.x, .y = a.y - b.y };
}

fn cross(a: Point, b: Point) f32 {
    return a.x * b.y - a.y * b.x;
}

fn lengthSquared(v: Point) f32 {
    return v.x * v.x + v.y * v.y;
}

fn withLength(v: Point, length: f32) Point {
    const x: f64 = v.x;
    const y: f64 = v.y;
    const size = @sqrt(x * x + y * y);
    if (size == 0) return .{ .x = length, .y = 0 };
    const scale = length / size;
    return .{ .x = @floatCast(x * scale), .y = @floatCast(y * scale) };
}
