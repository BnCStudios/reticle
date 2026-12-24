const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const corner_radii = @import("corner_radii.zig");
const box_shadow = @import("box_shadow.zig");
const clip_state_mod = @import("clip_state.zig");
const framebuffer = @import("framebuffer.zig");
const box_sdf = @import("box_sdf.zig");
const page = @import("page.zig");
const border_style = @import("border_style.zig");
const paint_fill = @import("paint_fill.zig");

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const RasterError = framebuffer.RasterError;
const IntClip = clip_state_mod.IntClip;
const roundedRectSdf = box_sdf.roundedRectSdf;
const clampByte = framebuffer.clampByte;
const TransformEntry = clip_state_mod.TransformEntry;
const drawRoundedRect = paint_fill.drawRoundedRect;

pub fn drawOuterBoxShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    sh: box_shadow.BoxShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;

    const sw = rect.w + 2.0 * sh.spread_radius;
    const sh_h = rect.h + 2.0 * sh.spread_radius;
    if (sw <= 0.0 or sh_h <= 0.0) return;

    const shadow_rect: layout_mod.Rect = .{
        .x = rect.x + sh.offset_x - sh.spread_radius,
        .y = rect.y + sh.offset_y - sh.spread_radius,
        .w = sw,
        .h = sh_h,
    };
    const shadow_radii = radii.adjustForSpread(sh.spread_radius, shadow_rect.w, shadow_rect.h);
    const clip = clip_state.bounds();

    if (sh.blur_radius <= 0.0) {
        const bounds = IntClip.fromRect(shadow_rect).intersect(clip);
        if (bounds.isEmpty()) return;
        var y = bounds.y0;
        while (y < bounds.y1) : (y += 1) {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var x = bounds.x0;
            while (x < bounds.x1) : (x += 1) {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const s_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, shadow_rect, shadow_radii), 0.0, 1.0);
                if (s_cov <= 0.0) continue;
                const b_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, rect, radii), 0.0, 1.0);
                var cov = s_cov * (1.0 - b_cov);
                if (cov <= 0.0) continue;
                if (clip_state.has_complex) {
                    cov *= clip_state.coverageAt(px, py);
                    if (cov <= 0.0) continue;
                }
                target.blendPixel(@intCast(x), @intCast(y), sh.color, cov * opacity);
            }
        }
        return;
    }

    const blur_pad: i32 = @as(i32, @intFromFloat(@ceil(sh.blur_radius * 1.5))) + 1;
    const vis_bounds = IntClip.fromRect(shadow_rect).expand(blur_pad).intersect(clip);
    if (vis_bounds.isEmpty()) return;

    const buf_bounds = vis_bounds.expand(blur_pad);
    const bw: usize = @intCast(buf_bounds.x1 - buf_bounds.x0);
    const bh: usize = @intCast(buf_bounds.y1 - buf_bounds.y0);
    const total_px: u64 = @as(u64, bw) * @as(u64, bh);
    if (total_px == 0 or total_px > page.max_viewport_pixels) return;

    const alpha = try allocator.alloc(u8, @intCast(total_px));
    defer allocator.free(alpha);
    const scratch = try allocator.alloc(u8, @intCast(total_px));
    defer allocator.free(scratch);

    var by: usize = 0;
    while (by < bh) : (by += 1) {
        const py = @as(f32, @floatFromInt(buf_bounds.y0 + @as(i32, @intCast(by)))) + 0.5;
        const row = by * bw;
        var bx: usize = 0;
        while (bx < bw) : (bx += 1) {
            const px = @as(f32, @floatFromInt(buf_bounds.x0 + @as(i32, @intCast(bx)))) + 0.5;
            const s_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, shadow_rect, shadow_radii), 0.0, 1.0);
            alpha[row + bx] = clampByte(s_cov * 255.0);
        }
    }

    box_shadow.blurAlphaSeparable(alpha, scratch, bw, bh, sh.blur_radius, 0);

    var y = vis_bounds.y0;
    while (y < vis_bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const row = @as(usize, @intCast(y - buf_bounds.y0)) * bw;
        var x = vis_bounds.x0;
        while (x < vis_bounds.x1) : (x += 1) {
            const a_u8 = alpha[row + @as(usize, @intCast(x - buf_bounds.x0))];
            if (a_u8 == 0) continue;
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const b_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, rect, radii), 0.0, 1.0);
            var cov = (@as(f32, @floatFromInt(a_u8)) / 255.0) * (1.0 - b_cov);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), sh.color, cov * opacity);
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
    const sw = rect.w + 2.0 * sh.spread_radius;
    const sh_h = rect.h + 2.0 * sh.spread_radius;
    if (sw <= 0.0 or sh_h <= 0.0) return;
    const shadow_rect: layout_mod.Rect = .{
        .x = rect.x + sh.offset_x - sh.spread_radius,
        .y = rect.y + sh.offset_y - sh.spread_radius,
        .w = sw,
        .h = sh_h,
    };
    const shadow_radii = radii.adjustForSpread(sh.spread_radius, shadow_rect.w, shadow_rect.h);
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

    const pad_w = rect.w - bw.left - bw.right;
    const pad_h = rect.h - bw.top - bw.bottom;
    if (pad_w <= 0.0 or pad_h <= 0.0) return;

    const pad_rect: layout_mod.Rect = .{
        .x = rect.x + bw.left,
        .y = rect.y + bw.top,
        .w = pad_w,
        .h = pad_h,
    };
    const pad_radii = radii.insetEdges(bw.top, bw.right, bw.bottom, bw.left, pad_rect.w, pad_rect.h);

    const hole_w = pad_rect.w - 2.0 * sh.spread_radius;
    const hole_h = pad_rect.h - 2.0 * sh.spread_radius;
    if (hole_w <= 0.0 or hole_h <= 0.0) {
        drawRoundedRect(target, pad_rect, pad_radii, sh.color, opacity, clip_state);
        return;
    }

    const hole_rect: layout_mod.Rect = .{
        .x = pad_rect.x + sh.offset_x + sh.spread_radius,
        .y = pad_rect.y + sh.offset_y + sh.spread_radius,
        .w = hole_w,
        .h = hole_h,
    };
    const hole_radii = pad_radii.adjustForSpread(-sh.spread_radius, hole_rect.w, hole_rect.h);

    const clip = clip_state.bounds();
    const vis_bounds = IntClip.fromRect(pad_rect).intersect(clip);
    if (vis_bounds.isEmpty()) return;

    if (sh.blur_radius <= 0.0) {
        var y = vis_bounds.y0;
        while (y < vis_bounds.y1) : (y += 1) {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var x = vis_bounds.x0;
            while (x < vis_bounds.x1) : (x += 1) {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const p_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, pad_rect, pad_radii), 0.0, 1.0);
                if (p_cov <= 0.0) continue;
                const h_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, hole_rect, hole_radii), 0.0, 1.0);
                var cov = p_cov * (1.0 - h_cov);
                if (cov <= 0.0) continue;
                if (clip_state.has_complex) {
                    cov *= clip_state.coverageAt(px, py);
                    if (cov <= 0.0) continue;
                }
                target.blendPixel(@intCast(x), @intCast(y), sh.color, cov * opacity);
            }
        }
        return;
    }

    const blur_pad: i32 = @as(i32, @intFromFloat(@ceil(sh.blur_radius * 1.5))) + 1;
    const buf_bounds = vis_bounds.expand(blur_pad);
    const buf_w: usize = @intCast(buf_bounds.x1 - buf_bounds.x0);
    const buf_h: usize = @intCast(buf_bounds.y1 - buf_bounds.y0);
    const total_px: u64 = @as(u64, buf_w) * @as(u64, buf_h);
    if (total_px == 0 or total_px > page.max_viewport_pixels) return;

    const alpha = try allocator.alloc(u8, @intCast(total_px));
    defer allocator.free(alpha);
    const scratch = try allocator.alloc(u8, @intCast(total_px));
    defer allocator.free(scratch);

    var by: usize = 0;
    while (by < buf_h) : (by += 1) {
        const py = @as(f32, @floatFromInt(buf_bounds.y0 + @as(i32, @intCast(by)))) + 0.5;
        const row = by * buf_w;
        var bx: usize = 0;
        while (bx < buf_w) : (bx += 1) {
            const px = @as(f32, @floatFromInt(buf_bounds.x0 + @as(i32, @intCast(bx)))) + 0.5;
            const h_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, hole_rect, hole_radii), 0.0, 1.0);
            alpha[row + bx] = clampByte((1.0 - h_cov) * 255.0);
        }
    }

    box_shadow.blurAlphaSeparable(alpha, scratch, buf_w, buf_h, sh.blur_radius, 255);

    var y = vis_bounds.y0;
    while (y < vis_bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const row = @as(usize, @intCast(y - buf_bounds.y0)) * buf_w;
        var x = vis_bounds.x0;
        while (x < vis_bounds.x1) : (x += 1) {
            const a_u8 = alpha[row + @as(usize, @intCast(x - buf_bounds.x0))];
            if (a_u8 == 0) continue;
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const p_cov = std.math.clamp(0.5 - roundedRectSdf(px, py, pad_rect, pad_radii), 0.0, 1.0);
            if (p_cov <= 0.0) continue;
            var cov = (@as(f32, @floatFromInt(a_u8)) / 255.0) * p_cov;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), sh.color, cov * opacity);
        }
    }
}
