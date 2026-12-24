const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const linear_gradient = @import("linear_gradient.zig");
const clip_state_mod = @import("clip_state.zig");
const gradient_stops = @import("gradient_stops.zig");
const box_sdf = @import("box_sdf.zig");
const radial_gradient = @import("radial_gradient.zig");
const paint_fill = @import("paint_fill.zig");

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const IntClip = clip_state_mod.IntClip;
const roundedRectSdf = box_sdf.roundedRectSdf;
const TransformEntry = clip_state_mod.TransformEntry;
const rectSdf = box_sdf.rectSdf;
const drawRoundedRect = paint_fill.drawRoundedRect;
const drawRoundedRectTransformed = paint_fill.drawRoundedRectTransformed;

pub fn drawLinearGradient(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const linear_gradient.LinearGradient,
    opacity: f32,
    clip_state: ClipState,
) void {
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const axis = grad.direction.resolveAxis(rect.w, rect.h);
    if (axis.length <= 1e-6) return;

    var resolved_buf: [gradient_stops.max_stops]gradient_stops.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(axis.length, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    const cx = rect.x + rect.w * 0.5;
    const cy = rect.y + rect.h * 0.5;
    const inv_len = 1.0 / axis.length;
    const half_len = axis.length * 0.5;
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const dy_term = (py - cy) * axis.dy + half_len;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            var cov: f32 = 1.0;
            if (has_radii) {
                const d = roundedRectSdf(px, py, rect, radii);
                cov = std.math.clamp(0.5 - d, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            const t = ((px - cx) * axis.dx + dy_term) * inv_len;
            const col = linear_gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

pub fn drawLinearGradientTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const linear_gradient.LinearGradient,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const axis = grad.direction.resolveAxis(rect.w, rect.h);
    if (axis.length <= 1e-6) return;

    var resolved_buf: [gradient_stops.max_stops]gradient_stops.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(axis.length, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    const cx = rect.x + rect.w * 0.5;
    const cy = rect.y + rect.h * 0.5;
    const inv_len = 1.0 / axis.length;
    const half_len = axis.length * 0.5;
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
            var cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            const t = ((pt.x - cx) * axis.dx + (pt.y - cy) * axis.dy + half_len) * inv_len;
            const col = linear_gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

pub fn drawRadialGradient(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const radial_gradient.RadialGradient,
    opacity: f32,
    clip_state: ClipState,
) void {
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const geom = grad.resolveGeometry(rect.w, rect.h);
    const ray_len = @max(geom.rx, geom.ry);

    var resolved_buf: [gradient_stops.max_stops]gradient_stops.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(ray_len, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    // Degenerate zero-radius radial gradient renders as last stop color per CSS Images 3 §3.3.3.
    if (geom.rx <= 1e-6 or geom.ry <= 1e-6) {
        const last_col = stops[stop_len - 1].color;
        if (last_col.a > 0) {
            drawRoundedRect(target, rect, radii, last_col, opacity, clip_state);
        }
        return;
    }

    const cx = rect.x + geom.cx;
    const cy = rect.y + geom.cy;
    const inv_rx = 1.0 / geom.rx;
    const inv_ry = 1.0 / geom.ry;
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const ny = (py - cy) * inv_ry;
        const ny2 = ny * ny;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            var cov: f32 = 1.0;
            if (has_radii) {
                const d = roundedRectSdf(px, py, rect, radii);
                cov = std.math.clamp(0.5 - d, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            const nx = (px - cx) * inv_rx;
            const t = @sqrt(nx * nx + ny2);
            const col = linear_gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

pub fn drawRadialGradientTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    grad: *const radial_gradient.RadialGradient,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const geom = grad.resolveGeometry(rect.w, rect.h);
    const ray_len = @max(geom.rx, geom.ry);

    var resolved_buf: [gradient_stops.max_stops]gradient_stops.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(ray_len, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    if (geom.rx <= 1e-6 or geom.ry <= 1e-6) {
        const last_col = stops[stop_len - 1].color;
        if (last_col.a > 0) {
            drawRoundedRectTransformed(target, rect, radii, last_col, opacity, clip_state, xf);
        }
        return;
    }

    const cx = rect.x + geom.cx;
    const cy = rect.y + geom.cy;
    const inv_rx = 1.0 / geom.rx;
    const inv_ry = 1.0 / geom.ry;
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
            var cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            const nx = (pt.x - cx) * inv_rx;
            const ny = (pt.y - cy) * inv_ry;
            const t = @sqrt(nx * nx + ny * ny);
            const col = linear_gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}
