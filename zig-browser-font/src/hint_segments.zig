//! Finds the horizontal strokes of a glyph: segments of the outline that run
//! left or right, and the edges that segments of one height form.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const hint_outline = @import("hint_outline.zig");

const Direction = hint_outline.Direction;
const Outline = hint_outline.Outline;
const Point = hint_outline.Point;
const multiply = hint_outline.multiply;
const divide = hint_outline.divide;

const max_segments = 1000;
const max_score = 32000;

pub const Segment = struct {
    dir: Direction,
    round: bool = false,
    pos: i32 = 0,
    delta: i32 = 0,
    min: i32 = 0,
    max: i32 = 0,
    height: i32 = 0,
    score: i32 = max_score,
    /// How far the two sides of the stroke run together, for ideographs.
    length: i32 = 0,
    link: ?u16 = null,
    serif: ?u16 = null,
    first: u16,
    last: u16,
    edge: ?u16 = null,
    /// The next segment of the same edge, in a ring.
    next: u16 = 0,
};

pub const Edge = struct {
    fpos: i32,
    /// 1/64 pixels: scaled, then hinted.
    opos: i32,
    pos: i32,
    dir: Direction,
    round: bool = false,
    done: bool = false,
    /// Whether serifs stand on it.
    has_serif: bool = false,
    /// The height that this edge has to snap to.
    blue: ?i32 = null,
    link: ?u16 = null,
    serif: ?u16 = null,
    /// Scale between this edge and the next, once computed.
    scale: i32 = 0,
    first: u16,
    last: u16,
};

/// Null when the glyph has too many segments to hint.
pub fn segments(arena: std.mem.Allocator, outline: *const Outline) error{OutOfMemory}!?[]Segment {
    var list: std.ArrayList(Segment) = .empty;
    for (outline.contours) |contour| {
        var builder: Builder = .{ .outline = outline, .list = &list };
        if (!try builder.contour(arena, contour)) return null;
    }
    for (list.items) |*s| adjustHeight(outline.points, s);
    return list.items;
}

const Builder = struct {
    outline: *const Outline,
    list: *std.ArrayList(Segment),

    fn contour(self: *Builder, arena: std.mem.Allocator, c: hint_outline.Contour) !bool {
        const points = self.outline.points;
        const flat = @divTrunc(self.outline.units_per_em, 14);
        const lone = c.first == c.last;
        const list = self.list;

        // Start between two segments.
        var i = c.first;
        if (points[i].out_dir.horizontal() and points[c.previous(i)].out_dir.horizontal()) {
            const start = i;
            while (true) {
                i = c.previous(i);
                if (!points[i].out_dir.horizontal()) {
                    i = c.next(i);
                    break;
                }
                if (i == start) break;
            }
        }
        const last = i;

        var extent: Extent = .{};
        var before: Extent = .{};
        var previous: ?usize = null;
        var current: usize = 0;
        var on_segment = false;
        var passed = false;
        while (true) {
            const p = points[i];
            if (on_segment) {
                extent.add(p);
                if (p.out_dir != list.items[current].dir or i == last) {
                    if (previous) |at| {
                        if (list.items[current].first != list.items[at].last) previous = null;
                    }
                    if (previous) |at| {
                        const s = &list.items[at];
                        if (points[s.last].in_dir == p.in_dir) {
                            extent.join(before);
                            s.last = i;
                            extent.apply(s, flat);
                        } else if (before.max - before.min > extent.max - extent.min) {
                            before.lo = @min(before.lo, extent.lo);
                            before.hi = @max(before.hi, extent.hi);
                            s.last = i;
                            s.pos = (before.lo + before.hi) >> 1;
                            s.delta = (before.hi - before.lo) >> 1;
                        } else {
                            extent.lo = @min(before.lo, extent.lo);
                            extent.hi = @max(before.hi, extent.hi);
                            s.* = list.items[current];
                            s.last = i;
                            extent.apply(s, flat);
                            before = extent;
                        }
                        _ = list.pop();
                    } else {
                        const s = &list.items[current];
                        s.last = i;
                        extent.apply(s, flat);
                        previous = current;
                        before = extent;
                    }
                    on_segment = false;
                }
            }
            if (i == last) {
                if (passed) break;
                passed = true;
            }
            if (!on_segment and (p.out_dir.horizontal() or lone)) {
                if (list.items.len > max_segments) return false;
                current = list.items.len;
                try list.append(arena, .{ .dir = p.out_dir, .first = i, .last = i });
                extent = .{};
                extent.add(p);
                on_segment = !lone;
                if (lone) {
                    const s = &list.items[current];
                    s.pos = p.fy;
                    s.round = !p.on_curve;
                    s.min = p.fx;
                    s.max = p.fx;
                }
            }
            i = c.next(i);
        }
        return true;
    }
};

/// How far the points of a segment reach: `lo` and `hi` up, `min` and `max` along it.
const Extent = struct {
    lo: i32 = max_score,
    hi: i32 = -max_score,
    min: i32 = max_score,
    max: i32 = -max_score,
    min_on: i32 = max_score,
    max_on: i32 = -max_score,
    curved_min: bool = false,
    curved_max: bool = false,

    fn add(self: *Extent, p: Point) void {
        self.lo = @min(self.lo, p.fy);
        self.hi = @max(self.hi, p.fy);
        if (p.fx < self.min) {
            self.min = p.fx;
            self.curved_min = !p.on_curve;
        }
        if (p.fx > self.max) {
            self.max = p.fx;
            self.curved_max = !p.on_curve;
        }
        if (p.on_curve) {
            self.min_on = @min(self.min_on, p.fx);
            self.max_on = @max(self.max_on, p.fx);
        }
    }

    fn join(self: *Extent, other: Extent) void {
        self.lo = @min(self.lo, other.lo);
        self.hi = @max(self.hi, other.hi);
        if (other.min < self.min) {
            self.min = other.min;
            self.curved_min = other.curved_min;
        }
        if (other.max > self.max) {
            self.max = other.max;
            self.curved_max = other.curved_max;
        }
        self.min_on = @min(self.min_on, other.min_on);
        self.max_on = @max(self.max_on, other.max_on);
    }

    fn apply(self: Extent, s: *Segment, flat: i32) void {
        s.pos = (self.lo + self.hi) >> 1;
        s.delta = (self.hi - self.lo) >> 1;
        if ((self.curved_min or self.curved_max) and self.max_on - self.min_on < flat) s.round = true;
        s.min = self.min;
        s.max = self.max;
        s.height = self.max - self.min;
    }
};

fn adjustHeight(points: []const Point, s: *Segment) void {
    const first = points[s.first];
    const last = points[s.last];
    const before = points[first.prev].fx;
    const after = points[last.next].fx;
    if (first.fx < last.fx) {
        if (before < first.fx) s.height += (first.fx - before) >> 1;
        if (after > last.fx) s.height += (after - last.fx) >> 1;
    } else {
        if (before > first.fx) s.height += (before - first.fx) >> 1;
        if (after < last.fx) s.height += (last.fx - after) >> 1;
    }
}

/// Pairs the segments that are the two sides of one stroke. `max_width` is the
/// thickest usual stroke, or 0.
pub fn link(outline: *const Outline, list: []Segment, max_width: i32) void {
    const major: Direction = if (outline.clockwise) .right else .left;
    const least = @max(1, constant(outline.units_per_em, 8));
    const length_score = constant(outline.units_per_em, 6000);
    for (list, 0..) |*a, ia| {
        if (a.dir != major) continue;
        for (list, 0..) |*b, ib| {
            if (!a.dir.opposes(b.dir) or b.pos <= a.pos) continue;
            const len = @min(a.max, b.max) - @max(a.min, b.min);
            if (len < least) continue;
            const distance = b.pos - a.pos;
            const demerit = if (max_width != 0) blk: {
                const over = @divTrunc(distance << 10, max_width) - (1 << 10);
                break :blk if (over > 10_000) max_score else if (over > 0) @divTrunc(over * over, 3000) else 0;
            } else distance;
            const score = demerit + @divTrunc(length_score, len);
            if (score < a.score) {
                a.score = score;
                a.link = @intCast(ib);
            }
            if (score < b.score) {
                b.score = score;
                b.link = @intCast(ia);
            }
        }
    }
    for (list, 0..) |*a, ia| {
        const other = a.link orelse continue;
        const back = list[other].link;
        if (back == null or back.? != ia) {
            a.link = null;
            a.serif = back;
        }
    }
}

/// A length given for 2048 units per em.
pub fn constant(units_per_em: i32, value: i32) i32 {
    return @divTrunc(value * units_per_em, 2048);
}

pub const EdgeOptions = struct {
    scale: i32,
    /// How far apart, in font units, the segments of one edge may be.
    threshold: i32,
    /// Shorter segments form no edge of a letter.
    shortest: i32,
    ideographic: bool,
};

/// Edges sorted from the lowest to the highest.
pub fn edges(arena: std.mem.Allocator, outline: *const Outline, list: []Segment, options: EdgeOptions) error{OutOfMemory}![]Edge {
    const major: Direction = if (outline.clockwise) .right else .left;
    const scale = options.scale;
    const wide = multiply(options.threshold, scale) > 64 / 4;
    const reach = if (options.ideographic and !wide)
        options.threshold
    else
        divide(@min(multiply(options.threshold, scale), 64 / 4), scale);
    const thickest = divide(32, scale);
    var out: std.ArrayList(Edge) = .empty;
    for (list, 0..) |*s, i| {
        if (!options.ideographic) {
            if (s.height < options.shortest or s.delta > thickest or s.dir == .none) continue;
            if (s.serif != null and 2 * s.height < options.shortest *| 3) continue;
        }
        const at: u16 = @intCast(i);
        if (edgeFor(list, out.items, s, reach, options.ideographic)) |e| {
            append(list, e, at);
        } else {
            const opos = multiply(s.pos, scale);
            s.next = at;
            var place = out.items.len;
            while (place > 0) : (place -= 1) {
                const before = out.items[place - 1];
                if (before.fpos < s.pos or (before.fpos == s.pos and s.dir == major)) break;
            }
            try out.insert(arena, place, .{ .fpos = s.pos, .opos = opos, .pos = opos, .dir = s.dir, .first = at, .last = at });
        }
    }
    if (!options.ideographic) for (list, 0..) |s, i| {
        if (s.dir != .none) continue;
        for (out.items) |*e| if (@abs(s.pos - e.fpos) < reach) {
            append(list, e, @intCast(i));
            break;
        };
    };
    for (out.items, 0..) |e, i| {
        var ring = ringOf(list, e);
        while (ring.next()) |s| s.edge = @intCast(i);
    }
    for (0..out.items.len) |i| findRelations(list, out.items, @intCast(i));
    return out.items;
}

/// The first edge near the segment. For ideographs it is the nearest one whose
/// strokes also end near each other.
fn edgeFor(list: []Segment, all: []Edge, s: *const Segment, reach: i32, ideographic: bool) ?*Edge {
    var best: ?*Edge = null;
    var best_distance = reach;
    for (all) |*e| {
        const distance: i32 = @intCast(@abs(s.pos - e.fpos));
        if (distance >= best_distance or e.dir != s.dir) continue;
        if (!ideographic) return e;
        if (s.link) |other| if (endsElsewhere(list, e.*, list[other].pos, reach)) continue;
        best = e;
        best_distance = distance;
    }
    return best;
}

fn endsElsewhere(list: []Segment, e: Edge, end: i32, reach: i32) bool {
    var ring = ringOf(list, e);
    while (ring.next()) |s| {
        if (@abs(end - list[s.link orelse continue].pos) >= reach) return true;
    }
    return false;
}

fn append(list: []Segment, e: *Edge, i: u16) void {
    list[i].next = e.first;
    list[e.last].next = i;
    e.last = i;
}

const Ring = struct {
    list: []Segment,
    at: ?u16,
    last: u16,

    fn next(self: *Ring) ?*Segment {
        const i = self.at orelse return null;
        self.at = if (i == self.last) null else self.list[i].next;
        return &self.list[i];
    }
};

fn ringOf(list: []Segment, e: Edge) Ring {
    return .{ .list = list, .at = e.first, .last = e.last };
}

pub const Side = enum { previous, next };

pub fn nearestDone(all: []const Edge, i: usize, side: Side) ?usize {
    var at = i;
    while (if (side == .previous) at > 0 else at + 1 < all.len) {
        at = if (side == .previous) at - 1 else at + 1;
        if (all[at].done) return at;
    }
    return null;
}

fn findRelations(list: []Segment, all: []Edge, i: u16) void {
    const e = &all[i];
    var round: u32 = 0;
    var straight: u32 = 0;
    var ring = ringOf(list, e.*);
    while (ring.next()) |s| {
        if (s.round) round += 1 else straight += 1;
        const serif = if (s.serif) |other| blk: {
            const edge = list[other].edge;
            break :blk edge != null and edge.? != i;
        } else false;
        if (serif) {
            e.serif = closer(list, all, e, s, e.serif, s.serif.?);
            if (e.serif) |base| all[base].has_serif = true;
        } else if (s.link) |other| {
            if (list[other].edge != null) e.link = closer(list, all, e, s, e.link, other);
        }
    }
    // FreeType forgets the serifs of lower edges here, too.
    e.has_serif = false;
    e.round = round > 0 and round >= straight;
    if (e.serif != null and e.link != null) e.serif = null;
}

/// The edge of `other`, unless the edge known so far is at least as close.
fn closer(list: []const Segment, all: []const Edge, e: *const Edge, s: *const Segment, known: ?u16, other: u16) ?u16 {
    const k = known orelse return list[other].edge;
    const known_distance = @abs(e.fpos - all[k].fpos);
    return if (@abs(s.pos - list[other].pos) < known_distance) list[other].edge else k;
}
