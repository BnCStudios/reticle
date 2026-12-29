const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const border_style = @import("border_style.zig");
const corner_radii = @import("corner_radii.zig");
const clip_state_mod = @import("clip_state.zig");
const box_sdf = @import("box_sdf.zig");
const paint_fill = @import("paint_fill.zig");
const framebuffer = @import("framebuffer.zig");
const box_ring = @import("box_ring.zig");
const hairline = @import("hairline.zig");
const pixel_ops = @import("pixel_ops.zig");
const Mask = @import("folded_mask.zig").Mask;
const Outline = @import("shape_mask.zig").Outline;

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const RasterError = framebuffer.RasterError;
const IntClip = clip_state_mod.IntClip;
const roundedRectSdf = box_sdf.roundedRectSdf;
const TransformEntry = clip_state_mod.TransformEntry;
const rectSdf = box_sdf.rectSdf;
const drawFillRect = paint_fill.drawFillRect;

pub const max_border_segments: usize = 4096;

pub fn drawStrokeRect(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    rect: layout_mod.Rect,
    widths: border_style.BorderWidths,
    styles: border_style.BorderEdgeStyles,
    colors: border_style.BorderColors,
    fallback_color: layout_mod.Color,
    radii: corner_radii.ResolvedCornerRadii,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    if (!styles.anyVisible() or rect.w <= 0.0 or rect.h <= 0.0) return;

    const c_top = colors.forEdge(.top, fallback_color);
    const c_right = colors.forEdge(.right, fallback_color);
    const c_bottom = colors.forEdge(.bottom, fallback_color);
    const c_left = colors.forEdge(.left, fallback_color);

    if (radii.isZero()) {
        // Straight rectangular border: render each edge with its style, width, and color.
        if (styles.top.isVisible() and widths.top > 0.0 and c_top.a > 0) {
            const h = @min(widths.top, rect.h);
            drawStraightBorderEdge(target, .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = h }, true, styles.top, widths.top, c_top, opacity, clip_state);
        }
        if (styles.bottom.isVisible() and widths.bottom > 0.0 and c_bottom.a > 0) {
            const h = @min(widths.bottom, rect.h);
            if (rect.h > widths.top or !styles.top.isVisible()) {
                drawStraightBorderEdge(target, .{ .x = rect.x, .y = rect.y + rect.h - h, .w = rect.w, .h = h }, true, styles.bottom, widths.bottom, c_bottom, opacity, clip_state);
            }
        }
        const top_inset = if (styles.top.isVisible()) widths.top else 0.0;
        const bot_inset = if (styles.bottom.isVisible()) widths.bottom else 0.0;
        const mid_h = @max(0.0, rect.h - top_inset - bot_inset);
        if (mid_h > 0.0) {
            if (styles.left.isVisible() and widths.left > 0.0 and c_left.a > 0) {
                const w = @min(widths.left, rect.w);
                drawStraightBorderEdge(target, .{ .x = rect.x, .y = rect.y + top_inset, .w = w, .h = mid_h }, false, styles.left, widths.left, c_left, opacity, clip_state);
            }
            if (styles.right.isVisible() and widths.right > 0.0 and c_right.a > 0) {
                const w = @min(widths.right, rect.w);
                if (rect.w > widths.left or !styles.left.isVisible()) {
                    drawStraightBorderEdge(target, .{ .x = rect.x + rect.w - w, .y = rect.y + top_inset, .w = w, .h = mid_h }, false, styles.right, widths.right, c_right, opacity, clip_state);
                }
            }
        }
        return;
    }

    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const inner: layout_mod.Rect = .{
        .x = rect.x + widths.left,
        .y = rect.y + widths.top,
        .w = @max(0.0, rect.w - widths.left - widths.right),
        .h = @max(0.0, rect.h - widths.top - widths.bottom),
    };
    const inner_radii = radii.insetEdges(widths.top, widths.right, widths.bottom, widths.left, inner.w, inner.h);

    const uniform_color = colorEql(c_top, c_right) and colorEql(c_top, c_bottom) and colorEql(c_top, c_left);
    if (styles.isAllSolid() and uniform_color) {
        const src = pixel_ops.premultiplyScaled(c_top, opacity);
        if (src[3] == 0) return;
        if (box_ring.evenWidth(widths, radii, inner_radii) == 1 and hairline.supports(rect)) {
            return hairline.strokeInside(target, rect, radii, src, clip_state);
        }
        if (try box_ring.coverage(allocator, rect, radii, widths, inner, inner_radii, bounds)) |ring| {
            var mask = ring;
            defer mask.deinit(allocator);
            return drawRing(target, &mask, src, clip_state);
        }
    }

    var outer_shape: Outline = try .init(allocator, rect, radii, bounds.y0, bounds.y1);
    defer outer_shape.deinit(allocator);
    var inner_shape: Outline = try .init(allocator, inner, inner_radii, bounds.y0, bounds.y1);
    defer inner_shape.deinit(allocator);

    if (styles.isAllSolid() and uniform_color) {
        const src = pixel_ops.premultiplyScaled(c_top, opacity);
        if (src[3] == 0) return;
        var y = bounds.y0;
        while (y < bounds.y1) : (y += 1) {
            const span = target.span(y, bounds.x0, bounds.x1) orelse continue;
            const out_row = outer_shape.row(y);
            const in_row = inner_shape.row(y);
            var i: usize = 0;
            while (i < span.len()) : (i += 1) {
                const x = span.x0 + @as(i32, @intCast(i));
                if (in_row) |r| if (x >= r.fullStart() and x < r.full_end) {
                    i += @intCast(r.full_end - x - 1);
                    continue;
                };
                var cov = outer_shape.at(out_row, x, y) -| inner_shape.at(in_row, x, y);
                if (cov == 0) continue;
                if (clip_state.has_complex) clip_state.applyRow(y, x, (&cov)[0..1]);
                if (cov != 0) span.store(i, pixel_ops.overCovered(src, span.load(i), cov));
            }
        }
        return;
    }

    // Rounded border with dashed, dotted, or mixed per-edge styles/colors.
    const sw_ref = @max(1.0, widths.maxWidth());
    const center_rect: layout_mod.Rect = .{
        .x = rect.x + widths.left * 0.5,
        .y = rect.y + widths.top * 0.5,
        .w = @max(0.0, rect.w - (widths.left + widths.right) * 0.5),
        .h = @max(0.0, rect.h - (widths.top + widths.bottom) * 0.5),
    };
    const center_radii = radii.insetEdges(widths.top * 0.5, widths.right * 0.5, widths.bottom * 0.5, widths.left * 0.5, center_rect.w, center_rect.h);
    const perim = RoundedPerimeter.init(center_rect, center_radii);
    if (!(perim.total_len > 1e-4 and std.math.isFinite(perim.total_len))) return;

    const dash_period_raw = @max(3.0, sw_ref * 4.5);
    const dash_count_f = std.math.clamp(@round(perim.total_len / dash_period_raw), 1.0, @as(f32, @floatFromInt(max_border_segments)));
    const dash_period = perim.total_len / dash_count_f;
    const dash_on = dash_period * (2.0 / 3.0);

    const dot_pitch_raw = @max(2.0, sw_ref * 2.0);
    const dot_count_f = std.math.clamp(@round(perim.total_len / dot_pitch_raw), 1.0, @as(f32, @floatFromInt(max_border_segments)));
    const dot_step = perim.total_len / dot_count_f;

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const out_row = outer_shape.row(y);
        const in_row = inner_shape.row(y);
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const ring = outer_shape.at(out_row, x, y) -| inner_shape.at(in_row, x, y);
            if (ring == 0) continue;
            var cov = @as(f32, @floatFromInt(ring)) / 255.0;

            const edge = classifyBorderEdge(px, py, rect);
            const style = switch (edge) {
                .top => styles.top,
                .right => styles.right,
                .bottom => styles.bottom,
                .left => styles.left,
            };
            if (!style.isVisible()) continue;
            const col = switch (edge) {
                .top => c_top,
                .right => c_right,
                .bottom => c_bottom,
                .left => c_left,
            };
            if (col.a == 0) continue;

            switch (style) {
                .none, .hidden => continue,
                .solid => {},
                .dashed => {
                    const s = perim.arcLengthAt(px, py);
                    const phase = @mod(s, dash_period);
                    const lead = std.math.clamp(phase + 0.5, 0.0, 1.0);
                    const trail = std.math.clamp((dash_on - phase) + 0.5, 0.0, 1.0);
                    const dash_cov = @min(lead, trail);
                    cov *= dash_cov;
                    if (cov <= 0.0) continue;
                },
                .dotted => {
                    const s = perim.arcLengthAt(px, py);
                    const nearest_idx = @mod(@round(s / dot_step), dot_count_f);
                    const dot_s = nearest_idx * dot_step;
                    const pt = perim.pointAt(dot_s);
                    const ddx = px - pt.x;
                    const ddy = py - pt.y;
                    const dist = @sqrt(ddx * ddx + ddy * ddy);
                    const dot_r = sw_ref * 0.5;
                    const dot_cov = std.math.clamp(0.5 - (dist - dot_r), 0.0, 1.0);
                    cov *= dot_cov;
                    if (cov <= 0.0) continue;
                },
            }

            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
        }
    }
}

fn drawRing(target: RenderTarget, mask: *const Mask, src: pixel_ops.Rgba, clip_state: ClipState) void {
    const area = mask.visible;
    var y = area.y0;
    while (y < area.y1) : (y += 1) {
        const span = target.span(y, area.x0, area.x1) orelse continue;
        var i: usize = 0;
        while (i < span.len()) : (i += 1) {
            const x = span.x0 + @as(i32, @intCast(i));
            const pixel = mask.at(x, y);
            var cov = pixel.alpha;
            if (cov == 0) {
                if (pixel.repeated) i += @intCast(mask.repeatEnd() - x - 1);
                continue;
            }
            clip_state.applyRow(y, x, (&cov)[0..1]);
            if (cov != 0) span.store(i, if (pixel.paired and !clip_state.has_complex)
                pixel_ops.overPair(src, span.load(i), cov)
            else
                pixel_ops.overCovered(src, span.load(i), cov));
        }
    }
}

pub fn drawStrokeRectTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    widths: border_style.BorderWidths,
    styles: border_style.BorderEdgeStyles,
    colors: border_style.BorderColors,
    fallback_color: layout_mod.Color,
    radii: corner_radii.ResolvedCornerRadii,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (!styles.anyVisible() or rect.w <= 0.0 or rect.h <= 0.0) return;

    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const c_top = colors.forEdge(.top, fallback_color);
    const c_right = colors.forEdge(.right, fallback_color);
    const c_bottom = colors.forEdge(.bottom, fallback_color);
    const c_left = colors.forEdge(.left, fallback_color);

    const inner: layout_mod.Rect = .{
        .x = rect.x + widths.left,
        .y = rect.y + widths.top,
        .w = @max(0.0, rect.w - widths.left - widths.right),
        .h = @max(0.0, rect.h - widths.top - widths.bottom),
    };
    const inner_radii = radii.insetEdges(widths.top, widths.right, widths.bottom, widths.left, inner.w, inner.h);
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const d_out = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
            const cov_out = std.math.clamp(0.5 - d_out * xf.aa_scale, 0.0, 1.0);
            if (cov_out <= 0.0) continue;
            const cov_in = if (inner.w > 0 and inner.h > 0)
                std.math.clamp(0.5 - (if (has_radii) roundedRectSdf(pt.x, pt.y, inner, inner_radii) else rectSdf(pt.x, pt.y, inner)) * xf.aa_scale, 0.0, 1.0)
            else
                0.0;
            var cov = @max(0.0, cov_out - cov_in);
            if (cov <= 0.0) continue;

            const edge = classifyBorderEdge(pt.x, pt.y, rect);
            const style = switch (edge) {
                .top => styles.top,
                .right => styles.right,
                .bottom => styles.bottom,
                .left => styles.left,
            };
            if (!style.isVisible()) continue;
            const col = switch (edge) {
                .top => c_top,
                .right => c_right,
                .bottom => c_bottom,
                .left => c_left,
            };
            if (col.a == 0) continue;

            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
        }
    }
}

fn drawStraightBorderEdge(
    target: RenderTarget,
    strip: layout_mod.Rect,
    horizontal: bool,
    style: border_style.BorderLineStyle,
    stroke_w: f32,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    switch (style) {
        .none, .hidden => return,
        .solid => {
            drawFillRect(target, strip, color, opacity, clip_state);
            return;
        },
        .dashed => {
            const length = if (horizontal) strip.w else strip.h;
            if (length <= 0.0) return;
            const sw = @max(1.0, stroke_w);
            const dash_target = @max(2.0, sw * 3.0);
            const gap_target = @max(1.0, sw * 1.5);
            const period_target = dash_target + gap_target;
            if (length <= dash_target) {
                drawFillRect(target, strip, color, opacity, clip_state);
                return;
            }
            const raw_count = @floor((length + gap_target) / period_target);
            const seg_count: usize = @intFromFloat(std.math.clamp(@max(1.0, raw_count), 1.0, @as(f32, @floatFromInt(max_border_segments))));
            if (seg_count == 1) {
                drawFillRect(target, strip, color, opacity, clip_state);
                return;
            }
            const seg_f: f32 = @floatFromInt(seg_count);
            const dash_len = (length * 2.0) / (3.0 * seg_f - 1.0);
            const gap_len = dash_len * 0.5;
            const step = dash_len + gap_len;

            var i: usize = 0;
            while (i < seg_count) : (i += 1) {
                const off = @as(f32, @floatFromInt(i)) * step;
                const d_len = @min(dash_len, @max(0.0, length - off));
                if (d_len <= 0.0) break;
                const seg_rect: layout_mod.Rect = if (horizontal)
                    .{ .x = strip.x + off, .y = strip.y, .w = d_len, .h = strip.h }
                else
                    .{ .x = strip.x, .y = strip.y + off, .w = strip.w, .h = d_len };
                drawFillRect(target, seg_rect, color, opacity, clip_state);
            }
        },
        .dotted => {
            const length = if (horizontal) strip.w else strip.h;
            if (length <= 0.0) return;
            const sw = @max(1.0, stroke_w);
            const radius = sw * 0.5;
            const pitch_target = @max(2.0, sw * 2.0);
            const span = @max(0.0, length - sw);
            const dot_count: usize = if (span <= 1e-4)
                1
            else
                @intFromFloat(std.math.clamp(@round(span / pitch_target) + 1.0, 1.0, @as(f32, @floatFromInt(max_border_segments))));
            const step = if (dot_count > 1) span / @as(f32, @floatFromInt(dot_count - 1)) else 0.0;

            var i: usize = 0;
            while (i < dot_count) : (i += 1) {
                const pos = radius + @as(f32, @floatFromInt(i)) * step;
                const cx = if (horizontal) strip.x + pos else strip.x + strip.w * 0.5;
                const cy = if (horizontal) strip.y + strip.h * 0.5 else strip.y + pos;
                drawCircleDot(target, cx, cy, radius, color, opacity, clip_state);
            }
        },
    }
}

fn drawCircleDot(
    target: RenderTarget,
    cx: f32,
    cy: f32,
    radius: f32,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    const dot_rect: layout_mod.Rect = .{
        .x = cx - radius - 1.0,
        .y = cy - radius - 1.0,
        .w = radius * 2.0 + 2.0,
        .h = radius * 2.0 + 2.0,
    };
    const bounds = IntClip.fromRect(dot_rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const dy = py - cy;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const dx = px - cx;
            const dist = @sqrt(dx * dx + dy * dy);
            var cov = std.math.clamp(0.5 - (dist - radius), 0.0, 1.0);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), color, cov * opacity);
        }
    }
}

const BorderEdge = enum { top, right, bottom, left };

fn classifyBorderEdge(px: f32, py: f32, rect: layout_mod.Rect) BorderEdge {
    const d_top = @abs(py - rect.y);
    const d_bottom = @abs((rect.y + rect.h) - py);
    const d_left = @abs(px - rect.x);
    const d_right = @abs((rect.x + rect.w) - px);
    const min_v = @min(d_top, d_bottom);
    const min_h = @min(d_left, d_right);
    if (min_v <= min_h) {
        return if (d_top <= d_bottom) .top else .bottom;
    }
    return if (d_left <= d_right) .left else .right;
}

const RoundedPerimeter = struct {
    rect: layout_mod.Rect,
    r: corner_radii.ResolvedCornerRadii,
    seg_end: [8]f32,
    total_len: f32,

    fn quarterEllipseLen(rx: f32, ry: f32) f32 {
        if (rx <= 0.0 or ry <= 0.0) return 0.0;
        if (@abs(rx - ry) <= 1e-4) return std.math.pi * 0.5 * rx;
        const h = ((rx - ry) * (rx - ry)) / ((rx + ry) * (rx + ry));
        return (std.math.pi * 0.25) * (rx + ry) * (1.0 + (3.0 * h) / (10.0 + @sqrt(@max(0.0, 4.0 - 3.0 * h))));
    }

    pub fn init(rect: layout_mod.Rect, r: corner_radii.ResolvedCornerRadii) RoundedPerimeter {
        const l_top = @max(0.0, rect.w - r.tl_x - r.tr_x);
        const l_tr = quarterEllipseLen(r.tr_x, r.tr_y);
        const l_right = @max(0.0, rect.h - r.tr_y - r.br_y);
        const l_br = quarterEllipseLen(r.br_x, r.br_y);
        const l_bottom = @max(0.0, rect.w - r.br_x - r.bl_x);
        const l_bl = quarterEllipseLen(r.bl_x, r.bl_y);
        const l_left = @max(0.0, rect.h - r.bl_y - r.tl_y);
        const l_tl = quarterEllipseLen(r.tl_x, r.tl_y);

        var ends: [8]f32 = undefined;
        ends[0] = l_top;
        ends[1] = ends[0] + l_tr;
        ends[2] = ends[1] + l_right;
        ends[3] = ends[2] + l_br;
        ends[4] = ends[3] + l_bottom;
        ends[5] = ends[4] + l_bl;
        ends[6] = ends[5] + l_left;
        ends[7] = ends[6] + l_tl;

        return .{
            .rect = rect,
            .r = r,
            .seg_end = ends,
            .total_len = ends[7],
        };
    }

    fn arcLengthAt(self: RoundedPerimeter, px: f32, py: f32) f32 {
        const x0 = self.rect.x;
        const y0 = self.rect.y;
        const x1 = self.rect.x + self.rect.w;
        const y1 = self.rect.y + self.rect.h;
        const half_pi: f32 = std.math.pi * 0.5;

        if (self.r.tl_x > 0.0 and self.r.tl_y > 0.0 and px < x0 + self.r.tl_x and py < y0 + self.r.tl_y) {
            const nx = ((x0 + self.r.tl_x) - px) / self.r.tl_x;
            const ny = ((y0 + self.r.tl_y) - py) / self.r.tl_y;
            const ang = std.math.clamp(std.math.atan2(ny, nx), 0.0, half_pi);
            const frac = ang / half_pi;
            return self.seg_end[6] + frac * (self.seg_end[7] - self.seg_end[6]);
        }
        if (self.r.tr_x > 0.0 and self.r.tr_y > 0.0 and px > x1 - self.r.tr_x and py < y0 + self.r.tr_y) {
            const nx = (px - (x1 - self.r.tr_x)) / self.r.tr_x;
            const ny = ((y0 + self.r.tr_y) - py) / self.r.tr_y;
            const ang = std.math.clamp(std.math.atan2(nx, ny), 0.0, half_pi);
            const frac = ang / half_pi;
            return self.seg_end[0] + frac * (self.seg_end[1] - self.seg_end[0]);
        }
        if (self.r.br_x > 0.0 and self.r.br_y > 0.0 and px > x1 - self.r.br_x and py > y1 - self.r.br_y) {
            const nx = (px - (x1 - self.r.br_x)) / self.r.br_x;
            const ny = (py - (y1 - self.r.br_y)) / self.r.br_y;
            const ang = std.math.clamp(std.math.atan2(ny, nx), 0.0, half_pi);
            const frac = ang / half_pi;
            return self.seg_end[2] + frac * (self.seg_end[3] - self.seg_end[2]);
        }
        if (self.r.bl_x > 0.0 and self.r.bl_y > 0.0 and px < x0 + self.r.bl_x and py > y1 - self.r.bl_y) {
            const nx = ((x0 + self.r.bl_x) - px) / self.r.bl_x;
            const ny = (py - (y1 - self.r.bl_y)) / self.r.bl_y;
            const ang = std.math.clamp(std.math.atan2(nx, ny), 0.0, half_pi);
            const frac = ang / half_pi;
            return self.seg_end[4] + frac * (self.seg_end[5] - self.seg_end[4]);
        }

        const edge = classifyBorderEdge(px, py, self.rect);
        return switch (edge) {
            .top => std.math.clamp(px - (x0 + self.r.tl_x), 0.0, self.seg_end[0]),
            .right => self.seg_end[1] + std.math.clamp(py - (y0 + self.r.tr_y), 0.0, self.seg_end[2] - self.seg_end[1]),
            .bottom => self.seg_end[3] + std.math.clamp((x1 - self.r.br_x) - px, 0.0, self.seg_end[4] - self.seg_end[3]),
            .left => self.seg_end[5] + std.math.clamp((y1 - self.r.bl_y) - py, 0.0, self.seg_end[6] - self.seg_end[5]),
        };
    }

    fn pointAt(self: RoundedPerimeter, raw_s: f32) struct { x: f32, y: f32 } {
        const s = @mod(raw_s, self.total_len);
        const x0 = self.rect.x;
        const y0 = self.rect.y;
        const x1 = self.rect.x + self.rect.w;
        const y1 = self.rect.y + self.rect.h;
        const half_pi: f32 = std.math.pi * 0.5;

        if (s <= self.seg_end[0]) {
            return .{ .x = x0 + self.r.tl_x + s, .y = y0 };
        }
        if (s <= self.seg_end[1]) {
            const seg = self.seg_end[1] - self.seg_end[0];
            const ang = if (seg > 1e-6) ((s - self.seg_end[0]) / seg) * half_pi else 0.0;
            return .{
                .x = (x1 - self.r.tr_x) + @sin(ang) * self.r.tr_x,
                .y = (y0 + self.r.tr_y) - @cos(ang) * self.r.tr_y,
            };
        }
        if (s <= self.seg_end[2]) {
            return .{ .x = x1, .y = y0 + self.r.tr_y + (s - self.seg_end[1]) };
        }
        if (s <= self.seg_end[3]) {
            const seg = self.seg_end[3] - self.seg_end[2];
            const ang = if (seg > 1e-6) ((s - self.seg_end[2]) / seg) * half_pi else 0.0;
            return .{
                .x = (x1 - self.r.br_x) + @cos(ang) * self.r.br_x,
                .y = (y1 - self.r.br_y) + @sin(ang) * self.r.br_y,
            };
        }
        if (s <= self.seg_end[4]) {
            return .{ .x = (x1 - self.r.br_x) - (s - self.seg_end[3]), .y = y1 };
        }
        if (s <= self.seg_end[5]) {
            const seg = self.seg_end[5] - self.seg_end[4];
            const ang = if (seg > 1e-6) ((s - self.seg_end[4]) / seg) * half_pi else 0.0;
            return .{
                .x = (x0 + self.r.bl_x) - @sin(ang) * self.r.bl_x,
                .y = (y1 - self.r.bl_y) + @cos(ang) * self.r.bl_y,
            };
        }
        if (s <= self.seg_end[6]) {
            return .{ .x = x0, .y = (y1 - self.r.bl_y) - (s - self.seg_end[5]) };
        }
        const seg = self.seg_end[7] - self.seg_end[6];
        const ang = if (seg > 1e-6) ((s - self.seg_end[6]) / seg) * half_pi else 0.0;
        return .{
            .x = (x0 + self.r.tl_x) - @cos(ang) * self.r.tl_x,
            .y = (y0 + self.r.tl_y) - @sin(ang) * self.r.tl_y,
        };
    }
};

fn colorEql(a: layout_mod.Color, b: layout_mod.Color) bool {
    return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
}
