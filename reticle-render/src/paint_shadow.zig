const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const box_shadow = @import("box_shadow.zig");
const clip_state_mod = @import("clip_state.zig");
const framebuffer = @import("framebuffer.zig");
const box_sdf = @import("box_sdf.zig");
const page = @import("page.zig");
const pixel_ops = @import("pixel_ops.zig");
const border_style = @import("border_style.zig");
const paint_fill = @import("paint_fill.zig");
const shadow_mask = @import("shadow_mask.zig");
const Mask = @import("folded_mask.zig").Mask;
const Outline = @import("shape_mask.zig").Outline;

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const RasterError = framebuffer.RasterError;
const IntClip = clip_state_mod.IntClip;
const roundedRectSdf = box_sdf.roundedRectSdf;
const TransformEntry = clip_state_mod.TransformEntry;
const drawRoundedRect = paint_fill.drawRoundedRect;

/// Larger spreads are cut to this, so that the size of the shadow stays finite.
const max_spread = 1e18;

/// Farther moves of what casts an inset shadow are cut to this. All that can be seen is nearer, and
/// with larger numbers the near side would be rounded away.
const max_reach = 1e6;

/// `opaque_box` tells that the box will hide what is painted below it. The
/// shadow then reaches a pixel under it, so that nothing shines through where
/// both are only partly covered.
pub fn drawOuterBoxShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    sh: box_shadow.BoxShadow,
    opaque_box: bool,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;
    const spread = @min(sh.spread_radius, max_spread);
    const shadow_rect = moved(grown(rect, spread), sh);
    if (!isFinite(shadow_rect) or shadow_rect.w <= 0.0 or shadow_rect.h <= 0.0) return;
    const shadow_radii = radii.outsetFor(rect.w, rect.h, spread);

    var mask = try shadow_mask.ofBox(allocator, shadow_rect, shadow_radii, sh.blur_radius / 2.0, clip_state.bounds()) orelse return;
    defer mask.deinit(allocator);
    const hidden = if (opaque_box) grown(rect, -1) else rect;
    if (hidden.w <= 0.0 or hidden.h <= 0.0) return paintMask(target, &mask, sh.color, opacity, clip_state, null, .outside);
    const hidden_radii = if (opaque_box) radii.insetEdges(1, 1, 1, 1, hidden.w, hidden.h) else radii;
    var hole: Outline = try .init(allocator, hidden, hidden_radii, mask.visible.y0, mask.visible.y1);
    defer hole.deinit(allocator);
    paintMask(target, &mask, sh.color, opacity, clip_state, &hole, .outside);
}

fn isFinite(r: layout_mod.Rect) bool {
    return std.math.isFinite(r.x) and std.math.isFinite(r.y) and std.math.isFinite(r.w) and std.math.isFinite(r.h);
}

fn grown(r: layout_mod.Rect, by: f32) layout_mod.Rect {
    return .{ .x = r.x - by, .y = r.y - by, .w = r.w + 2.0 * by, .h = r.h + 2.0 * by };
}

fn moved(r: layout_mod.Rect, sh: box_shadow.BoxShadow) layout_mod.Rect {
    return .{ .x = r.x + sh.offset_x, .y = r.y + sh.offset_y, .w = r.w, .h = r.h };
}

fn paintMask(
    target: RenderTarget,
    mask: *const Mask,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    shape: ?*const Outline,
    side: enum { inside, outside },
) void {
    const src = pixel_ops.premultiplyScaled(color, opacity);
    if (src[3] == 0) return;
    const area = mask.visible;
    var storage: [page.max_viewport_dim]u8 = undefined;
    var y = area.y0;
    while (y < area.y1) : (y += 1) {
        const span = target.span(y, area.x0, area.x1) orelse continue;
        const clip = storage[0..span.len()];
        @memset(clip, 255);
        clip_state.applyRow(y, span.x0, clip);
        const row = if (shape) |s| s.row(y) else null;
        var i: usize = 0;
        while (i < clip.len) : (i += 1) {
            const c = clip[i];
            if (c == 0) continue;
            const x = span.x0 + @as(i32, @intCast(i));
            if (side == .outside) if (row) |r| if (x >= r.fullStart() and x < r.full_end) {
                i += @intCast(r.full_end - x - 1);
                continue;
            };
            const covered: u8 = if (shape) |s| s.at(row, x, y) else 0;
            const allowed = pixel_ops.mulDiv255(c, if (side == .inside) covered else 255 - covered);
            const pixel = mask.at(x, y);
            const alpha = pixel_ops.mulDiv255(pixel.alpha, allowed);
            if (alpha == 0) continue;
            span.store(i, if (pixel.repeated)
                pixel_ops.overCovered(src, span.load(i), alpha)
            else
                pixel_ops.overText(src, span.load(i), alpha));
        }
    }
}

pub fn drawOuterBoxShadowTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    sh: box_shadow.BoxShadow,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;
    const spread = @min(sh.spread_radius, max_spread);
    const shadow_rect = moved(grown(rect, spread), sh);
    if (!isFinite(shadow_rect) or shadow_rect.w <= 0.0 or shadow_rect.h <= 0.0) return;
    const shadow_radii = radii.outsetFor(rect.w, rect.h, spread);
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(shadow_rect)).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const s_cov = std.math.clamp(0.5 - roundedRectSdf(pt.x, pt.y, shadow_rect, shadow_radii) * xf.aa_scale, 0.0, 1.0);
            if (s_cov <= 0.0) continue;
            const b_cov = std.math.clamp(0.5 - roundedRectSdf(pt.x, pt.y, rect, radii) * xf.aa_scale, 0.0, 1.0);
            var cov = s_cov * (1.0 - b_cov);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), sh.color, cov * opacity);
        }
    }
}

pub fn drawInsetBoxShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    bw: border_style.BorderWidths,
    sh: box_shadow.BoxShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;

    const pad_rect: layout_mod.Rect = .{
        .x = rect.x + bw.left,
        .y = rect.y + bw.top,
        .w = rect.w - bw.left - bw.right,
        .h = rect.h - bw.top - bw.bottom,
    };
    if (pad_rect.w <= 0.0 or pad_rect.h <= 0.0) return;
    const pad_radii = radii.insetEdges(bw.top, bw.right, bw.bottom, bw.left, pad_rect.w, pad_rect.h);

    const hole = moved(grown(pad_rect, -sh.spread_radius), sh);
    if (hole.w <= 0.0 or hole.h <= 0.0) {
        drawRoundedRect(target, pad_rect, pad_radii, sh.color, opacity, clip_state);
        return;
    }
    // The shape that casts the shadow ends outside of the box, near enough to
    // be seen in a wide blur.
    const reach = grown(pad_rect, sh.blur_radius + @max(0.0, -sh.spread_radius));
    const there: layout_mod.Rect = .{
        .x = reach.x + std.math.clamp(sh.offset_x, -max_reach, max_reach),
        .y = reach.y + std.math.clamp(sh.offset_y, -max_reach, max_reach),
        .w = reach.w,
        .h = reach.h,
    };
    const x = @min(reach.x, there.x);
    const y = @min(reach.y, there.y);
    const outer: layout_mod.Rect = .{
        .x = x,
        .y = y,
        .w = @max(reach.x, there.x) + reach.w - x,
        .h = @max(reach.y, there.y) + reach.h - y,
    };
    if (!isFinite(hole) or !isFinite(outer)) return;
    const picture = IntClip.fromRect(pad_rect).intersect(target.area());
    const hole_radii = pad_radii.outsetFor(pad_rect.w, pad_rect.h, -sh.spread_radius);
    var mask = try shadow_mask.around(allocator, outer, hole, hole_radii, sh.blur_radius / 2.0, picture, clip_state.bounds()) orelse return;
    defer mask.deinit(allocator);
    var shape: Outline = try .init(allocator, pad_rect, pad_radii, mask.visible.y0, mask.visible.y1);
    defer shape.deinit(allocator);
    paintMask(target, &mask, sh.color, opacity, clip_state, &shape, .inside);
}
