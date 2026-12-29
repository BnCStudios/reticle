//! Background gradients.

const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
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
