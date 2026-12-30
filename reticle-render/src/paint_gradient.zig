//! Background gradients.

const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const background_image = @import("background_image.zig");
const gradient = @import("gradient.zig");
const gradient_stops = @import("gradient_stops.zig");
const gradient_shader = @import("gradient_shader.zig");
const clip_state_mod = @import("clip_state.zig");
const box_sdf = @import("box_sdf.zig");
const paint_fill = @import("paint_fill.zig");
const pixel_ops = @import("pixel_ops.zig");

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const IntClip = clip_state_mod.IntClip;
const TransformEntry = clip_state_mod.TransformEntry;
const Shader = gradient_shader.Shader;

/// What to fill the box with; null when nothing is visible.
const Paint = union(enum) {
    shader: Shader,
    /// A radial gradient without a radius shows its last colour (CSS Images 3, section 3.3.3).
    color: layout_mod.Color,

    fn init(grad: *const gradient.BackgroundGradient, rect: layout_mod.Rect, opacity: f32) ?Paint {
        if (rect.w <= 0.0 or rect.h <= 0.0) return null;
        var resolved: [gradient_stops.max_stops]gradient_stops.ResolvedStop = undefined;
        switch (grad.*) {
            .linear => |*g| {
                const axis = g.direction.resolveAxis(rect.w, rect.h);
                if (g.stop_count < 2 or axis.length <= 1e-6) return null;
                const n = g.resolveStops(axis.length, &resolved);
                if (n < 2) return null;
                const cx = rect.x + rect.w * 0.5;
                const cy = rect.y + rect.h * 0.5;
                const ax = axis.dx / axis.length;
                const ay = axis.dy / axis.length;
                return .{ .shader = .init(.{
                    .ax = ax,
                    .ay = ay,
                    .base = .{ 0.5 - (cx * ax + cy * ay), 0 },
                    .radial = false,
                }, g.repeating, resolved[0..n], opacity) };
            },
            .radial => |*g| {
                const geom = g.resolveGeometry(rect.w, rect.h);
                if (g.stop_count < 2) return null;
                const n = g.resolveStops(@max(geom.rx, geom.ry), &resolved);
                if (n < 2) return null;
                if (geom.rx <= 1e-6 or geom.ry <= 1e-6) return .{ .color = resolved[n - 1].color };
                const ax = 1.0 / geom.rx;
                const ay = 1.0 / geom.ry;
                return .{ .shader = .init(.{
                    .ax = ax,
                    .ay = ay,
                    .base = .{ -(rect.x + geom.cx) * ax, -(rect.y + geom.cy) * ay },
                    .radial = true,
                }, g.repeating, resolved[0..n], opacity) };
            },
        }
    }
};

/// Fills `rect` with a gradient that is as large as `across`.
pub fn drawGradient(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const gradient.BackgroundGradient,
    across: layout_mod.Rect,
    opacity: f32,
    clip_state: ClipState,
) void {
    if (IntClip.fromRect(rect).intersect(clip_state.bounds()).isEmpty()) return;
    const paint = Paint.init(grad, across, opacity) orelse return;
    paint_fill.fillShape(target, rect, radii, switch (paint) {
        .shader => |*s| .{ .gradient = s },
        .color => |c| .{ .solid = pixel_ops.premultiplyScaled(c, opacity) },
    }, clip_state);
}

/// More copies of a picture than this are painted as a single large one.
const max_tiles = 1 << 16;

/// The same for the rows that the copies at the edges of a box with round corners go through.
const max_rounded_rows = 1 << 20;

/// Fills `rect` with copies of a gradient that `spec` lays out in `area`.
pub fn drawTiledGradient(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const gradient.BackgroundGradient,
    area: layout_mod.Rect,
    spec: *const background_image.BackgroundImageSpec,
    opacity: f32,
    clip_state: ClipState,
) void {
    const size = if (spec.size == .explicit) spec.size.explicit else return drawGradient(target, rect, radii, grad, area, opacity, clip_state);
    const w = sideOf(size.w, area.w) orelse return;
    const h = sideOf(size.h, area.h) orelse return;
    const offset = spec.position.resolve(area.w, area.h, w, h);
    const seen = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (seen.isEmpty()) return;
    const across = range(area.x + offset.x, w, seen.x0, seen.x1, spec.repeat == .repeat or spec.repeat == .repeat_x);
    const down = range(area.y + offset.y, h, seen.y0, seen.y1, spec.repeat == .repeat or spec.repeat == .repeat_y);
    if (across.count * down.count > max_tiles) return drawGradient(target, rect, radii, grad, area, opacity, clip_state);
    const tiles: Tiles = .{ .x = across.start, .y = down.start, .w = w, .h = h };
    if (!radii.isZero()) {
        // Each copy that a corner can reach goes through all rows of the box.
        var rows: f32 = 0;
        for (0..down.count) |i| for (0..across.count) |j| {
            if (!isAwayFromCorners(tiles.at(i, j), rect, radii)) rows += rect.h;
        };
        if (rows > max_rounded_rows) return drawGradient(target, rect, radii, grad, area, opacity, clip_state);
    }
    for (0..down.count) |i| for (0..across.count) |j| {
        const tile = tiles.at(i, j);
        var inside = clip_state;
        inside.part = clip_state.part.intersect(.rounded(tile));
        drawGradient(target, rect, if (isAwayFromCorners(tile, rect, radii)) .{} else radii, grad, tile, opacity, inside);
    };
}

const Tiles = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,

    fn at(self: Tiles, row: usize, column: usize) layout_mod.Rect {
        return .{ .x = self.x + self.w * @as(f32, @floatFromInt(column)), .y = self.y + self.h * @as(f32, @floatFromInt(row)), .w = self.w, .h = self.h };
    }
};

/// Whether `part` lies inside of `rect`, and below, above or between its corners.
fn isAwayFromCorners(part: layout_mod.Rect, rect: layout_mod.Rect, radii: corner_radii.ResolvedCornerRadii) bool {
    if (part.x < rect.x + 1 or part.y < rect.y + 1 or part.right() > rect.right() - 1 or part.bottom() > rect.bottom() - 1) return false;
    const r = @max(radii.tl_x, radii.tl_y, radii.tr_x, radii.tr_y, radii.br_x, radii.br_y, radii.bl_x, radii.bl_y);
    return part.x >= rect.x + r and part.right() <= rect.right() - r or part.y >= rect.y + r and part.bottom() <= rect.bottom() - r;
}

/// One side of a gradient, which has no size of its own. Null if nothing can be seen.
fn sideOf(length: layout_mod.Length, area: f32) ?f32 {
    const side = length.resolve(area) orelse area;
    return if (std.math.isFinite(side) and side > 1e-4) side else null;
}

/// The copies along an axis that can be seen between two pixels.
fn range(first: f32, side: f32, from: i32, to: i32, repeats: bool) struct { start: f32, count: usize } {
    if (!std.math.isFinite(first)) return .{ .start = 0, .count = 0 };
    if (!repeats) return .{ .start = first, .count = 1 };
    const start = first + side * @floor((@as(f32, @floatFromInt(from)) - first) / side);
    if (!std.math.isFinite(start)) return .{ .start = 0, .count = 0 };
    const count = @ceil((@as(f32, @floatFromInt(to)) - start) / side);
    return .{ .start = start, .count = @intFromFloat(std.math.clamp(count, 0, max_tiles + 1)) };
}

pub fn drawGradientTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const gradient.BackgroundGradient,
    across: layout_mod.Rect,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;
    const paint = Paint.init(grad, across, opacity) orelse return;
    const shader = switch (paint) {
        .shader => |*s| s,
        .color => |c| return paint_fill.drawRoundedRectTransformed(target, rect, radii, c, opacity, clip_state, xf),
    };
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const span = target.span(y, bounds.x0, bounds.x1) orelse continue;
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        for (0..span.len()) |i| {
            const x = span.x0 + @as(i32, @intCast(i));
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const d = if (has_radii) box_sdf.roundedRectSdf(pt.x, pt.y, rect, radii) else box_sdf.rectSdf(pt.x, pt.y, rect);
            var cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) cov *= clip_state.coverageAt(px, py);
            const c = pixel_ops.unitToByte(cov);
            if (c == 0 or shader.clearPoint(pt.x, pt.y)) continue;
            span.store(i, shader.overPoint(span.load(i), x, y, pt.x, pt.y, c));
        }
    }
}
