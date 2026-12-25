//! Fits signs that have no letter shapes, like ideographs, arrows and check
//! marks. Their strokes keep a distance from each other and move only a little.
//!
//! Derived from skrifa's autohinter, Copyright 2019 Fontations Developers (see
//! LICENSE.skrifa beside this package's sources), which follows FreeType's.

const hint_outline = @import("hint_outline.zig");
const hint_segments = @import("hint_segments.zig");
const Stems = @import("hint_stems.zig").Stems;

const Edge = hint_segments.Edge;
const Segment = hint_segments.Segment;
const Outline = hint_outline.Outline;

/// Pairs the segments that are the two sides of one stroke.
pub fn link(outline: *const Outline, list: []Segment, scale: i32) void {
    const major: hint_outline.Direction = if (outline.clockwise) .right else .left;
    const least = hint_segments.constant(outline.units_per_em, 8);
    const far = hint_outline.divide(64 * 3, scale);
    for (list, 0..) |*a, ia| {
        if (a.dir != major) continue;
        for (list, 0..) |*b, ib| {
            if (ia == ib or !a.dir.opposes(b.dir) or b.pos < a.pos) continue;
            const distance = b.pos - a.pos;
            const length = @min(a.max, b.max) - @max(a.min, b.min);
            if (length < least) continue;
            const better_a = better(a, distance, length);
            const better_b = better(b, distance, length);
            if (better_a) pair(a, ib, distance, length);
            if (better_b) pair(b, ia, distance, length);
        }
    }

    for (0..list.len) |i| dropWider(list, i, far);

    for (list, 0..) |*s, i| {
        const other = list[s.link orelse continue];
        if (other.link == @as(u16, @intCast(i))) continue;
        s.link = null;
        if (other.score < far or s.score < other.score *| 4) s.serif = other.link;
    }
}

fn better(s: *const Segment, distance: i32, length: i32) bool {
    return distance * 8 < s.score *| 9 and (distance * 8 < s.score *| 7 or s.length < length);
}

fn pair(s: *Segment, other: usize, distance: i32, length: i32) void {
    s.score = distance;
    s.length = length;
    s.link = @intCast(other);
}

/// Of two strokes of which one lies within the other, only one is real.
fn dropWider(list: []Segment, i: usize, far: i32) void {
    const inner = list[i];
    if (inner.score >= far) return;
    const inner_end = inner.link orelse return;
    const end = list[inner_end];
    if (end.link != @as(u16, @intCast(i)) or end.pos <= inner.pos) return;
    for (0..list.len) |k| {
        const outer = list[k];
        if (k == i or outer.pos > inner.pos) continue;
        const outer_end = outer.link orelse continue;
        if (list[outer_end].link != @as(u16, @intCast(k)) or list[outer_end].pos < end.pos) continue;
        if (inner.pos == outer.pos and end.pos == list[outer_end].pos) continue;
        if (outer.score <= inner.score or inner.score *| 4 <= outer.score) continue;
        if (inner.length < outer.length *| 3) {
            list[i].link = null;
            list[inner_end].link = null;
            return;
        }
        for (list) |*s| {
            const other = s.link orelse continue;
            if (other == k) {
                s.link = null;
                s.serif = inner_end;
            } else if (other == outer_end) {
                s.link = null;
                s.serif = @intCast(i);
            }
        }
    }
}

/// Returns whether edges are left over, and the first edge that was placed.
pub fn alignStems(edges: []Edge, stems: Stems, first_anchor: ?usize) struct { bool, ?usize } {
    var anchor = first_anchor;
    var left_over = false;
    var last_stem: ?i32 = null;
    var delta: i32 = 0;
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const partner = e.link orelse {
            left_over = true;
            continue;
        };
        const other = &edges[partner];
        if (last_stem) |last| if (e.pos < last +| 64 or other.pos < last +| 64) {
            left_over = true;
            continue;
        };
        if (other.blue != null) {
            stems.alignLinked(other, e);
            e.done = true;
            continue;
        }
        if (partner < i) {
            last_stem = e.pos;
            e.done = true;
            stems.alignLinked(other, e);
            continue;
        }
        const moved = alignStem(e, other, stems, delta);
        if (!stems.vertical and anchor == null) delta = moved;
        anchor = i;
        e.done = true;
        other.done = true;
        last_stem = other.pos;
    }
    return .{ left_over, anchor };
}

/// Moves a stroke so that one of its sides lies near a pixel boundary.
fn alignStem(e: *Edge, other: *Edge, stems: Stems, before: i32) i32 {
    const width = stems.fit(other.opos -| e.opos, 0, e, other);
    const start = (@divTrunc(e.opos +| other.opos, 2) +| before) -| @divTrunc(width, 2);
    var delta = shift(start, width, 64 - tolerance(e, other, stems));
    if (!stems.adjust) delta = @max(-14, @min(14, delta));
    const first, const last = if (e.opos < other.opos) .{ e, other } else .{ other, e };
    first.pos = start +| delta;
    last.pos = first.pos +| width;
    return delta;
}

fn tolerance(e: *const Edge, other: *const Edge, stems: Stems) i32 {
    if (stems.adjust) return 0;
    const gap: i32 = if (stems.vertical) 9 else 15;
    return if (e.round and other.round) gap else @divTrunc(gap, 3);
}

fn shift(start: i32, width: i32, threshold: i32) i32 {
    const start_part = start & 63;
    const end_part = (start +| width) & 63;
    if (start_part == 0 or end_part == 0) return 0;
    const start_rest = 64 - start_part;
    const end_rest = 64 - end_part;
    if (width <= threshold) {
        if (end_part >= width) return 0;
        return if (start_rest <= end_part) start_rest else -end_part;
    }
    if (threshold < 64 and @max(start_part, start_rest, end_part, end_rest) >= threshold) return 0;
    var offset = width & 63;
    if (offset < 32) {
        if (start_rest <= offset or end_part <= offset) return 0;
    } else {
        offset = 64 - threshold;
    }
    const start_down = threshold - start_rest;
    const start_up = start_rest - offset;
    const end_up = threshold - end_part;
    const end_down = end_part - offset;
    const at_start = if (start_down <= start_up) -start_down else start_up;
    const at_end = if (end_down <= end_up) -end_down else end_up;
    return if (@abs(at_start) <= @abs(at_end)) at_start else at_end;
}

/// Edges without a partner, and strokes too close to the one before.
pub fn alignRemaining(edges: []Edge) void {
    for (edges) |*e| {
        if (e.done) continue;
        const serif = &edges[e.serif orelse continue];
        e.done = true;
        e.pos = serif.pos +| (e.opos -| serif.opos);
    }
    for (edges, 0..) |*e, i| {
        if (e.done) continue;
        const below = hint_segments.nearestDone(edges, i, .previous);
        const above = hint_segments.nearestDone(edges, i, .next);
        if (below != null and above != null) {
            const lo = edges[below.?];
            const hi = edges[above.?];
            e.pos = if (hi.fpos == lo.fpos)
                lo.pos
            else
                lo.pos +| hint_outline.scaled(e.fpos - lo.fpos, hi.pos -| lo.pos, hi.fpos - lo.fpos);
        } else {
            const near = edges[below orelse above orelse continue];
            e.pos = near.pos +| (e.opos -| near.opos);
        }
    }
}
