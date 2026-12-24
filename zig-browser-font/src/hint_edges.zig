//! Moves the edges of a glyph to whole pixels and the outline along with them.
//! Only heights change: advances and horizontal positions stay as designed.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const std = @import("std");
const hint_outline = @import("hint_outline.zig");
const hint_segments = @import("hint_segments.zig");
const hint_metrics = @import("hint_metrics.zig");

const Edge = hint_segments.Edge;
const Segment = hint_segments.Segment;
const Outline = hint_outline.Outline;
const multiply = hint_outline.multiply;
const divide = hint_outline.divide;

/// `non_base` is for marks and the like, which keep their own heights.
pub fn hint(
    arena: std.mem.Allocator,
    outline: *Outline,
    metrics: *const hint_metrics.Metrics,
    scale: hint_metrics.Scale,
    non_base: bool,
) error{OutOfMemory}!void {
    for (outline.points) |*p| {
        p.ox = multiply(p.fx, scale.x);
        p.oy = multiply(p.fy, scale.y);
        p.y = p.oy;
    }
    if (metrics.blue_count == 0) return;
    const segments = try hint_segments.segments(arena, outline) orelse return;
    hint_segments.link(outline, segments, metrics.max_width);
    const edges = try hint_segments.edges(arena, outline, segments, scale.y, metrics.edge_distance);
    if (!non_base) snapToBlues(outline, edges, metrics, scale);
    alignEdges(edges);
    for (segments) |s| {
        const e = edges[s.edge orelse continue];
        var i = s.first;
        while (true) : (i = outline.points[i].next) {
            outline.points[i].y = e.pos;
            outline.points[i].touched = true;
            if (i == s.last) break;
        }
    }
    alignStrongPoints(outline, edges);
    outline.alignWeakPoints();
}

fn snapToBlues(outline: *const Outline, edges: []Edge, metrics: *const hint_metrics.Metrics, scale: hint_metrics.Scale) void {
    const farthest = @min(multiply(@divTrunc(outline.units_per_em, 40), scale.y), 64 / 2);
    for (edges) |*e| {
        const major = e.dir == @as(hint_outline.Direction, if (outline.clockwise) .right else .left);
        var best = farthest;
        for (metrics.blues[0..metrics.blue_count], scale.blues[0..metrics.blue_count]) |blue, fitted| {
            if (!fitted.active or blue.top == major) continue;
            const distance = multiply(@intCast(@abs(e.fpos - blue.reference)), scale.y);
            if (distance < best) {
                best = distance;
                e.blue = fitted.reference;
            }
            if (!e.round or distance == 0 or blue.top == (e.fpos < blue.reference)) continue;
            const over = multiply(@intCast(@abs(e.fpos - blue.overshoot)), scale.y);
            if (over < best) {
                best = over;
                e.blue = fitted.overshoot;
            }
        }
    }
}

fn alignEdges(edges: []Edge) void {
    var anchor: ?usize = null;
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const partner: ?*Edge = if (e.link) |l| &edges[l] else null;
        const base = if (e.blue != null) e else if (partner != null and partner.?.blue != null) partner.? else continue;
        const stem = if (base == e) partner else e;
        base.pos = base.blue.?;
        base.done = true;
        if (stem) |s| if (s.blue == null) {
            s.pos = base.pos +| (s.opos -| base.opos);
            s.done = true;
        };
        if (anchor == null) anchor = i;
    }

    var skipped = false;
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const other = &edges[
            e.link orelse {
                skipped = true;
                continue;
            }
        ];
        if (other.blue != null) {
            e.pos = other.pos +| (e.opos -| other.opos);
            e.done = true;
            continue;
        }
        const width = other.opos -| e.opos;
        if (anchor) |a| {
            const start = edges[a].pos +| (e.opos -| edges[a].opos);
            const center = start +| (width >> 1);
            if (other.done) {
                e.pos = other.pos -| width;
            } else if (width < 96) {
                const middle = stemMiddle(center, width);
                e.pos = middle -| @divTrunc(width, 2);
                other.pos = middle +| @divTrunc(width, 2);
            } else {
                const low = round(start);
                const high = round(start +| width) -| width;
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
                e.pos = stemMiddle(e.opos +| (width >> 1), width) -| @divTrunc(width, 2);
            } else {
                e.pos = round(e.opos);
            }
            e.done = true;
            other.pos = e.pos +| width;
            anchor = i;
        }
    }
    if (skipped or anchor == null) alignRemaining(edges, anchor);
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

const Side = enum { previous, next };

fn nearestDone(edges: []const Edge, i: usize, side: Side) ?usize {
    var at = i;
    while (if (side == .previous) at > 0 else at + 1 < edges.len) {
        at = if (side == .previous) at - 1 else at + 1;
        if (edges[at].done) return at;
    }
    return null;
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
        const above = for (edges, 0..) |e, i| {
            if (e.fpos >= p.fy) break i;
        } else unreachable;
        if (edges[above].fpos == p.fy) {
            p.y = edges[above].pos;
            continue;
        }
        const lo = &edges[above - 1];
        if (lo.scale == 0) lo.scale = divide(edges[above].pos -| lo.pos, edges[above].fpos - lo.fpos);
        p.y = lo.pos +| multiply(p.fy - lo.fpos, lo.scale);
    }
}

pub fn round(v: i32) i32 {
    return (v +| 32) & ~@as(i32, 63);
}
