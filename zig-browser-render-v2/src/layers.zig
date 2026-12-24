const std = @import("std");
const layout_v2 = @import("layout_v2");
const blend_mode_mod = @import("blend_mode.zig");
const filters_mod = @import("filters.zig");
const clip_state_mod = @import("clip_state.zig");
const framebuffer = @import("framebuffer.zig");
const page = @import("page.zig");

const IntClip = clip_state_mod.IntClip;
const RasterError = framebuffer.RasterError;
const clampByte = framebuffer.clampByte;
const Framebuffer = framebuffer.Framebuffer;
const ClipState = clip_state_mod.ClipState;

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

    pub fn blendPixel(self: *PremulLayer, x: u32, y: u32, color: layout_v2.Color, coverage: f32) void {
        const lx_i: i32 = @as(i32, @intCast(x)) - self.origin_x;
        const ly_i: i32 = @as(i32, @intCast(y)) - self.origin_y;
        if (lx_i < 0 or ly_i < 0) return;
        const lx: u32 = @intCast(lx_i);
        const ly: u32 = @intCast(ly_i);
        if (lx >= self.width or ly >= self.height or coverage <= 0.0) return;

        const sa = (@as(f32, @floatFromInt(color.a)) / 255.0) * std.math.clamp(coverage, 0.0, 1.0);
        if (sa <= 0.0) return;
        const off = (@as(usize, ly) * @as(usize, self.width) + @as(usize, lx)) * 4;
        if (sa >= 0.999) {
            self.pixels[off] = color.r;
            self.pixels[off + 1] = color.g;
            self.pixels[off + 2] = color.b;
            self.pixels[off + 3] = 255;
            return;
        }
        const sr_p = @as(f32, @floatFromInt(color.r)) * sa;
        const sg_p = @as(f32, @floatFromInt(color.g)) * sa;
        const sb_p = @as(f32, @floatFromInt(color.b)) * sa;
        self.blendPremulAt(off, sr_p, sg_p, sb_p, sa);
    }

    pub fn blendPremulAt(self: *PremulLayer, off: usize, sr_p: f32, sg_p: f32, sb_p: f32, sa: f32) void {
        const inv = 1.0 - sa;
        const dr_p: f32 = @floatFromInt(self.pixels[off]);
        const dg_p: f32 = @floatFromInt(self.pixels[off + 1]);
        const db_p: f32 = @floatFromInt(self.pixels[off + 2]);
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const out_a = sa + da * inv;
        self.pixels[off] = clampByte(sr_p + dr_p * inv);
        self.pixels[off + 1] = clampByte(sg_p + dg_p * inv);
        self.pixels[off + 2] = clampByte(sb_p + db_p * inv);
        self.pixels[off + 3] = clampByte(out_a * 255.0);
    }

    fn blendModePremulAt(
        self: *PremulLayer,
        off: usize,
        mode: blend_mode_mod.MixBlendMode,
        sr_p: f32,
        sg_p: f32,
        sb_p: f32,
        sa: f32,
    ) void {
        const dr_p: f32 = @as(f32, @floatFromInt(self.pixels[off])) / 255.0;
        const dg_p: f32 = @as(f32, @floatFromInt(self.pixels[off + 1])) / 255.0;
        const db_p: f32 = @as(f32, @floatFromInt(self.pixels[off + 2])) / 255.0;
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const res = blend_mode_mod.compositeBlendPremul(
            mode,
            sr_p / 255.0,
            sg_p / 255.0,
            sb_p / 255.0,
            sa,
            dr_p,
            dg_p,
            db_p,
            da,
        );
        self.pixels[off] = clampByte(res.r_p * 255.0);
        self.pixels[off + 1] = clampByte(res.g_p * 255.0);
        self.pixels[off + 2] = clampByte(res.b_p * 255.0);
        self.pixels[off + 3] = clampByte(res.a * 255.0);
    }
};

pub const RenderTarget = union(enum) {
    fb: *Framebuffer,
    layer: *PremulLayer,

    pub fn blendPixel(self: RenderTarget, x: u32, y: u32, color: layout_v2.Color, coverage: f32) void {
        switch (self) {
            .fb => |fb| fb.blendPixel(x, y, color, coverage),
            .layer => |layer| layer.blendPixel(x, y, color, coverage),
        }
    }

    fn blendPremulPixel(
        self: RenderTarget,
        x: u32,
        y: u32,
        mode: blend_mode_mod.MixBlendMode,
        sr_p: f32,
        sg_p: f32,
        sb_p: f32,
        sa: f32,
    ) void {
        if (sa <= 0.0) return;
        switch (self) {
            .fb => |fb| {
                if (x >= fb.width or y >= fb.height) return;
                const off = (@as(usize, y) * @as(usize, fb.width) + @as(usize, x)) * 4;
                if (mode == .normal) {
                    fb.blendPremulAt(off, sr_p, sg_p, sb_p, sa);
                } else {
                    fb.blendModePremulAt(off, mode, sr_p, sg_p, sb_p, sa);
                }
            },
            .layer => |layer| {
                const lx_i: i32 = @as(i32, @intCast(x)) - layer.origin_x;
                const ly_i: i32 = @as(i32, @intCast(y)) - layer.origin_y;
                if (lx_i < 0 or ly_i < 0) return;
                const lx: u32 = @intCast(lx_i);
                const ly: u32 = @intCast(ly_i);
                if (lx >= layer.width or ly >= layer.height) return;
                const off = (@as(usize, ly) * @as(usize, layer.width) + @as(usize, lx)) * 4;
                if (mode == .normal) {
                    layer.blendPremulAt(off, sr_p, sg_p, sb_p, sa);
                } else {
                    layer.blendModePremulAt(off, mode, sr_p, sg_p, sb_p, sa);
                }
            },
        }
    }
};

pub fn compositePremulLayer(dst: RenderTarget, src: *const PremulLayer, clip_state: ClipState) void {
    const g = std.math.clamp(src.group_opacity, 0.0, 1.0);
    if (g <= 0.0) return;
    const clip = clip_state.bounds();
    if (clip.isEmpty()) return;

    var ly: u32 = 0;
    while (ly < src.height) : (ly += 1) {
        const dy_i = src.origin_y + @as(i32, @intCast(ly));
        if (dy_i < clip.y0 or dy_i >= clip.y1) continue;
        const dy: u32 = @intCast(dy_i);
        const py = @as(f32, @floatFromInt(dy_i)) + 0.5;
        var lx: u32 = 0;
        while (lx < src.width) : (lx += 1) {
            const dx_i = src.origin_x + @as(i32, @intCast(lx));
            if (dx_i < clip.x0 or dx_i >= clip.x1) continue;
            const off = (@as(usize, ly) * @as(usize, src.width) + @as(usize, lx)) * 4;
            const src_a_u8 = src.pixels[off + 3];
            if (src_a_u8 == 0) continue;

            var scale = g;
            if (clip_state.has_complex) {
                scale *= clip_state.coverageAt(@as(f32, @floatFromInt(dx_i)) + 0.5, py);
                if (scale <= 0.0) continue;
            }
            const sa = (@as(f32, @floatFromInt(src_a_u8)) / 255.0) * scale;
            const sr_p = @as(f32, @floatFromInt(src.pixels[off])) * scale;
            const sg_p = @as(f32, @floatFromInt(src.pixels[off + 1])) * scale;
            const sb_p = @as(f32, @floatFromInt(src.pixels[off + 2])) * scale;
            dst.blendPremulPixel(@intCast(dx_i), dy, src.blend_mode, sr_p, sg_p, sb_p, sa);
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
