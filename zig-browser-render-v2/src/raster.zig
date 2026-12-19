const std = @import("std");
const font_v1 = @import("font_v1");
const layout_v2 = @import("layout_v2");
const pipeline = @import("pipeline.zig");

pub const max_clip_depth: usize = 128;
pub const max_opacity_depth: usize = 128;

pub const RasterError = error{
    InvalidDimensions,
    OutOfMemory,
};

pub const Framebuffer = struct {
    allocator: std.mem.Allocator,
    width: u32,
    height: u32,
    pixels: []u8,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32) RasterError!Framebuffer {
        if (width == 0 or height == 0 or
            width > pipeline.max_viewport_dim or height > pipeline.max_viewport_dim)
        {
            return error.InvalidDimensions;
        }
        const count: u64 = @as(u64, width) * @as(u64, height);
        if (count > pipeline.max_viewport_pixels) return error.InvalidDimensions;
        const pixels = try allocator.alloc(u8, @intCast(count * 4));
        @memset(pixels, 0);
        return .{
            .allocator = allocator,
            .width = width,
            .height = height,
            .pixels = pixels,
        };
    }

    pub fn deinit(self: *Framebuffer) void {
        self.allocator.free(self.pixels);
        self.* = undefined;
    }

    pub fn clear(self: *Framebuffer, color: layout_v2.Color) void {
        var i: usize = 0;
        while (i < self.pixels.len) : (i += 4) {
            self.pixels[i] = color.r;
            self.pixels[i + 1] = color.g;
            self.pixels[i + 2] = color.b;
            self.pixels[i + 3] = color.a;
        }
    }

    pub fn getPixel(self: *const Framebuffer, x: u32, y: u32) layout_v2.Color {
        if (x >= self.width or y >= self.height) return layout_v2.Color.transparent;
        const off = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return .{
            .r = self.pixels[off],
            .g = self.pixels[off + 1],
            .b = self.pixels[off + 2],
            .a = self.pixels[off + 3],
        };
    }

    pub fn blendPixel(self: *Framebuffer, x: u32, y: u32, color: layout_v2.Color, coverage: f32) void {
        if (x >= self.width or y >= self.height or coverage <= 0.0) return;
        const sa = (@as(f32, @floatFromInt(color.a)) / 255.0) * std.math.clamp(coverage, 0.0, 1.0);
        if (sa <= 0.0) return;
        const off = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        if (sa >= 0.999) {
            self.pixels[off] = color.r;
            self.pixels[off + 1] = color.g;
            self.pixels[off + 2] = color.b;
            self.pixels[off + 3] = 255;
            return;
        }
        const inv = 1.0 - sa;
        const dr: f32 = @floatFromInt(self.pixels[off]);
        const dg: f32 = @floatFromInt(self.pixels[off + 1]);
        const db: f32 = @floatFromInt(self.pixels[off + 2]);
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const out_a = sa + da * inv;
        self.pixels[off] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(color.r)) * sa + dr * inv, 0.0, 255.0)));
        self.pixels[off + 1] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(color.g)) * sa + dg * inv, 0.0, 255.0)));
        self.pixels[off + 2] = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(color.b)) * sa + db * inv, 0.0, 255.0)));
        self.pixels[off + 3] = @intFromFloat(@round(std.math.clamp(out_a * 255.0, 0.0, 255.0)));
    }
};

const IntClip = struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,

    fn full(w: u32, h: u32) IntClip {
        return .{ .x0 = 0, .y0 = 0, .x1 = @intCast(w), .y1 = @intCast(h) };
    }

    fn fromRect(r: layout_v2.Rect) IntClip {
        const x0: i32 = @intFromFloat(@floor(std.math.clamp(r.x, -1e6, 1e6)));
        const y0: i32 = @intFromFloat(@floor(std.math.clamp(r.y, -1e6, 1e6)));
        const x1: i32 = @intFromFloat(@ceil(std.math.clamp(r.x + r.w, -1e6, 1e6)));
        const y1: i32 = @intFromFloat(@ceil(std.math.clamp(r.y + r.h, -1e6, 1e6)));
        return .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 };
    }

    fn intersect(self: IntClip, other: IntClip) IntClip {
        return .{
            .x0 = @max(self.x0, other.x0),
            .y0 = @max(self.y0, other.y0),
            .x1 = @min(self.x1, other.x1),
            .y1 = @min(self.y1, other.y1),
        };
    }

    fn isEmpty(self: IntClip) bool {
        return self.x1 <= self.x0 or self.y1 <= self.y0;
    }
};

/// Software-rasterizes `page.display_list` into `fb`.
pub fn rasterize(
    page: *const pipeline.PageContext,
    fb: *Framebuffer,
    clear_color: layout_v2.Color,
) RasterError!void {
    fb.clear(clear_color);

    var clip_stack: [max_clip_depth]IntClip = undefined;
    var clip_len: usize = 1;
    clip_stack[0] = IntClip.full(fb.width, fb.height);

    var opacity_stack: [max_opacity_depth]f32 = undefined;
    var opacity_len: usize = 1;
    opacity_stack[0] = 1.0;

    var glyph_cache: ?font_v1.GlyphCache = null;
    defer if (glyph_cache) |*gc| gc.deinit();
    if (page.font != null) {
        glyph_cache = font_v1.GlyphCache.init(fb.allocator, 512, 4 * 1024 * 1024) catch null;
    }

    for (page.display_list.commands.items) |cmd| {
        const clip = clip_stack[clip_len - 1];
        const cur_opacity = opacity_stack[opacity_len - 1];

        switch (cmd.kind) {
            .push_clip => {
                const next = clip.intersect(IntClip.fromRect(cmd.rect));
                if (clip_len < max_clip_depth) {
                    clip_stack[clip_len] = next;
                    clip_len += 1;
                }
            },
            .pop_clip => {
                if (clip_len > 1) clip_len -= 1;
            },
            .push_opacity => {
                const next_op = cur_opacity * std.math.clamp(cmd.opacity, 0.0, 1.0);
                if (opacity_len < max_opacity_depth) {
                    opacity_stack[opacity_len] = next_op;
                    opacity_len += 1;
                }
            },
            .pop_opacity => {
                if (opacity_len > 1) opacity_len -= 1;
            },
            .fill_rect => {
                if (!clip.isEmpty() and cur_opacity > 0) {
                    drawFillRect(fb, cmd.rect, cmd.color, cur_opacity, clip);
                }
            },
            .rounded_rect => {
                if (!clip.isEmpty() and cur_opacity > 0) {
                    drawRoundedRect(fb, cmd.rect, cmd.radius, cmd.color, cur_opacity, clip);
                }
            },
            .stroke_rect => {
                if (!clip.isEmpty() and cur_opacity > 0) {
                    drawStrokeRect(fb, cmd.rect, cmd.stroke_width, cmd.radius, cmd.color, cur_opacity, clip);
                }
            },
            .draw_text => {
                if (!clip.isEmpty() and cur_opacity > 0 and cmd.text.len > 0) {
                    drawText(fb, page.font, if (glyph_cache) |*gc| gc else null, cmd, cur_opacity, clip);
                }
            },
            .draw_image => {
                if (!clip.isEmpty() and cur_opacity > 0 and cmd.image_id > 0) {
                    if (page.findImage(cmd.image_id)) |img| {
                        drawImage(fb, img, cmd.rect, cur_opacity, clip);
                    }
                }
            },
        }
    }
}

fn drawFillRect(
    fb: *Framebuffer,
    rect: layout_v2.Rect,
    color: layout_v2.Color,
    opacity: f32,
    clip: IntClip,
) void {
    const bounds = IntClip.fromRect(rect).intersect(clip);
    if (bounds.isEmpty()) return;

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            fb.blendPixel(@intCast(x), @intCast(y), color, opacity);
        }
    }
}

fn roundedRectSdf(px: f32, py: f32, rect: layout_v2.Rect, radius: f32) f32 {
    const half_w = rect.w * 0.5;
    const half_h = rect.h * 0.5;
    const r = @min(radius, @min(half_w, half_h));
    const cx = rect.x + half_w;
    const cy = rect.y + half_h;
    const dx = @abs(px - cx) - (half_w - r);
    const dy = @abs(py - cy) - (half_h - r);
    const ox = @max(dx, 0.0);
    const oy = @max(dy, 0.0);
    return @sqrt(ox * ox + oy * oy) + @min(@max(dx, dy), 0.0) - r;
}

fn drawRoundedRect(
    fb: *Framebuffer,
    rect: layout_v2.Rect,
    radius: f32,
    color: layout_v2.Color,
    opacity: f32,
    clip: IntClip,
) void {
    if (radius <= 0.0) {
        drawFillRect(fb, rect, color, opacity, clip);
        return;
    }
    const bounds = IntClip.fromRect(rect).intersect(clip);
    if (bounds.isEmpty()) return;

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const d = roundedRectSdf(px, py, rect, radius);
            const cov = std.math.clamp(0.5 - d, 0.0, 1.0);
            if (cov > 0.0) {
                fb.blendPixel(@intCast(x), @intCast(y), color, cov * opacity);
            }
        }
    }
}

fn drawStrokeRect(
    fb: *Framebuffer,
    rect: layout_v2.Rect,
    stroke_width: f32,
    radius: f32,
    color: layout_v2.Color,
    opacity: f32,
    clip: IntClip,
) void {
    const sw = @max(1.0, stroke_width);
    if (radius <= 0.0) {
        // 4 crisp edge rects without double-blending corners.
        drawFillRect(fb, .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = @min(sw, rect.h) }, color, opacity, clip);
        if (rect.h > sw) {
            drawFillRect(fb, .{ .x = rect.x, .y = rect.y + rect.h - sw, .w = rect.w, .h = @min(sw, rect.h - sw) }, color, opacity, clip);
        }
        const mid_h = @max(0.0, rect.h - 2.0 * sw);
        if (mid_h > 0) {
            drawFillRect(fb, .{ .x = rect.x, .y = rect.y + sw, .w = @min(sw, rect.w), .h = mid_h }, color, opacity, clip);
            if (rect.w > sw) {
                drawFillRect(fb, .{ .x = rect.x + rect.w - sw, .y = rect.y + sw, .w = @min(sw, rect.w - sw), .h = mid_h }, color, opacity, clip);
            }
        }
        return;
    }

    const bounds = IntClip.fromRect(rect).intersect(clip);
    if (bounds.isEmpty()) return;
    const inner: layout_v2.Rect = .{
        .x = rect.x + sw,
        .y = rect.y + sw,
        .w = @max(0.0, rect.w - 2.0 * sw),
        .h = @max(0.0, rect.h - 2.0 * sw),
    };
    const inner_r = @max(0.0, radius - sw);

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const d_out = roundedRectSdf(px, py, rect, radius);
            const cov_out = std.math.clamp(0.5 - d_out, 0.0, 1.0);
            if (cov_out <= 0.0) continue;
            const cov_in = if (inner.w > 0 and inner.h > 0)
                std.math.clamp(0.5 - roundedRectSdf(px, py, inner, inner_r), 0.0, 1.0)
            else
                0.0;
            const cov = @max(0.0, cov_out - cov_in);
            if (cov > 0.0) {
                fb.blendPixel(@intCast(x), @intCast(y), color, cov * opacity);
            }
        }
    }
}

fn drawImage(
    fb: *Framebuffer,
    img: *const pipeline.DecodedImage,
    rect: layout_v2.Rect,
    opacity: f32,
    clip: IntClip,
) void {
    if (img.width == 0 or img.height == 0 or rect.w <= 0 or rect.h <= 0) return;
    const bounds = IntClip.fromRect(rect).intersect(clip);
    if (bounds.isEmpty()) return;

    const sw_f: f32 = @floatFromInt(img.width);
    const sh_f: f32 = @floatFromInt(img.height);

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const v = ((@as(f32, @floatFromInt(y)) + 0.5) - rect.y) / rect.h;
        const sy_f = std.math.clamp(v * sh_f - 0.5, 0.0, sh_f - 1.0);
        const sy0: u32 = @intFromFloat(@floor(sy_f));
        const sy1: u32 = @min(sy0 + 1, img.height - 1);
        const fy = sy_f - @as(f32, @floatFromInt(sy0));

        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const u = ((@as(f32, @floatFromInt(x)) + 0.5) - rect.x) / rect.w;
            const sx_f = std.math.clamp(u * sw_f - 0.5, 0.0, sw_f - 1.0);
            const sx0: u32 = @intFromFloat(@floor(sx_f));
            const sx1: u32 = @min(sx0 + 1, img.width - 1);
            const fx = sx_f - @as(f32, @floatFromInt(sx0));

            const c00 = sampleImg(img, sx0, sy0);
            const c10 = sampleImg(img, sx1, sy0);
            const c01 = sampleImg(img, sx0, sy1);
            const c11 = sampleImg(img, sx1, sy1);

            const col = bilerpColor(c00, c10, c01, c11, fx, fy);
            if (col.a > 0) {
                fb.blendPixel(@intCast(x), @intCast(y), col, opacity);
            }
        }
    }
}

fn sampleImg(img: *const pipeline.DecodedImage, x: u32, y: u32) layout_v2.Color {
    const off = (@as(usize, y) * @as(usize, img.width) + @as(usize, x)) * 4;
    if (off + 4 > img.pixels.len) return layout_v2.Color.transparent;
    return .{
        .r = img.pixels[off],
        .g = img.pixels[off + 1],
        .b = img.pixels[off + 2],
        .a = img.pixels[off + 3],
    };
}

fn bilerpColor(
    c00: layout_v2.Color,
    c10: layout_v2.Color,
    c01: layout_v2.Color,
    c11: layout_v2.Color,
    fx: f32,
    fy: f32,
) layout_v2.Color {
    const w00 = (1.0 - fx) * (1.0 - fy);
    const w10 = fx * (1.0 - fy);
    const w01 = (1.0 - fx) * fy;
    const w11 = fx * fy;
    return .{
        .r = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(c00.r)) * w00 + @as(f32, @floatFromInt(c10.r)) * w10 + @as(f32, @floatFromInt(c01.r)) * w01 + @as(f32, @floatFromInt(c11.r)) * w11, 0.0, 255.0))),
        .g = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(c00.g)) * w00 + @as(f32, @floatFromInt(c10.g)) * w10 + @as(f32, @floatFromInt(c01.g)) * w01 + @as(f32, @floatFromInt(c11.g)) * w11, 0.0, 255.0))),
        .b = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(c00.b)) * w00 + @as(f32, @floatFromInt(c10.b)) * w10 + @as(f32, @floatFromInt(c01.b)) * w01 + @as(f32, @floatFromInt(c11.b)) * w11, 0.0, 255.0))),
        .a = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(c00.a)) * w00 + @as(f32, @floatFromInt(c10.a)) * w10 + @as(f32, @floatFromInt(c01.a)) * w01 + @as(f32, @floatFromInt(c11.a)) * w11, 0.0, 255.0))),
    };
}

fn drawText(
    fb: *Framebuffer,
    font_opt: ?font_v1.Font,
    cache_opt: ?*font_v1.GlyphCache,
    cmd: layout_v2.DisplayCommand,
    opacity: f32,
    clip: IntClip,
) void {
    const fs = if (cmd.font_size > 0 and std.math.isFinite(cmd.font_size)) cmd.font_size else 16.0;

    if (font_opt) |font| {
        if (cache_opt) |cache| {
            const qp_f = std.math.clamp(@round(fs * 4.0), 4.0, 1024.0);
            const qp: u16 = @intFromFloat(qp_f);
            const scale = (@as(f32, @floatFromInt(qp)) * 0.25) / @as(f32, @floatFromInt(font.head.units_per_em));

            var pen_x = cmd.rect.x;
            var prev_gid: ?u16 = null;
            var i: usize = 0;
            while (i < cmd.text.len) {
                const cp = nextUtf8Codepoint(cmd.text, &i);
                const gid = font.glyphIndex(cp);
                if (prev_gid) |pg| {
                    pen_x += @as(f32, @floatFromInt(font.kerning(pg, gid))) * scale;
                }
                if (cache.getOrRasterize(font, .{ .codepoint = cp, .px_size_quarter_pt = qp })) |bmp| {
                    if (!bmp.isEmpty()) {
                        const gx0: i32 = @intFromFloat(@round(pen_x + @as(f32, @floatFromInt(bmp.bearing_x))));
                        const gy0: i32 = @intFromFloat(@round(cmd.baseline - @as(f32, @floatFromInt(bmp.bearing_y))));
                        blitClippedGlyph(fb, bmp.*, gx0, gy0, cmd.color, opacity, clip);
                    }
                    pen_x += bmp.advance_x;
                } else |_| {
                    pen_x += fs * 0.6;
                }
                prev_gid = gid;
            }
            return;
        }
    }

    // Crisp scaled 5x7 ASCII bitmap fallback when no TTF font is supplied.
    const cell_h = @max(7.0, fs * 0.72);
    const scale_y = cell_h / 7.0;
    const cell_w = fs * 0.6;
    const scale_x = (cell_w * 0.82) / 5.0;
    const top_y = cmd.baseline - cell_h;

    var pen_x = cmd.rect.x;
    var i: usize = 0;
    while (i < cmd.text.len) {
        const cp = nextUtf8Codepoint(cmd.text, &i);
        const rows = bitmap5x7(cp);
        var ry: usize = 0;
        while (ry < 7) : (ry += 1) {
            const bits = rows[ry];
            if (bits == 0) continue;
            var rx: usize = 0;
            while (rx < 5) : (rx += 1) {
                const shift: u3 = @intCast(4 - rx);
                if (((bits >> shift) & 1) == 0) continue;
                const px_rect: layout_v2.Rect = .{
                    .x = pen_x + @as(f32, @floatFromInt(rx)) * scale_x,
                    .y = top_y + @as(f32, @floatFromInt(ry)) * scale_y,
                    .w = @max(1.0, scale_x),
                    .h = @max(1.0, scale_y),
                };
                drawFillRect(fb, px_rect, cmd.color, opacity, clip);
            }
        }
        pen_x += cell_w;
    }
}

fn blitClippedGlyph(
    fb: *Framebuffer,
    glyph: font_v1.Bitmap,
    dst_x: i32,
    dst_y: i32,
    color: layout_v2.Color,
    opacity: f32,
    clip: IntClip,
) void {
    const gw: usize = glyph.width;
    var gy: u32 = 0;
    while (gy < glyph.height) : (gy += 1) {
        const py: i32 = dst_y + @as(i32, @intCast(gy));
        if (py < clip.y0 or py >= clip.y1) continue;
        var gx: u32 = 0;
        while (gx < glyph.width) : (gx += 1) {
            const cov = glyph.pixels[@as(usize, gy) * gw + @as(usize, gx)];
            if (cov == 0) continue;
            const px: i32 = dst_x + @as(i32, @intCast(gx));
            if (px < clip.x0 or px >= clip.x1) continue;
            fb.blendPixel(@intCast(px), @intCast(py), color, (@as(f32, @floatFromInt(cov)) / 255.0) * opacity);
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

/// Minimal 5x7 bitmap glyphs for printable ASCII (uppercase folded + digits/punctuation).
fn bitmap5x7(cp: u21) [7]u8 {
    if (cp == ' ') return .{ 0, 0, 0, 0, 0, 0, 0 };
    const ch: u8 = if (cp >= 'a' and cp <= 'z')
        @intCast(cp - 32)
    else if (cp >= 33 and cp <= 126)
        @intCast(cp)
    else
        '?';

    return switch (ch) {
        'A' => .{ 0b01110, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001 },
        'B' => .{ 0b11110, 0b10001, 0b10001, 0b11110, 0b10001, 0b10001, 0b11110 },
        'C' => .{ 0b01110, 0b10001, 0b10000, 0b10000, 0b10000, 0b10001, 0b01110 },
        'D' => .{ 0b11100, 0b10010, 0b10001, 0b10001, 0b10001, 0b10010, 0b11100 },
        'E' => .{ 0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b11111 },
        'F' => .{ 0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b10000 },
        'G' => .{ 0b01110, 0b10001, 0b10000, 0b10111, 0b10001, 0b10001, 0b01111 },
        'H' => .{ 0b10001, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001 },
        'I' => .{ 0b01110, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110 },
        'J' => .{ 0b00111, 0b00010, 0b00010, 0b00010, 0b10010, 0b10010, 0b01100 },
        'K' => .{ 0b10001, 0b10010, 0b10100, 0b11000, 0b10100, 0b10010, 0b10001 },
        'L' => .{ 0b10000, 0b10000, 0b10000, 0b10000, 0b10000, 0b10000, 0b11111 },
        'M' => .{ 0b10001, 0b11011, 0b10101, 0b10101, 0b10001, 0b10001, 0b10001 },
        'N' => .{ 0b10001, 0b11001, 0b10101, 0b10011, 0b10001, 0b10001, 0b10001 },
        'O' => .{ 0b01110, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110 },
        'P' => .{ 0b11110, 0b10001, 0b10001, 0b11110, 0b10000, 0b10000, 0b10000 },
        'Q' => .{ 0b01110, 0b10001, 0b10001, 0b10001, 0b10101, 0b10010, 0b01101 },
        'R' => .{ 0b11110, 0b10001, 0b10001, 0b11110, 0b10100, 0b10010, 0b10001 },
        'S' => .{ 0b01111, 0b10000, 0b10000, 0b01110, 0b00001, 0b00001, 0b11110 },
        'T' => .{ 0b11111, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100 },
        'U' => .{ 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110 },
        'V' => .{ 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01010, 0b00100 },
        'W' => .{ 0b10001, 0b10001, 0b10001, 0b10101, 0b10101, 0b11011, 0b10001 },
        'X' => .{ 0b10001, 0b10001, 0b01010, 0b00100, 0b01010, 0b10001, 0b10001 },
        'Y' => .{ 0b10001, 0b10001, 0b01010, 0b00100, 0b00100, 0b00100, 0b00100 },
        'Z' => .{ 0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b10000, 0b11111 },
        '0' => .{ 0b01110, 0b10011, 0b10101, 0b10101, 0b11001, 0b10001, 0b01110 },
        '1' => .{ 0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110 },
        '2' => .{ 0b01110, 0b10001, 0b00001, 0b00110, 0b01000, 0b10000, 0b11111 },
        '3' => .{ 0b11110, 0b00001, 0b00001, 0b01110, 0b00001, 0b00001, 0b11110 },
        '4' => .{ 0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010 },
        '5' => .{ 0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110 },
        '6' => .{ 0b01110, 0b10000, 0b11110, 0b10001, 0b10001, 0b10001, 0b01110 },
        '7' => .{ 0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000 },
        '8' => .{ 0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110 },
        '9' => .{ 0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00001, 0b01110 },
        '.' => .{ 0b00000, 0b00000, 0b00000, 0b00000, 0b00000, 0b01100, 0b01100 },
        ',' => .{ 0b00000, 0b00000, 0b00000, 0b00000, 0b00100, 0b00100, 0b01000 },
        ':' => .{ 0b00000, 0b00100, 0b00100, 0b00000, 0b00100, 0b00100, 0b00000 },
        '-' => .{ 0b00000, 0b00000, 0b00000, 0b11111, 0b00000, 0b00000, 0b00000 },
        '/' => .{ 0b00001, 0b00010, 0b00010, 0b00100, 0b01000, 0b01000, 0b10000 },
        '!' => .{ 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b00000, 0b00100 },
        else => .{ 0b11111, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b11111 },
    };
}
