const std = @import("std");
const layout_mod = @import("layout");
const blend_mode_mod = @import("blend_mode.zig");
const filters_mod = @import("filters.zig");
const clip_state_mod = @import("clip_state.zig");
const framebuffer = @import("framebuffer.zig");
const page = @import("page.zig");
const pixel_ops = @import("pixel_ops.zig");

const IntClip = clip_state_mod.IntClip;
const RasterError = framebuffer.RasterError;
const Framebuffer = framebuffer.Framebuffer;
const ClipState = clip_state_mod.ClipState;
const Rgba = pixel_ops.Rgba;

/// Offscreen premultiplied-RGBA8888 surface used for CSS `opacity < 1.0`,
/// `mix-blend-mode`, `isolation: isolate`, and `filter` group compositing.
pub const PremulLayer = struct {
    origin_x: i32,
    origin_y: i32,
    width: u32,
    height: u32,
    group_opacity: f32,
    blend_mode: blend_mode_mod.MixBlendMode,
    filters: filters_mod.FilterList,
    pixels: []u8,

    pub fn init(
        allocator: std.mem.Allocator,
        bounds: IntClip,
        group_opacity: f32,
        blend_mode: blend_mode_mod.MixBlendMode,
        filters: filters_mod.FilterList,
    ) RasterError!PremulLayer {
        const w: u32 = @intCast(bounds.x1 - bounds.x0);
        const h: u32 = @intCast(bounds.y1 - bounds.y0);
        const count: u64 = @as(u64, w) * @as(u64, h);
        if (count == 0 or count > page.max_viewport_pixels) return error.InvalidDimensions;
        const pixels = try allocator.alloc(u8, @intCast(count * 4));
        @memset(pixels, 0);
        return .{
            .origin_x = bounds.x0,
            .origin_y = bounds.y0,
            .width = w,
            .height = h,
            .group_opacity = group_opacity,
            .blend_mode = blend_mode,
            .filters = filters,
            .pixels = pixels,
        };
    }

    pub fn deinit(self: *PremulLayer, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }

    pub fn blendPixel(self: *PremulLayer, x: u32, y: u32, color: layout_mod.Color, coverage: f32) void {
        const lx_i: i32 = @as(i32, @intCast(x)) - self.origin_x;
        const ly_i: i32 = @as(i32, @intCast(y)) - self.origin_y;
        if (lx_i < 0 or ly_i < 0) return;
        const lx: u32 = @intCast(lx_i);
        const ly: u32 = @intCast(ly_i);
        if (lx >= self.width or ly >= self.height or coverage <= 0.0) return;

        const alpha = pixel_ops.unitToByte(coverage);
        const off = (@as(usize, ly) * @as(usize, self.width) + @as(usize, lx)) * 4;
        const px = self.pixels[off..][0..4];
        px.* = pixel_ops.overCovered(pixel_ops.premultiply(color, color.a), px.*, alpha);
    }
};

/// Neighbouring pixels of one row.
pub const Span = struct {
    x0: i32,
    bytes: []u8,
    /// The framebuffer has straight alpha, layers have premultiplied alpha.
    straight: bool,

    pub fn len(self: Span) usize {
        return self.bytes.len / 4;
    }

    pub inline fn load(self: Span, i: usize) Rgba {
        const px = self.bytes[i * 4 ..][0..4];
        return if (self.straight) framebuffer.loadStraight(px) else px.*;
    }

    pub inline fn store(self: Span, i: usize, value: Rgba) void {
        const px = self.bytes[i * 4 ..][0..4];
        if (self.straight) framebuffer.storeStraight(px, value) else px.* = value;
    }
};

pub const RenderTarget = union(enum) {
    fb: *Framebuffer,
    layer: *PremulLayer,

    pub fn blendPixel(self: RenderTarget, x: u32, y: u32, color: layout_mod.Color, coverage: f32) void {
        switch (self) {
            .fb => |fb| fb.blendPixel(x, y, color, coverage),
            .layer => |layer| layer.blendPixel(x, y, color, coverage),
        }
    }

    /// The pixels that the target has.
    pub fn area(self: RenderTarget) IntClip {
        return switch (self) {
            .fb => |fb| .full(fb.width, fb.height),
            .layer => |l| .{
                .x0 = l.origin_x,
                .y0 = l.origin_y,
                .x1 = l.origin_x + @as(i32, @intCast(l.width)),
                .y1 = l.origin_y + @as(i32, @intCast(l.height)),
            },
        };
    }

    /// The part of the row from `x0` up to `x1` that the target has.
    pub fn span(self: RenderTarget, y: i32, x0: i32, x1: i32) ?Span {
        const all = self.area();
        const pixels = switch (self) {
            inline else => |target| target.pixels,
        };
        const a = @max(x0, all.x0);
        const b = @min(x1, all.x1);
        if (y < all.y0 or y >= all.y1 or b <= a) return null;
        const start = (@as(usize, @intCast(y - all.y0)) * all.width() + @as(usize, @intCast(a - all.x0))) * 4;
        return .{
            .x0 = a,
            .bytes = pixels[start..][0 .. @as(usize, @intCast(b - a)) * 4],
            .straight = self == .fb,
        };
    }
};

pub fn compositePremulLayer(dst: RenderTarget, src: *const PremulLayer, clip_state: ClipState) void {
    const alpha = pixel_ops.unitToByte(src.group_opacity);
    if (alpha == 0) return;
    const bounds = clip_state.bounds().intersect(.{
        .x0 = src.origin_x,
        .y0 = src.origin_y,
        .x1 = src.origin_x + @as(i32, @intCast(src.width)),
        .y1 = src.origin_y + @as(i32, @intCast(src.height)),
    });
    if (bounds.isEmpty()) return;

    var coverage: [page.max_viewport_dim]u8 = undefined;
    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const to = dst.span(y, bounds.x0, bounds.x1) orelse continue;
        const row = @as(usize, @intCast(y - src.origin_y)) * src.width + @as(usize, @intCast(to.x0 - src.origin_x));
        const from = src.pixels[row * 4 ..][0..to.bytes.len];
        const covered = coverage[0..to.len()];
        if (clip_state.has_complex) {
            @memset(covered, 255);
            clip_state.applyRow(y, to.x0, covered);
        }
        for (0..to.len()) |i| {
            const s: Rgba = from[i * 4 ..][0..4].*;
            if (s[3] == 0) continue;
            const visible = if (clip_state.has_complex) pixel_ops.mulDiv255(alpha, covered[i]) else alpha;
            if (visible == 0) continue;
            const d = to.load(i);
            to.store(i, if (src.blend_mode != .normal)
                pixel_ops.blend(src.blend_mode, s, d, visible)
            else if (visible == 255)
                pixel_ops.over(s, d)
            else
                pixel_ops.overGroup(s, d, visible));
        }
    }
}

pub const LayerEntry = struct {
    layer: ?PremulLayer = null,
    scalar_opacity: f32 = 1.0,
    skip_subtree: bool = false,
};

pub fn activeTarget(fb: *Framebuffer, layer_stack: []LayerEntry) RenderTarget {
    var i = layer_stack.len;
    while (i > 0) {
        i -= 1;
        if (layer_stack[i].layer != null) {
            return .{ .layer = &layer_stack[i].layer.? };
        }
    }
    return .{ .fb = fb };
}
