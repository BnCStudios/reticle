//! Moves the edges of a glyph to whole pixels and the outline along with them.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const hint_cjk = @import("hint_cjk.zig");
const hint_outline = @import("hint_outline.zig");
const hint_segments = @import("hint_segments.zig");
const hint_metrics = @import("hint_metrics.zig");
const Stems = @import("hint_stems.zig").Stems;

const Edge = hint_segments.Edge;
const Segment = hint_segments.Segment;
const Outline = hint_outline.Outline;
const nearestDone = hint_segments.nearestDone;
const multiply = hint_outline.multiply;
const divide = hint_outline.divide;

pub const Options = struct {
    size: f32,
    /// For marks and the like, which keep their own heights.
    non_base: bool = false,
    /// Whether strokes may change their thickness and letters their widths.
    whole: bool = false,
    italic: bool = false,
};

/// Where the outermost edges of a glyph were and are now.
pub const Sides = struct { left: Edge, right: Edge };

/// Fits heights, and widths where the style wants that. Returns the sides if
/// the widths were fitted.
pub fn hint(
    arena: std.mem.Allocator,
    outline: *Outline,
    metrics: *const hint_metrics.Metrics,
    scale: hint_metrics.Scale,
    options: Options,
) error{OutOfMemory}!?Sides {
    for (outline.points) |*p| {
        p.ox = multiply(p.fx, scale.x);
        p.oy = multiply(p.fy, scale.y);
        p.x = p.ox;
        p.y = p.oy;
    }
    if (metrics.blue_count == 0 and !metrics.ideographic) return null;
    var sides: ?Sides = null;
    if (metrics.ideographic or (options.whole and !options.italic)) {
        outline.transpose();
        defer outline.transpose();
        const edges = try hintAxis(arena, outline, metrics, scale, options, .across);
        if (edges.len > 1) sides = .{ .left = edges[0], .right = edges[edges.len - 1] };
    }
    _ = try hintAxis(arena, outline, metrics, scale, options, .up);
    return sides;
}

const Direction = enum { across, up };

/// Works on heights. For `across`, the outline is transposed.
fn hintAxis(
    arena: std.mem.Allocator,
    outline: *Outline,
    metrics: *const hint_metrics.Metrics,
    scale: hint_metrics.Scale,
    options: Options,
    direction: Direction,
) error{OutOfMemory}![]const Edge {
    const vertical = direction == .up;
    const axis = if (vertical) &metrics.up else &metrics.across;
    const stems: Stems = .{
        .axis = axis,
        .scale = if (vertical) scale.y else scale.x,
        .size = options.size,
        .adjust = options.whole,
        .vertical = vertical,
        .ideographic = metrics.ideographic,
    };
    const segments = try hint_segments.segments(arena, outline) orelse return &.{};
    if (metrics.ideographic)
        hint_cjk.link(outline, segments, stems.scale)
    else
        hint_segments.link(outline, segments, axis.widest());
    const edges = try hint_segments.edges(arena, outline, segments, .{
        .scale = stems.scale,
        .threshold = axis.edge_distance,
        .shortest = if (vertical) 0 else divide(64, scale.y),
        .ideographic = metrics.ideographic,
    });
    if (vertical and (metrics.ideographic or !options.non_base)) snapToBlues(outline, edges, metrics, scale);
    alignEdges(edges, stems);
    for (segments) |s| {
        const e = edges[s.edge orelse continue];
        var i = s.first;
        while (true) : (i = outline.points[i].next) {
            const p = &outline.points[i];
            p.y = if (metrics.ideographic) p.y +| (e.pos -| e.opos) else e.pos;
            p.touched = true;
            if (i == s.last) break;
        }
    }
    alignStrongPoints(outline, edges);
    outline.alignWeakPoints();
    return edges;
}

fn snapToBlues(outline: *const Outline, edges: []Edge, metrics: *const hint_metrics.Metrics, scale: hint_metrics.Scale) void {
    const farthest = @min(multiply(@divTrunc(outline.units_per_em, 40), scale.y), 64 / 2);
    for (edges) |*e| {
        const major = e.dir == @as(hint_outline.Direction, if (outline.clockwise) .right else .left);
        var best = farthest;
        for (metrics.blues[0..metrics.blue_count], scale.blues[0..metrics.blue_count]) |blue, fitted| {
            if (!fitted.active or blue.top == major) continue;
            const over = multiply(@intCast(@abs(e.fpos - blue.overshoot)), scale.y);
            const distance = multiply(@intCast(@abs(e.fpos - blue.reference)), scale.y);
            const round_nearer = metrics.ideographic and @abs(e.fpos - blue.reference) > @abs(e.fpos - blue.overshoot);
            if (distance < best and !round_nearer) {
                best = distance;
                e.blue = fitted.reference;
            }
            const may_reach_over = if (metrics.ideographic)
                round_nearer
            else
                e.round and distance != 0 and blue.top != (e.fpos < blue.reference);
            if (may_reach_over and over < best) {
                best = over;
                e.blue = fitted.overshoot;
            }
        }
    }
}

fn alignEdges(edges: []Edge, stems: Stems) void {
    var anchor: ?usize = null;
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const partner: ?*Edge = if (e.link) |l| &edges[l] else null;
        const base = if (e.blue != null) e else if (partner != null and partner.?.blue != null) partner.? else continue;
        const stem = if (base == e) partner else e;
        base.pos = base.blue.?;
        base.done = true;
        if (stem) |s| if (s.blue == null) {
            stems.alignLinked(base, s);
            s.done = true;
        };
        if (anchor == null) anchor = i;
    }

    const left_over, const placed = if (stems.ideographic) hint_cjk.alignStems(edges, stems, anchor) else alignStems(edges, stems, anchor);
    if (!stems.vertical) evenStrokes(edges, stems.ideographic);
    if (!left_over and placed != null) return;
    if (stems.ideographic) hint_cjk.alignRemaining(edges) else alignRemaining(edges, placed);
}

/// Returns whether edges are left over, and the first edge that was placed.
fn alignStems(edges: []Edge, stems: Stems, first_anchor: ?usize) struct { bool, ?usize } {
    var anchor = first_anchor;
    var left_over = false;
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const other = &edges[
            e.link orelse {
                left_over = true;
                continue;
            }
        ];
        if (other.blue != null) {
            stems.alignLinked(other, e);
            e.done = true;
            continue;
        }
        const designed = other.opos -| e.opos;
        const width = stems.fit(designed, 0, e, other);
        if (anchor) |a| {
            const start = edges[a].pos +| (e.opos -| edges[a].opos);
            const center = start +| (designed >> 1);
            if (other.done) {
                e.pos = other.pos -| width;
            } else if (width < 96) {
                const middle = stemMiddle(center, width);
                e.pos = middle -| @divTrunc(width, 2);
                other.pos = middle +| @divTrunc(width, 2);
            } else {
                const low = round(start);
                const high = round(start +| designed) -| width;
                const from_low = @abs(low +| (width >> 1) -| center);
                const from_high = @abs(high +| (width >> 1) -| center);
                e.pos = if (from_low < from_high) low else high;
                other.pos = e.pos +| width;
            }
            e.done = true;
            other.done = true;
            keepOrder(edges, i);
        } else {
            if (width < 96) {
                e.pos = stemMiddle(e.opos +| (designed >> 1), width) -| @divTrunc(width, 2);
                other.pos = e.pos +| width;
            } else {
                e.pos = round(e.opos);
            }
            e.done = true;
            stems.alignLinked(e, other);
            anchor = i;
        }
    }
    return .{ left_over, anchor };
}

/// Keeps the three stems of an "m" equally far apart.
fn evenStrokes(edges: []Edge, linked_only: bool) void {
    const at: [3]usize = switch (edges.len) {
        6 => .{ 0, 2, 4 },
        12 => .{ 1, 5, 9 },
        else => return,
    };
    if (linked_only) for (at) |i| if (edges[i].link != @as(u16, @intCast(i + 1))) return;
    const a = edges[at[0]];
    const b = edges[at[1]];
    const c = &edges[at[2]];
    if (@abs((b.opos -| a.opos) -| (c.opos -| b.opos)) >= 8) return;
    const delta = c.pos -| (2 *| b.pos -| a.pos);
    c.pos -|= delta;
    c.done = true;
    if (c.link) |l| {
        edges[l].pos -|= delta;
        edges[l].done = true;
    }
    if (edges.len == 12) {
        edges[8].pos -|= delta;
        edges[11].pos -|= delta;
    }
}

fn stemMiddle(center: i32, width: i32) i32 {
    const up: i32, const down: i32 = if (width <= 64) .{ 32, 32 } else .{ 38, 26 };
    const near = round(center);
    return if (@abs(center -| (near -| up)) < @abs(center -| (near +| down))) near -| up else near +| down;
}

/// Edges without a partner: serifs and lone strokes. As in FreeType, these may
/// pass their neighbours.
fn alignRemaining(edges: []Edge, first_anchor: ?usize) void {
    var anchor = first_anchor;
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const serif: ?*const Edge = if (e.serif) |s| &edges[s] else null;
        if (serif != null and @abs(serif.?.opos -| e.opos) < 64 + 16) {
            e.pos = serif.?.pos +| (e.opos -| serif.?.opos);
        } else if (anchor) |a| {
            const below = nearestDone(edges, i, .previous);
            const above = nearestDone(edges, i, .next);
            if (below != null and above != null) {
                const lo = edges[below.?];
                const hi = edges[above.?];
                e.pos = if (hi.opos == lo.opos)
                    lo.pos
                else
                    lo.pos +| hint_outline.scaled(e.opos -| lo.opos, hi.pos -| lo.pos, hi.opos -| lo.opos);
            } else {
                e.pos = edges[a].pos +| ((e.opos -| edges[a].opos +| 16) & ~@as(i32, 31));
            }
        } else {
            anchor = i;
            e.pos = round(e.opos);
        }
        e.done = true;
    }
}

/// Pulls a stem's lower edge back that has passed the edge below it.
fn keepOrder(edges: []Edge, i: usize) void {
    if (i == 0) return;
    const e = &edges[i];
    const below = edges[i - 1].pos;
    if (e.pos >= below) return;
    if (@abs(edges[e.link.?].pos -| below) > 16) e.pos = below;
}

/// Points that define the shape but lie on no edge.
fn alignStrongPoints(outline: *Outline, edges: []Edge) void {
    if (edges.len == 0) return;
    const lowest = edges[0];
    const highest = edges[edges.len - 1];
    for (outline.points) |*p| {
        if (p.touched or p.weak) continue;
        p.touched = true;
        if (p.fy <= lowest.fpos) {
            p.y = lowest.pos -| (lowest.opos -| p.oy);
            continue;
        }
        if (p.fy >= highest.fpos) {
            p.y = highest.pos +| (p.oy -| highest.opos);
            continue;
        }
        const above = edgeAt(edges, p.fy);
        if (edges[above].fpos == p.fy) {
            p.y = edges[above].pos;
            continue;
        }
        const lo = &edges[above - 1];
        if (lo.scale == 0) lo.scale = divide(edges[above].pos -| lo.pos, edges[above].fpos - lo.fpos);
        p.y = lo.pos +| multiply(p.fy - lo.fpos, lo.scale);
    }
}

/// The first edge at or above a height; of many edges, any one at that height.
fn edgeAt(edges: []const Edge, y: i32) usize {
    if (edges.len <= 8) for (edges, 0..) |e, i| if (e.fpos >= y) return i;
    var lo: usize = 0;
    var hi = edges.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (edges[mid].fpos == y) return mid;
        if (edges[mid].fpos > y) hi = mid else lo = mid + 1;
    }
    return lo;
}

pub fn round(v: i32) i32 {
    return (v +| 32) & ~@as(i32, 63);
}
