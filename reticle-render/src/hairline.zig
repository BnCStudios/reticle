//! The outline of a rounded box, one pixel wide, as Skia draws hairlines: each
//! line covers two pixels across, and the pieces are blended one by one, so
//! that pixels where they meet get darker.
//!
//! Derived from Skia (SkScan_Antihair.cpp, SkScan_Hairline.cpp), Copyright 2011
//! The Android Open Source Project; see LICENSE.skia beside this package's sources.

const std = @import("std");
const layout_mod = @import("layout");
const font = @import("font");
const corner_radii = @import("corner_radii.zig");
const clip_state_mod = @import("clip_state.zig");
const layers = @import("layers.zig");
const pixel_ops = @import("pixel_ops.zig");

const Rect = layout_mod.Rect;
const Radii = corner_radii.ResolvedCornerRadii;
const Point = font.aa_edge.Point;
const Conic = font.aa_edge.Conic;

/// 1/64 pixels.
const Dot6 = i32;
/// 16.16 fixed point.
const Fixed = i32;
const half: Fixed = 1 << 15;
/// Longer lines are halved, which keeps the slopes in range.
const max_line: Dot6 = 511 * 64;

pub fn supports(rect: Rect) bool {
    inline for (.{ rect.x, rect.y, rect.x + rect.w, rect.y + rect.h }) |v| {
        if (!std.math.isFinite(v) or @abs(v) > 32000) return false;
    }
    return rect.w >= 1 and rect.h >= 1;
}

/// Draws the line in the middle of a border that is one pixel wide along the
/// inside of `outer`. Requires `supports(outer)`.
pub fn strokeInside(target: layers.RenderTarget, outer: Rect, outer_radii: Radii, src: pixel_ops.Rgba, clip: clip_state_mod.ClipState) void {
    const rect: Rect = .{ .x = outer.x + 0.5, .y = outer.y + 0.5, .w = outer.w - 1, .h = outer.h - 1 };
    const r = outer_radii.insetEdges(0.5, 0.5, 0.5, 0.5, rect.w, rect.h);
    const pen: Pen = .{ .target = target, .src = src, .clip = clip, .bounds = clip.bounds() };
    const x0 = rect.x;
    const y0 = rect.y;
    const x1 = rect.x + rect.w;
    const y1 = rect.y + rect.h;
    const corners = [4][3]Point{
        .{ .{ .x = x0, .y = y0 + r.tl_y }, .{ .x = x0, .y = y0 }, .{ .x = x0 + r.tl_x, .y = y0 } },
        .{ .{ .x = x1 - r.tr_x, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y0 + r.tr_y } },
        .{ .{ .x = x1, .y = y1 - r.br_y }, .{ .x = x1, .y = y1 }, .{ .x = x1 - r.br_x, .y = y1 } },
        .{ .{ .x = x0 + r.bl_x, .y = y1 }, .{ .x = x0, .y = y1 }, .{ .x = x0, .y = y1 - r.bl_y } },
    };
    var at = corners[3][2];
    for (corners) |corner| {
        pen.line(at, corner[0]);
        var storage: [Conic.max_quads][3]Point = undefined;
        for ((Conic{ .p = corner, .weight = std.math.sqrt1_2 }).quads(&storage)) |q| pen.quad(q);
        at = corner[2];
    }
}

const Pen = struct {
    target: layers.RenderTarget,
    src: pixel_ops.Rgba,
    clip: clip_state_mod.ClipState,
    bounds: clip_state_mod.IntClip,

    fn quad(self: Pen, p: [3]Point) void {
        const lines = @as(u32, 1) << subdivisions(p);
        const step = 1.0 / @as(f32, @floatFromInt(lines));
        const a: Point = .{ .x = p[2].x - 2.0 * p[1].x + p[0].x, .y = p[2].y - 2.0 * p[1].y + p[0].y };
        const b: Point = .{ .x = 2.0 * (p[1].x - p[0].x), .y = 2.0 * (p[1].y - p[0].y) };
        var from = p[0];
        var t: f32 = 0;
        for (1..lines) |_| {
            t += step;
            const to: Point = .{ .x = (a.x * t + b.x) * t + p[0].x, .y = (a.y * t + b.y) * t + p[0].y };
            self.line(from, to);
            from = to;
        }
        self.line(from, p[2]);
    }

    /// log2 of the number of lines that stay within a pixel of the curve.
    fn subdivisions(p: [3]Point) u5 {
        const dx: u32 = @intFromFloat(@ceil(@abs((p[0].x + p[2].x) / 2.0 - p[1].x)));
        const dy: u32 = @intFromFloat(@ceil(@abs((p[0].y + p[2].y) / 2.0 - p[1].y)));
        const distance = @max(dx, dy) + (@min(dx, dy) >> 1);
        return @intCast(@min(5, (33 - @as(u32, @clz(distance))) >> 1));
    }

    fn line(self: Pen, p0: Point, p1: Point) void {
        self.dotLine(toDot6(p0.x), toDot6(p0.y), toDot6(p1.x), toDot6(p1.y));
    }

    fn dotLine(self: Pen, x0: Dot6, y0: Dot6, x1: Dot6, y1: Dot6) void {
        if (@abs(x1 - x0) > max_line or @abs(y1 - y0) > max_line) {
            const x = (x0 >> 1) + (x1 >> 1);
            const y = (y0 >> 1) + (y1 >> 1);
            self.dotLine(x0, y0, x, y);
            self.dotLine(x, y, x1, y1);
        } else if (@abs(x1 - x0) > @abs(y1 - y0)) {
            if (x0 > x1) self.along(.x, x1, y1, x0, y0) else self.along(.x, x0, y0, x1, y1);
        } else {
            if (y0 > y1) self.along(.y, y1, x1, y0, x0) else self.along(.y, y0, x0, y1, x1);
        }
    }

    /// One pixel after the other along `axis`, from `from` to `to`; `a` and `b`
    /// are the places across it.
    fn along(self: Pen, comptime axis: enum { x, y }, from: Dot6, a: Dot6, to: Dot6, b: Dot6) void {
        if (from == to) return;
        const start = from >> 6;
        const stop = (to + 63) >> 6;
        const slope: Fixed = if (a == b) 0 else @divTrunc((b - a) << 16, to - from);
        var across = (a << 10) + (if (slope == 0) 0 else (slope * (32 - (from & 63)) + 32) >> 6);
        const first = if (stop - start == 1) to - from else 64 - (from & 63);
        const last = if (stop - start == 1) 0 else to & 63;
        const lo, const hi = if (axis == .x) .{ self.bounds.x0, self.bounds.x1 } else .{ self.bounds.y0, self.bounds.y1 };
        var i = start;
        while (i < stop) : (i += 1) {
            defer across +%= slope;
            if (i < lo or i >= hi) continue;
            const part: Dot6 = if (i == start) first else if (i == stop - 1 and last > 0) last else 64;
            const place = across + half;
            const far: u8 = @intCast((place >> 8) & 0xff);
            const near = 255 - far;
            const pixel = place >> 16;
            const near_cover: u8 = @intCast((@as(Dot6, near) * part) >> 6);
            const far_cover: u8 = @intCast((@as(Dot6, far) * part) >> 6);
            const how: Blend = if (a == b or self.isCut(axis == .x, from, a, to, b, across, slope * (stop - start - 1))) .run else .pair;
            if (axis == .x) {
                self.blend(i, pixel - 1, near_cover, how);
                self.blend(i, pixel, far_cover, how);
            } else {
                self.blend(pixel - 1, i, near_cover, how);
                self.blend(pixel, i, far_cover, how);
            }
        }
    }

    /// Whether the line leaves the picture or a round clip cuts it. Its pixels are then blended one by one.
    fn isCut(self: Pen, is_flat: bool, from: Dot6, a: Dot6, to: Dot6, b: Dot6, across: Fixed, rise: Fixed) bool {
        if (self.clip.has_complex) return true;
        const all = self.clip.picture;
        const along_lo, const along_hi, const lo, const hi = if (is_flat) .{ all.x0, all.x1, all.y0, all.y1 } else .{ all.y0, all.y1, all.x0, all.x1 };
        if ((from >> 6) > along_lo and ((to + 63) >> 6) < along_hi and
            (@min(a, b) >> 6) > lo and ((@max(a, b) + 63) >> 6) < hi) return false;
        const end = across +| rise;
        return ((@min(across, end) -| half) >> 16) - 1 < lo or ((@max(across, end) +| half +| 0xffff) >> 16) + 1 > hi;
    }

    const Blend = enum { run, pair };

    fn blend(self: Pen, x: i32, y: i32, coverage: u8, how: Blend) void {
        const b = self.bounds;
        if (coverage == 0 or x < b.x0 or x >= b.x1 or y < b.y0 or y >= b.y1) return;
        const span = self.target.span(y, x, x + 1) orelse return;
        var cov = coverage;
        self.clip.applyRow(y, x, (&cov)[0..1]);
        if (cov == 0) return;
        span.store(0, switch (how) {
            .run => pixel_ops.overCovered(self.src, span.load(0), cov),
            .pair => pixel_ops.overPair(self.src, span.load(0), cov),
        });
    }
};

fn toDot6(v: f32) Dot6 {
    return @intFromFloat(v * 64.0);
}
