const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const clip_state_mod = @import("clip_state.zig");
const corner_radii = @import("corner_radii.zig");
const box_sdf = @import("box_sdf.zig");

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const IntClip = clip_state_mod.IntClip;
const TransformEntry = clip_state_mod.TransformEntry;
const roundedRectSdf = box_sdf.roundedRectSdf;
const rectSdf = box_sdf.rectSdf;

pub fn drawFillRect(
    target: RenderTarget,
    rect: layout_mod.Rect,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    if (!clip_state.has_complex) {
        var y = bounds.y0;
        while (y < bounds.y1) : (y += 1) {
            var x = bounds.x0;
            while (x < bounds.x1) : (x += 1) {
                target.blendPixel(@intCast(x), @intCast(y), color, opacity);
            }
        }
        return;
    }

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const ccov = clip_state.coverageAt(px, py);
            if (ccov > 0.0) {
                target.blendPixel(@intCast(x), @intCast(y), color, opacity * ccov);
            }
        }
    }
}

pub fn drawFillRectAny(
    target: RenderTarget,
    rect: layout_mod.Rect,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    if (xf.is_identity) {
        drawFillRect(target, rect, color, opacity, clip_state);
    } else {
        drawRoundedRectTransformed(target, rect, .{}, color, opacity, clip_state, xf);
    }
}

pub fn drawRoundedRect(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    if (radii.isZero()) {
        drawFillRect(target, rect, color, opacity, clip_state);
        return;
    }
    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const d = roundedRectSdf(px, py, rect, radii);
            var cov = std.math.clamp(0.5 - d, 0.0, 1.0);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), color, cov * opacity);
        }
    }
}

pub fn drawRoundedRectTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (rect.w <= 0.0 or rect.h <= 0.0) return;
    const aabb = xf.mat.transformRectBounds(rect);
    const bounds = IntClip.fromRect(aabb).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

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
            target.blendPixel(@intCast(x), @intCast(y), color, cov * opacity);
        }
    }
}
