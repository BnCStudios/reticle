//! Coverage of rounded rectangles, row by row, as Skia's analytic
//! antialiasing computes it.
//!
//! Derived from Skia (SkScan_AAAPath.cpp), Copyright 2016 The Android Open
//! Source Project; see LICENSE.skia beside this package's sources.

const std = @import("std");
const layout_mod = @import("layout");
const corner_radii = @import("corner_radii.zig");
const font = @import("font");

const Rect = layout_mod.Rect;
const Radii = corner_radii.ResolvedCornerRadii;
const aa_edge = font.aa_edge;
const Edge = aa_edge.Edge;

/// The covered part of one pixel row.
pub const Row = font.aa_convex.Row;

pub const Mode = enum {
    /// What Skia uses for a shape: `mask` if it is small, else `runs`.
    auto,
    runs,
    mask,
};

pub fn usesMask(rect: Rect) bool {
    const w = @ceil(rect.x + rect.w) - @floor(rect.x);
    const h = @ceil(rect.y + rect.h) - @floor(rect.y);
    return w <= 32 and @ceil(w / 4.0) * 4.0 * h <= 1024;
}

/// Whether `fill` can represent the shape at all.
pub fn supports(rect: Rect) bool {
    return rect.w > 0 and rect.h > 0 and rect.w < aa_edge.max_coordinate / 2 and rect.h < aa_edge.max_coordinate / 2 and
        std.math.isFinite(rect.x) and std.math.isFinite(rect.y) and @abs(rect.x) < 1e6 and @abs(rect.y) < 1e6;
}

/// Calls `sink.row(Row)` for every row with coverage, from top to bottom.
/// A row's slices are only valid during the call. Requires `supports(rect)`.
pub fn fill(rect: Rect, radii: Radii, mode: Mode, sink: anytype) void {
    std.debug.assert(supports(rect));
    // Whole pixels that move the shape into the range of the fixed-point math.
    const shift_x = originShift(rect.x, rect.w);
    const shift_y = originShift(rect.y, rect.h);
    const r: Rect = .{ .x = rect.x - shift_x, .y = rect.y - shift_y, .w = rect.w, .h = rect.h };

    var storage: [max_edges + 1]Edge = undefined;
    const edges = buildEdges(r, radii, &storage);
    var shifted: Shifted(@TypeOf(sink)) = .{
        .sink = sink,
        .x = @intFromFloat(shift_x),
        .y = @intFromFloat(shift_y),
    };
    font.aa_convex.walk(&shifted, edges, .{
        .left = @intFromFloat(@floor(r.x)),
        .right = @intFromFloat(@ceil(r.x + r.w)),
        .bottom = @intFromFloat(@ceil(r.y + r.h)),
    }, switch (mode) {
        .auto => usesMask(rect),
        .runs => false,
        .mask => true,
    });
}

fn Shifted(comptime Sink: type) type {
    return struct {
        sink: Sink,
        x: i32,
        y: i32,

        pub fn row(self: *@This(), r: Row) void {
            var moved = r;
            moved.y += self.y;
            moved.x0 += self.x;
            moved.full_end += self.x;
            for (&moved.pairs) |*p| if (p.*) |x| {
                p.* = x + self.x;
            };
            self.sink.row(moved);
        }
    };
}

fn originShift(start: f32, size: f32) f32 {
    return if (start >= 0 and start + size < aa_edge.max_coordinate / 2) 0 else @floor(start);
}

/// Four corners and two sides; horizontal lines have no edge.
const max_edges = 4 * aa_edge.Conic.max_quads + 2;

/// Sorted, with a sentinel at the end.
fn buildEdges(r: Rect, radii: Radii, storage: *[max_edges + 1]Edge) []Edge {
    const x0 = r.x;
    const y0 = r.y;
    const x1 = r.x + r.w;
    const y1 = r.y + r.h;
    var len: usize = 0;
    var corners = [4][3]aa_edge.Point{
        .{ .{ .x = x0, .y = y0 + radii.tl_y }, .{ .x = x0, .y = y0 }, .{ .x = x0 + radii.tl_x, .y = y0 } },
        .{ .{ .x = x1 - radii.tr_x, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y0 + radii.tr_y } },
        .{ .{ .x = x1, .y = y1 - radii.br_y }, .{ .x = x1, .y = y1 }, .{ .x = x1 - radii.br_x, .y = y1 } },
        .{ .{ .x = x0 + radii.bl_x, .y = y1 }, .{ .x = x0, .y = y1 }, .{ .x = x0, .y = y1 - radii.bl_y } },
    };
    for (&corners) |*corner| {
        const p = corner.*;
        if (p[0].y == p[2].y or p[0].x == p[2].x) {
            // Too small in one direction to be seen. The sides then reach into the corner.
            corner.* = @splat(p[1]);
            continue;
        }
        var quads: [aa_edge.Conic.max_quads][3]aa_edge.Point = undefined;
        const conic: aa_edge.Conic = .{ .p = p, .weight = std.math.sqrt1_2 };
        for (conic.quads(&quads)) |q| {
            storage[len] = Edge.quad(q) orelse continue;
            len += 1;
        }
    }
    for ([2][2]aa_edge.Point{ .{ corners[0][0], corners[3][2] }, .{ corners[1][2], corners[2][0] } }) |side| {
        storage[len] = Edge.line(side[0], side[1]) orelse continue;
        len += 1;
    }
    std.mem.sortUnstable(Edge, storage[0..len], {}, Edge.before);
    storage[len] = .tail;
    return storage[0 .. len + 1];
}
