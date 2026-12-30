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
const text_measurer = @import("text_measurer.zig");
const bitmap_font = @import("bitmap_font.zig");

const Affine2D = @import("transform.zig").Affine2D;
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
const computeAaScale = clip_state_mod.computeAaScale;
const Pen = @import("glyph_paint.zig").Pen;
const bitmap5x7 = bitmap_font.bitmap5x7;

pub const EllipsisPlan = struct {
    prefix_len: usize,
    append_ellipsis: bool,
    rendered_width: f32,
};

/// What a run of text needs to be painted.
const Run = struct {
    /// Null for the simple built-in letters.
    fonts: ?*font_mod.Library,
    font: layout_mod.TextFont,
    text: []const u8,
    /// Where the ellipsis starts, measured from the start of the text.
    ellipsis_x: ?f32,
    x: f32,
    baseline: f32,
    /// The rectangle of the text, and which way it runs there, unless it lies.
    standing: ?struct { rect: layout_mod.Rect, line: layout_mod.WritingMode } = null,

    fn ellipsis(self: *const Run) []const u8 {
        return ellipsisFor(self.fonts);
    }

    fn moved(self: *const Run, dx: f32, dy: f32) Run {
        var to = self.*;
        to.x += dx;
        to.baseline += dy;
        if (to.standing) |*standing| {
            standing.rect.x += dx;
            standing.rect.y += dy;
        }
        return to;
    }
};

/// Turns what is painted in a line that lies into the vertical line in `rect`: x runs along the line
/// from where its text starts, y down from the baseline.
fn turnInto(rect: layout_mod.Rect, line: layout_mod.WritingMode, ascent: f32, xf: TransformEntry) TransformEntry {
    const round = struct {
        fn of(v: f32, whole: bool) f32 {
            return if (whole) @floor(v + 0.5) else v;
        }
    }.of;
    // Letters stand on whole pixels, as they do in other lines.
    const own: Affine2D = if (line == .sideways_lr)
        .{ .a = 0, .b = -1, .c = 1, .d = 0, .e = round(rect.x + ascent, xf.is_identity), .f = rect.bottom() }
    else
        .{ .a = 0, .b = 1, .c = -1, .d = 0, .e = round(rect.right() - ascent, xf.is_identity), .f = rect.y };
    const mat = xf.mat.multiply(own);
    const inv = mat.invert();
    return .{ .mat = mat, .inv = inv, .is_identity = false, .aa_scale = if (inv) |i| computeAaScale(i) else 1 };
}

fn ellipsisFor(fonts: ?*font_mod.Library) []const u8 {
    return if (fonts == null) "..." else "\u{2026}";
}

pub fn planEllipsis(
    measurer: layout_mod.TextMeasurer,
    ellipsis: []const u8,
    text: []const u8,
    start_x: f32,
    font: layout_mod.TextFont,
    full_w: f32,
    max_x_opt: ?f32,
) EllipsisPlan {
    const full: EllipsisPlan = .{ .prefix_len = text.len, .append_ellipsis = false, .rendered_width = full_w };
    const max_x = max_x_opt orelse return full;
    const avail = max_x - start_x;
    if (avail <= 0.0) {
        return .{ .prefix_len = 0, .append_ellipsis = false, .rendered_width = 0.0 };
    }
    if (full_w <= avail + 0.5) return full;
    const ellipsis_w = measurer.measure(ellipsis, font).width;
    const end = measurer.clusterBefore(text, @max(0.0, avail - ellipsis_w) + 0.25, font);
    return .{
        .prefix_len = end,
        .append_ellipsis = true,
        .rendered_width = measurer.clusterX(text, end, font) + ellipsis_w,
    };
}

/// Whether letters of the line in `rect` may touch the clip, however far they
/// stand out of it.
fn mayReach(rect: layout_mod.Rect, size: f32, xf: TransformEntry, clip: IntClip) bool {
    const reach = 2 * size + 2;
    // Negative letter spacing can make the text run backwards.
    const x = @min(rect.x, rect.x + rect.w);
    const grown: layout_mod.Rect = .{ .x = x - reach, .y = rect.y - reach, .w = @abs(rect.w) + 2 * reach, .h = rect.h + 2 * reach };
    return !IntClip.fromRect(xf.mat.transformRectBounds(grown)).intersect(clip).isEmpty();
}

pub fn drawTextEnhanced(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    page: *const page_mod.PageContext,
    cmd: stacking.RenderCommand,
    extra: ?*const page_mod.NodePaintExtra,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) RasterError!void {
    if (cmd.font.size == 0) return;
    if (extra == null or (extra.?.text_shadows.len == 0 and !extra.?.text_decoration.any())) {
        if (!mayReach(cmd.rect, cmd.font.size, xf, clip_state.bounds())) return;
    }
    const fonts: ?*font_mod.Library = if (page.fonts) |f| (if (try f.lineMetrics(cmd.font.id, cmd.font.size) != null) f else null) else null;
    const fs = if (cmd.font.size > 0 and std.math.isFinite(cmd.font.size)) cmd.font.size else 16.0;
    const measurer = page.textMeasurer();
    if (fonts) |f| f.out_of_memory = false;
    const stands = cmd.line.isVertical();
    const length = if (stands) cmd.rect.h else cmd.rect.w;
    const plan = planEllipsis(measurer, ellipsisFor(fonts), cmd.text, cmd.rect.x, cmd.font, length, cmd.ellipsis_max_x);
    if (plan.prefix_len == 0 and !plan.append_ellipsis) return;
    var font = cmd.font;
    font.size = fs;
    const run: Run = .{
        .fonts = fonts,
        .font = font,
        .text = cmd.text[0..plan.prefix_len],
        .ellipsis_x = if (plan.append_ellipsis) measurer.clusterX(cmd.text, plan.prefix_len, cmd.font) else null,
        .x = cmd.rect.x,
        .baseline = cmd.baseline,
        .standing = if (stands) .{ .rect = cmd.rect, .line = cmd.line } else null,
    };

    if (fonts) |f| try f.checkMemory();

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
                    try drawTextRun(target, run.moved(sh.offset_x, sh.offset_y), sh.color, opacity, clip_state, xf);
                } else {
                    try drawBlurredTextShadow(allocator, target, run, plan.rendered_width, sh, opacity, clip_state);
                }
            }
        }
    }

    // 2. Paint primary text glyphs.
    try drawTextRun(target, run, cmd.color, opacity, clip_state, xf);

    // 3. Paint text-decoration lines (underline, line-through, overline).
    if (extra) |ex| {
        if (ex.text_decoration.any() and plan.rendered_width > 0.0) {
            const at: layout_mod.Rect = if (stands) .{} else cmd.rect;
            const baseline = cmd.decoration_drop + if (stands) 0 else cmd.baseline;
            const line_xf = if (stands) turnInto(cmd.rect, cmd.line, ascentOf(measurer, font), xf) else xf;
            const td = ex.text_decoration;
            const dec_color = td.color orelse cmd.color;
            if (dec_color.a > 0) {
                const thick = if (td.thickness > 0.0) td.thickness else @max(1.0, fs / 14.0);
                if (td.underline) {
                    const y_pos = baseline + @max(1.0, fs * 0.12);
                    drawFillRectAny(target, .{ .x = at.x, .y = y_pos, .w = plan.rendered_width, .h = thick }, dec_color, opacity, clip_state, line_xf);
                }
                if (td.line_through) {
                    const y_pos = baseline - fs * 0.30;
                    drawFillRectAny(target, .{ .x = at.x, .y = y_pos, .w = plan.rendered_width, .h = thick }, dec_color, opacity, clip_state, line_xf);
                }
                if (td.overline) {
                    const y_pos = baseline - fs * 0.80;
                    drawFillRectAny(target, .{ .x = at.x, .y = y_pos, .w = plan.rendered_width, .h = thick }, dec_color, opacity, clip_state, line_xf);
                }
            }
        }
    }
}

fn drawBlurredTextShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    run: Run,
    rendered_w: f32,
    sh: text_paint_style.TextShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    const pad: i32 = @as(i32, @intFromFloat(@ceil(sh.blur_radius * 1.5))) + 2;
    const fs = run.font.size;
    const text_box: layout_mod.Rect = .{
        .x = run.x + sh.offset_x,
        .y = run.baseline - fs + sh.offset_y,
        .w = @max(1.0, rendered_w) + fs * 0.25,
        .h = fs * 1.4,
    };
    const standing_box: ?layout_mod.Rect = if (run.standing) |s| .{ .x = s.rect.x + sh.offset_x - fs * 0.25, .y = s.rect.y + sh.offset_y, .w = s.rect.w + fs * 0.5, .h = s.rect.h + fs * 0.25 } else null;
    const vis = IntClip.fromRect(standing_box orelse text_box).expand(pad).intersect(clip_state.bounds());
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
    try drawTextRun(.{ .layer = &mask_layer }, run.moved(sh.offset_x, sh.offset_y), layout_mod.Color.white, 1.0, local_clip_state, .{});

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

fn ascentOf(measurer: layout_mod.TextMeasurer, font: layout_mod.TextFont) f32 {
    return measurer.measure("", font).ascent;
}

/// Draws a vertical line: stretches of letters that lie on their side, and upright ones one by one.
fn drawStandingRun(target: RenderTarget, run: Run, color: layout_mod.Color, opacity: f32, clip_state: ClipState, xf: TransformEntry) RasterError!void {
    const rect = run.standing.?.rect;
    const measurer = text_measurer.of(run.fonts);
    const metrics = measurer.measure("", run.font);
    const turned = turnInto(rect, run.standing.?.line, metrics.ascent, xf);
    var part = run;
    part.standing = null;
    part.font.letters = .along;
    var stretches: text_measurer.Stretches = .{ .text = run.text, .letters = run.font.letters };
    var along: f32 = 0;
    while (stretches.next()) |stretch| {
        if (!stretch.upright) {
            part.text = stretch.text;
            part.x = along;
            part.baseline = 0;
            try drawTextRun(target, part, color, opacity, clip_state, turned);
            along += measurer.measure(stretch.text, part.font).width;
            continue;
        }
        // Shape once to find cluster boundaries. Like standingCluster, a
        // letter and all its joined marks advance by one line of type.
        var glyphs = if (run.fonts) |fonts| text_measurer.shaper(fonts, stretch.text, part.font) else null;
        var at: usize = 0;
        while (at < stretch.text.len) {
            var end = at;
            const advance = if (glyphs) |*shaped| advance: {
                end = while (try shaped.next()) |glyph| {
                    if (!glyph.joined and glyph.start > at) break glyph.start;
                } else stretch.text.len;
                break :advance metrics.ascent + metrics.descent + run.font.spacingAfter(stretch.text[at]);
            } else advance: {
                _ = nextUtf8Codepoint(stretch.text, &end);
                break :advance measurer.measure(stretch.text[at..end], run.font).width;
            };
            part.text = stretch.text[at..end];
            const width = measurer.measure(part.text, part.font).width - part.font.spacingAfter(part.text[0]);
            part.x = rect.x + (rect.w - width) / 2;
            part.baseline = rect.y + along + metrics.ascent;
            try drawTextRun(target, part, color, opacity, clip_state, xf);
            along += advance;
            at = end;
        }
    }
}

const bullet_text = &std.unicode.utf8EncodeComptime(box_tree.password_bullet);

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
    run: Run,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) RasterError!void {
    if (run.standing != null) return drawStandingRun(target, run, color, opacity, clip_state, xf);
    const fs = run.font.size;
    if (run.fonts) |fonts| {
        if (std.mem.find(u8, run.text, bullet_text) != null) {
            var letters = text_measurer.shaper(fonts, run.text, run.font);
            while (try letters.next()) |g| if (g.glyph == 0 and std.mem.eql(u8, run.text[g.start..g.end], bullet_text)) {
                drawBullet(target, run.x + g.x, run.baseline, g.advance, fs, color, opacity, clip_state, xf);
            };
        }
        var pen: Pen = .init(fonts, target, &clip_state, &xf, color, opacity);
        pen.optional = bullet_text;
        var glyphs = text_measurer.shaper(fonts, run.text, run.font);
        try pen.draw(&glyphs, run.x, run.baseline, fs);
        if (run.ellipsis_x) |x| {
            glyphs = text_measurer.shaper(fonts, run.ellipsis(), run.font);
            try pen.draw(&glyphs, run.x + x, run.baseline, fs);
        }
        return;
    }

    const baseline = run.baseline;
    const segments = [2][]const u8{ run.text, if (run.ellipsis_x != null) run.ellipsis() else "" };
    const cell_h = @max(7.0, fs * 0.72);
    const scale_y = cell_h / 7.0;
    const cell_w = fs * 0.6;
    const scale_x = (cell_w * 0.82) / 5.0;
    const top_y = baseline - cell_h;

    var pen_x = run.x;
    for (segments) |seg| {
        var i: usize = 0;
        while (i < seg.len) {
            const cp = nextUtf8Codepoint(seg, &i);
            if (cp == box_tree.password_bullet) {
                drawBullet(target, pen_x, baseline, cell_w, fs, color, opacity, clip_state, xf);
                pen_x += cell_w + run.font.spacingAfter(cp);
                continue;
            }
            const clip = clip_state.bounds();
            const outside = xf.is_identity and
                (pen_x + cell_w + 2 < @as(f32, @floatFromInt(clip.x0)) or pen_x > @as(f32, @floatFromInt(clip.x1)));
            const rows = if (outside) @as([7]u8, @splat(0)) else bitmap5x7(cp);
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
            pen_x += cell_w + run.font.spacingAfter(cp);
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
