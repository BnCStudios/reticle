const std = @import("std");
const font_mod = @import("font");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const page_mod = @import("page.zig");
const stacking = @import("stacking.zig");
const clip_state_mod = @import("clip_state.zig");
const framebuffer = @import("framebuffer.zig");
const paint_fill = @import("paint_fill.zig");
const text_paint_style = @import("text_paint_style.zig");
const box_shadow = @import("box_shadow.zig");
const corner_radii = @import("corner_radii.zig");
const box_tree = @import("box_tree.zig");
const bitmap_font = @import("bitmap_font.zig");

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const TransformEntry = clip_state_mod.TransformEntry;
const RasterError = framebuffer.RasterError;
const drawFillRectAny = paint_fill.drawFillRectAny;
const IntClip = clip_state_mod.IntClip;
const PremulLayer = layers.PremulLayer;
const ClipEntry = clip_state_mod.ClipEntry;
const drawRoundedRect = paint_fill.drawRoundedRect;
const drawRoundedRectTransformed = paint_fill.drawRoundedRectTransformed;
const bitmap5x7 = bitmap_font.bitmap5x7;

const EllipsisPlan = struct {
    prefix_len: usize,
    append_ellipsis: bool,
    rendered_width: f32,
};

fn computeTextAdvance(
    font_opt: ?font_mod.Font,
    cache_opt: ?*font_mod.GlyphCache,
    text: []const u8,
    fs: f32,
) f32 {
    if (font_opt) |font| {
        if (cache_opt) |cache| {
            const qp_f = std.math.clamp(@round(fs * 4.0), 4.0, 1024.0);
            const qp: u16 = @intFromFloat(qp_f);
            const scale = (@as(f32, @floatFromInt(qp)) * 0.25) / @as(f32, @floatFromInt(font.head.units_per_em));
            var pen_x: f32 = 0.0;
            var prev_gid: ?u16 = null;
            var i: usize = 0;
            while (i < text.len) {
                const cp = nextUtf8Codepoint(text, &i);
                const gid = font.glyphIndex(cp);
                if (prev_gid) |pg| {
                    pen_x += @as(f32, @floatFromInt(font.kerning(pg, gid))) * scale;
                }
                if (cache.getOrRasterize(font, .{ .codepoint = cp, .px_size_quarter_pt = qp })) |bmp| {
                    pen_x += bmp.advance_x;
                } else |_| {
                    pen_x += fs * 0.6;
                }
                prev_gid = gid;
            }
            return pen_x;
        }
    }
    const cell_w = fs * 0.6;
    var count: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        _ = nextUtf8Codepoint(text, &i);
        count += 1;
    }
    return @as(f32, @floatFromInt(count)) * cell_w;
}

fn planEllipsis(
    font_opt: ?font_mod.Font,
    cache_opt: ?*font_mod.GlyphCache,
    text: []const u8,
    start_x: f32,
    fs: f32,
    max_x_opt: ?f32,
) EllipsisPlan {
    const full_w = computeTextAdvance(font_opt, cache_opt, text, fs);
    const max_x = max_x_opt orelse return .{
        .prefix_len = text.len,
        .append_ellipsis = false,
        .rendered_width = full_w,
    };
    const avail = max_x - start_x;
    if (avail <= 0.0) {
        return .{ .prefix_len = 0, .append_ellipsis = false, .rendered_width = 0.0 };
    }
    if (full_w <= avail + 0.5) {
        return .{ .prefix_len = text.len, .append_ellipsis = false, .rendered_width = full_w };
    }

    const ellipsis_w = computeTextAdvance(font_opt, cache_opt, "...", fs);
    const budget = @max(0.0, avail - ellipsis_w);
    var best_end: usize = 0;
    var best_w: f32 = 0.0;
    var i: usize = 0;
    while (i < text.len) {
        const next_i = blk: {
            var tmp = i;
            _ = nextUtf8Codepoint(text, &tmp);
            break :blk tmp;
        };
        const w = computeTextAdvance(font_opt, cache_opt, text[0..next_i], fs);
        if (w <= budget + 0.25) {
            best_end = next_i;
            best_w = w;
            i = next_i;
        } else {
            break;
        }
    }
    return .{
        .prefix_len = best_end,
        .append_ellipsis = true,
        .rendered_width = best_w + ellipsis_w,
    };
}

pub fn drawTextEnhanced(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    page: *const page_mod.PageContext,
    cache_opt: ?*font_mod.GlyphCache,
    cmd: stacking.RenderCommand,
    extra: ?*const page_mod.NodePaintExtra,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) RasterError!void {
    const fs = if (cmd.font_size > 0 and std.math.isFinite(cmd.font_size)) cmd.font_size else 16.0;
    const plan = planEllipsis(page.font, cache_opt, cmd.text, cmd.rect.x, fs, cmd.ellipsis_max_x);
    if (plan.prefix_len == 0 and !plan.append_ellipsis) return;

    // 1. Paint text-shadows in reverse declaration order beneath the text.
    if (extra) |ex| {
        const tshadows = page.getTextShadows(ex.text_shadows);
        if (tshadows.len > 0) {
            var si = tshadows.len;
            while (si > 0) {
                si -= 1;
                const sh = tshadows[si];
                if (sh.color.a == 0) continue;
                if (sh.blur_radius <= 0.0 or !xf.is_identity) {
                    drawTextRun(
                        target,
                        page.font,
                        cache_opt,
                        cmd.text[0..plan.prefix_len],
                        plan.append_ellipsis,
                        cmd.rect.x + sh.offset_x,
                        cmd.baseline + sh.offset_y,
                        fs,
                        sh.color,
                        opacity,
                        clip_state,
                        xf,
                    );
                } else {
                    try drawBlurredTextShadow(
                        allocator,
                        target,
                        page.font,
                        cache_opt,
                        cmd.text[0..plan.prefix_len],
                        plan.append_ellipsis,
                        cmd.rect.x,
                        cmd.baseline,
                        plan.rendered_width,
                        fs,
                        sh,
                        opacity,
                        clip_state,
                    );
                }
            }
        }
    }

    // 2. Paint primary text glyphs.
    drawTextRun(
        target,
        page.font,
        cache_opt,
        cmd.text[0..plan.prefix_len],
        plan.append_ellipsis,
        cmd.rect.x,
        cmd.baseline,
        fs,
        cmd.color,
        opacity,
        clip_state,
        xf,
    );

    // 3. Paint text-decoration lines (underline, line-through, overline).
    if (extra) |ex| {
        if (ex.text_decoration.any() and plan.rendered_width > 0.0) {
            const td = ex.text_decoration;
            const dec_color = td.color orelse cmd.color;
            if (dec_color.a > 0) {
                const thick = if (td.thickness > 0.0) td.thickness else @max(1.0, fs / 14.0);
                if (td.underline) {
                    const y_pos = cmd.baseline + @max(1.0, fs * 0.12);
                    drawFillRectAny(target, .{ .x = cmd.rect.x, .y = y_pos, .w = plan.rendered_width, .h = thick }, dec_color, opacity, clip_state, xf);
                }
                if (td.line_through) {
                    const y_pos = cmd.baseline - fs * 0.30;
                    drawFillRectAny(target, .{ .x = cmd.rect.x, .y = y_pos, .w = plan.rendered_width, .h = thick }, dec_color, opacity, clip_state, xf);
                }
                if (td.overline) {
                    const y_pos = cmd.baseline - fs * 0.80;
                    drawFillRectAny(target, .{ .x = cmd.rect.x, .y = y_pos, .w = plan.rendered_width, .h = thick }, dec_color, opacity, clip_state, xf);
                }
            }
        }
    }
}

fn drawBlurredTextShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    font_opt: ?font_mod.Font,
    cache_opt: ?*font_mod.GlyphCache,
    prefix: []const u8,
    append_ellipsis: bool,
    start_x: f32,
    baseline: f32,
    rendered_w: f32,
    fs: f32,
    sh: text_paint_style.TextShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    const pad: i32 = @as(i32, @intFromFloat(@ceil(sh.blur_radius * 1.5))) + 2;
    const text_box: layout_mod.Rect = .{
        .x = start_x + sh.offset_x,
        .y = baseline - fs + sh.offset_y,
        .w = @max(1.0, rendered_w) + fs * 0.25,
        .h = fs * 1.4,
    };
    const vis = IntClip.fromRect(text_box).expand(pad).intersect(clip_state.bounds());
    if (vis.isEmpty()) return;

    const buf_bounds = vis.expand(pad);
    const bw: usize = @intCast(buf_bounds.x1 - buf_bounds.x0);
    const bh: usize = @intCast(buf_bounds.y1 - buf_bounds.y0);
    const total_px: u64 = @as(u64, bw) * @as(u64, bh);
    if (total_px == 0 or total_px > page_mod.max_viewport_pixels) return;

    const alpha = try allocator.alloc(u8, @intCast(total_px));
    defer allocator.free(alpha);
    @memset(alpha, 0);
    const scratch = try allocator.alloc(u8, @intCast(total_px));
    defer allocator.free(scratch);

    var mask_layer: PremulLayer = .{
        .origin_x = buf_bounds.x0,
        .origin_y = buf_bounds.y0,
        .width = @intCast(bw),
        .height = @intCast(bh),
        .group_opacity = 1.0,
        .blend_mode = .normal,
        .filters = .{},
        .pixels = try allocator.alloc(u8, @intCast(total_px * 4)),
    };
    defer allocator.free(mask_layer.pixels);
    @memset(mask_layer.pixels, 0);

    var local_clip_arr = [1]ClipEntry{.{ .bounds = buf_bounds, .rounded = null, .local_clip = null }};
    const local_clip_state: ClipState = .{ .stack = local_clip_arr[0..1], .has_complex = false };
    drawTextRun(
        .{ .layer = &mask_layer },
        font_opt,
        cache_opt,
        prefix,
        append_ellipsis,
        start_x + sh.offset_x,
        baseline + sh.offset_y,
        fs,
        layout_mod.Color.white,
        1.0,
        local_clip_state,
        .{},
    );

    var i: usize = 0;
    while (i < total_px) : (i += 1) {
        alpha[i] = mask_layer.pixels[i * 4 + 3];
    }

    box_shadow.blurAlphaSeparable(alpha, scratch, bw, bh, sh.blur_radius, 0);

    var y = vis.y0;
    while (y < vis.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const row = @as(usize, @intCast(y - buf_bounds.y0)) * bw;
        var x = vis.x0;
        while (x < vis.x1) : (x += 1) {
            const a_u8 = alpha[row + @as(usize, @intCast(x - buf_bounds.x0))];
            if (a_u8 == 0) continue;
            var cov = @as(f32, @floatFromInt(a_u8)) / 255.0;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(@as(f32, @floatFromInt(x)) + 0.5, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), sh.color, cov * opacity);
        }
    }
}

/// A bullet for fonts without that glyph, in the middle of the advance `w`.
fn drawBullet(
    target: RenderTarget,
    x: f32,
    baseline: f32,
    w: f32,
    fs: f32,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const size = @max(2.0, fs * 0.35);
    const rect: layout_mod.Rect = .{ .x = x + (w - size) / 2.0, .y = baseline - fs * 0.36 - size / 2.0, .w = size, .h = size };
    const radii = corner_radii.ResolvedCornerRadii.uniform(size / 2.0, size, size);
    if (xf.is_identity) {
        drawRoundedRect(target, rect, radii, color, opacity, clip_state);
    } else {
        drawRoundedRectTransformed(target, rect, radii, color, opacity, clip_state, xf);
    }
}

fn drawTextRun(
    target: RenderTarget,
    font_opt: ?font_mod.Font,
    cache_opt: ?*font_mod.GlyphCache,
    prefix: []const u8,
    append_ellipsis: bool,
    start_x: f32,
    baseline: f32,
    fs: f32,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const segments = [2][]const u8{ prefix, if (append_ellipsis) "..." else "" };

    if (font_opt) |font| {
        if (cache_opt) |cache| {
            const qp_f = std.math.clamp(@round(fs * 4.0), 4.0, 1024.0);
            const qp: u16 = @intFromFloat(qp_f);
            const scale = (@as(f32, @floatFromInt(qp)) * 0.25) / @as(f32, @floatFromInt(font.head.units_per_em));

            var pen_x = start_x;
            var prev_gid: ?u16 = null;
            for (segments) |seg| {
                var i: usize = 0;
                while (i < seg.len) {
                    const cp = nextUtf8Codepoint(seg, &i);
                    const gid = font.glyphIndex(cp);
                    if (prev_gid) |pg| {
                        pen_x += @as(f32, @floatFromInt(font.kerning(pg, gid))) * scale;
                    }
                    if (cache.getOrRasterize(font, .{ .codepoint = cp, .px_size_quarter_pt = qp })) |bmp| {
                        if (cp == box_tree.password_bullet and gid == 0) {
                            drawBullet(target, pen_x, baseline, bmp.advance_x, fs, color, opacity, clip_state, xf);
                        } else if (!bmp.isEmpty()) {
                            const gx0: i32 = @intFromFloat(@round(pen_x + @as(f32, @floatFromInt(bmp.bearing_x))));
                            const gy0: i32 = @intFromFloat(@round(baseline - @as(f32, @floatFromInt(bmp.bearing_y))));
                            if (xf.is_identity) {
                                blitClippedGlyph(target, bmp.*, gx0, gy0, color, opacity, clip_state);
                            } else {
                                blitTransformedGlyph(target, bmp.*, @floatFromInt(gx0), @floatFromInt(gy0), color, opacity, clip_state, xf);
                            }
                        }
                        pen_x += bmp.advance_x;
                    } else |_| {
                        pen_x += fs * 0.6;
                    }
                    prev_gid = gid;
                }
            }
            return;
        }
    }

    const cell_h = @max(7.0, fs * 0.72);
    const scale_y = cell_h / 7.0;
    const cell_w = fs * 0.6;
    const scale_x = (cell_w * 0.82) / 5.0;
    const top_y = baseline - cell_h;

    var pen_x = start_x;
    for (segments) |seg| {
        var i: usize = 0;
        while (i < seg.len) {
            const cp = nextUtf8Codepoint(seg, &i);
            if (cp == box_tree.password_bullet) {
                drawBullet(target, pen_x, baseline, cell_w, fs, color, opacity, clip_state, xf);
                pen_x += cell_w;
                continue;
            }
            const rows = bitmap5x7(cp);
            var ry: usize = 0;
            while (ry < 7) : (ry += 1) {
                const bits = rows[ry];
                if (bits == 0) continue;
                var rx: usize = 0;
                while (rx < 5) : (rx += 1) {
                    const shift: u3 = @intCast(4 - rx);
                    if (((bits >> shift) & 1) == 0) continue;
                    const px_rect: layout_mod.Rect = .{
                        .x = pen_x + @as(f32, @floatFromInt(rx)) * scale_x,
                        .y = top_y + @as(f32, @floatFromInt(ry)) * scale_y,
                        .w = @max(1.0, scale_x),
                        .h = @max(1.0, scale_y),
                    };
                    drawFillRectAny(target, px_rect, color, opacity, clip_state, xf);
                }
            }
            pen_x += cell_w;
        }
    }
}

fn blitClippedGlyph(
    target: RenderTarget,
    glyph: font_mod.Bitmap,
    dst_x: i32,
    dst_y: i32,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    const clip = clip_state.bounds();
    const gw: usize = glyph.width;
    var gy: u32 = 0;
    while (gy < glyph.height) : (gy += 1) {
        const py: i32 = dst_y + @as(i32, @intCast(gy));
        if (py < clip.y0 or py >= clip.y1) continue;
        const py_f = @as(f32, @floatFromInt(py)) + 0.5;
        var gx: u32 = 0;
        while (gx < glyph.width) : (gx += 1) {
            const cov = glyph.pixels[@as(usize, gy) * gw + @as(usize, gx)];
            if (cov == 0) continue;
            const px: i32 = dst_x + @as(i32, @intCast(gx));
            if (px < clip.x0 or px >= clip.x1) continue;
            var final_cov = (@as(f32, @floatFromInt(cov)) / 255.0) * opacity;
            if (clip_state.has_complex) {
                final_cov *= clip_state.coverageAt(@as(f32, @floatFromInt(px)) + 0.5, py_f);
                if (final_cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(px), @intCast(py), color, final_cov);
        }
    }
}

fn blitTransformedGlyph(
    target: RenderTarget,
    glyph: font_mod.Bitmap,
    dst_x: f32,
    dst_y: f32,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    const g_rect: layout_mod.Rect = .{
        .x = dst_x,
        .y = dst_y,
        .w = @floatFromInt(glyph.width),
        .h = @floatFromInt(glyph.height),
    };
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(g_rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const gw: usize = glyph.width;
    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const lx = pt.x - dst_x;
            const ly = pt.y - dst_y;
            if (lx < 0.0 or ly < 0.0 or lx >= g_rect.w or ly >= g_rect.h) continue;
            const gx: u32 = @min(@as(u32, @intFromFloat(@floor(lx))), glyph.width - 1);
            const gy: u32 = @min(@as(u32, @intFromFloat(@floor(ly))), glyph.height - 1);
            const cov = glyph.pixels[@as(usize, gy) * gw + @as(usize, gx)];
            if (cov == 0) continue;
            var final_cov = (@as(f32, @floatFromInt(cov)) / 255.0) * opacity;
            if (clip_state.has_complex) {
                final_cov *= clip_state.coverageAt(px, py);
                if (final_cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), color, final_cov);
        }
    }
}

fn nextUtf8Codepoint(text: []const u8, idx: *usize) u21 {
    const i = idx.*;
    const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
        idx.* = i + 1;
        return 0xFFFD;
    };
    if (i + seq_len > text.len) {
        idx.* = text.len;
        return 0xFFFD;
    }
    const cp = std.unicode.utf8Decode(text[i .. i + seq_len]) catch {
        idx.* = i + 1;
        return 0xFFFD;
    };
    idx.* = i + seq_len;
    return cp;
}
