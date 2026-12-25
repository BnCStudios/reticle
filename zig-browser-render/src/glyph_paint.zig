//! Puts glyph masks on the page.

const std = @import("std");
const font_mod = @import("font");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const clip_state_mod = @import("clip_state.zig");
const pixel_ops = @import("pixel_ops.zig");
const page = @import("page.zig");

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const IntClip = clip_state_mod.IntClip;
const TransformEntry = clip_state_mod.TransformEntry;
const Library = font_mod.Library;

pub const Pen = struct {
    fonts: *Library,
    target: RenderTarget,
    clip_state: *const ClipState,
    clip: IntClip,
    xf: *const TransformEntry,
    /// Premultiplied.
    color: pixel_ops.Rgba,
    /// Coverage as this colour needs it.
    contrast: *const [256]u8,
    /// A character that is left out when the font lacks it.
    optional: []const u8 = "",

    pub fn init(
        fonts: *Library,
        target: RenderTarget,
        clip_state: *const ClipState,
        xf: *const TransformEntry,
        color: layout_mod.Color,
        opacity: f32,
    ) Pen {
        return .{
            .fonts = fonts,
            .target = target,
            .clip_state = clip_state,
            .clip = clip_state.bounds(),
            .xf = xf,
            .color = pixel_ops.premultiplyScaled(color, opacity),
            .contrast = fonts.contrast.forColor(color.r, color.g, color.b),
        };
    }

    /// Draws glyphs whose text starts at `x`.
    pub fn draw(self: *const Pen, glyphs: *font_mod.shaper.Shaper, x: f32, baseline: f32, size: f32) error{OutOfMemory}!void {
        if (self.color[3] == 0) return;
        const scale = self.uniformScale() orelse return self.drawTurned(glyphs, x, baseline, size);
        const start = self.xf.mat.apply(x, baseline);
        // How large a glyph is, and how far it may stand out of its place.
        const reach = size * scale;
        const y = @floor(start.y + 0.5);
        if (!(y + 2 * reach > @as(f32, @floatFromInt(self.clip.y0)) and y - 2 * reach < @as(f32, @floatFromInt(self.clip.y1)))) return;
        const left = @as(f32, @floatFromInt(self.clip.x0)) - reach;
        const right = @as(f32, @floatFromInt(self.clip.x1)) + reach;
        const from_right = try rightEnd(glyphs);
        // How much narrower than its glyph a place may be. Text may then run backwards.
        const tighter = @max(0, -glyphs.letter_spacing) + @max(0, -glyphs.word_spacing);
        while (try glyphs.next()) |glyph| {
            // Glyphs are drawn for four places within a pixel, or for one.
            const at = start.x + placeOf(glyph, from_right) * scale + @as(f32, if (glyph.use.whole) 0.5 else 0.125);
            if (!(at < right)) {
                if (from_right == null and tighter == 0) return else continue;
            }
            if (!self.shows(glyphs, glyph) or !(at + (glyph.advance + tighter) * scale > left)) continue;
            const pixel = @floor(at);
            const offset: u2 = if (glyph.use.whole) 0 else @intFromFloat(@floor((at - pixel) * 4));
            const mask = try self.fonts.mask(glyph.use, glyph.glyph, reach, offset);
            self.put(mask, std.math.lossyCast(i32, pixel), std.math.lossyCast(i32, y));
        }
    }

    /// Where text from right to left starts, measured from its left end.
    fn rightEnd(glyphs: *const font_mod.shaper.Shaper) error{OutOfMemory}!?f32 {
        if (!glyphs.rtl) return null;
        var ahead = glyphs.*;
        while (try ahead.next()) |_| {}
        return ahead.x;
    }

    fn placeOf(glyph: font_mod.Glyph, from_right: ?f32) f32 {
        return if (from_right) |end| end - glyph.x - glyph.advance else glyph.x;
    }

    fn shows(self: *const Pen, glyphs: *const font_mod.shaper.Shaper, glyph: font_mod.Glyph) bool {
        return glyph.visible and !(glyph.glyph == 0 and std.mem.eql(u8, glyphs.text[glyph.start..glyph.end], self.optional));
    }

    /// Null for transforms that do more than to move and to scale.
    fn uniformScale(self: *const Pen) ?f32 {
        const m = self.xf.mat;
        return if (m.b == 0 and m.c == 0 and m.a == m.d and m.a > 0) m.a else null;
    }

    fn put(self: *const Pen, mask: *const font_mod.Mask, origin_x: i32, origin_y: i32) void {
        const x0 = origin_x +| mask.x;
        const y0 = origin_y +| mask.y;
        const width: i32 = @intCast(mask.width);
        const first = @max(y0, self.clip.y0);
        const last = @min(y0 +| @as(i32, @intCast(mask.height)), self.clip.y1);
        var y = first;
        while (y < last) : (y += 1) {
            const span = self.target.span(y, @max(x0, self.clip.x0), @min(x0 +| width, self.clip.x1)) orelse continue;
            const row = @as(usize, @intCast(y - y0)) * mask.width + @as(usize, @intCast(span.x0 - x0));
            const coverage = mask.pixels[row..][0..span.len()];
            if (self.clip_state.has_complex) {
                var buffer: [page.max_viewport_dim]u8 = undefined;
                const clipped = buffer[0..coverage.len];
                for (clipped, coverage) |*to, from| to.* = self.contrast[from];
                self.clip_state.applyRow(y, span.x0, clipped);
                for (clipped, 0..) |c, i| if (c != 0) span.store(i, pixel_ops.overText(self.color, span.load(i), c));
            } else for (coverage, 0..) |c, i| {
                if (c != 0) span.store(i, pixel_ops.overText(self.color, span.load(i), self.contrast[c]));
            }
        }
    }

    fn drawTurned(self: *const Pen, glyphs: *font_mod.shaper.Shaper, x: f32, baseline: f32, size: f32) error{OutOfMemory}!void {
        const from_right = try rightEnd(glyphs);
        while (try glyphs.next()) |glyph| {
            if (!self.shows(glyphs, glyph)) continue;
            const mask = try self.fonts.mask(glyph.use, glyph.glyph, size, 0);
            if (mask.pixels.len > 0) self.putTurned(mask, .{
                .x = x + placeOf(glyph, from_right) + @as(f32, @floatFromInt(mask.x)),
                .y = baseline + @as(f32, @floatFromInt(mask.y)),
                .w = @floatFromInt(mask.width),
                .h = @floatFromInt(mask.height),
            });
        }
    }

    fn putTurned(self: *const Pen, mask: *const font_mod.Mask, rect: layout_mod.Rect) void {
        const inv = self.xf.inv orelse return;
        const bounds = IntClip.fromRect(self.xf.mat.transformRectBounds(rect)).expand(1).intersect(self.clip);
        var y = bounds.y0;
        while (y < bounds.y1) : (y += 1) {
            const span = self.target.span(y, bounds.x0, bounds.x1) orelse continue;
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            for (0..span.len()) |i| {
                const px = @as(f32, @floatFromInt(span.x0 + @as(i32, @intCast(i)))) + 0.5;
                const pt = inv.apply(px, py);
                const lx = pt.x - rect.x;
                const ly = pt.y - rect.y;
                if (!(lx >= 0 and ly >= 0 and lx < rect.w and ly < rect.h)) continue;
                const from = @as(usize, @intFromFloat(ly)) * mask.width + @as(usize, @intFromFloat(lx));
                var coverage = self.contrast[mask.pixels[from]];
                if (self.clip_state.has_complex) coverage = pixel_ops.mulDiv255(coverage, pixel_ops.unitToByte(self.clip_state.coverageAt(px, py)));
                if (coverage != 0) span.store(i, pixel_ops.overText(self.color, span.load(i), coverage));
            }
        }
    }
};
