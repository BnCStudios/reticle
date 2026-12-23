const std = @import("std");
const font_v1 = @import("font_v1");
const layout_v2 = @import("layout_v2");
const gradient = @import("gradient.zig");
const effects = @import("effects.zig");
const transform = @import("transform.zig");
const compositing = @import("compositing.zig");
const stacking = @import("stacking.zig");
const pipeline = @import("pipeline.zig");

pub const max_clip_depth: usize = 128;
pub const max_opacity_depth: usize = 128;
pub const max_transform_depth: usize = 64;
pub const max_offscreen_layers: usize = 16;
pub const max_border_segments: usize = 4096;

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

    pub fn clearRect(self: *Framebuffer, rect: IntClip, color: layout_v2.Color) void {
        const clamped = rect.intersect(IntClip.full(self.width, self.height));
        if (clamped.isEmpty()) return;
        const w: usize = @intCast(self.width);
        var y = clamped.y0;
        while (y < clamped.y1) : (y += 1) {
            const row_base = @as(usize, @intCast(y)) * w;
            var x = clamped.x0;
            while (x < clamped.x1) : (x += 1) {
                const off = (row_base + @as(usize, @intCast(x))) * 4;
                self.pixels[off] = color.r;
                self.pixels[off + 1] = color.g;
                self.pixels[off + 2] = color.b;
                self.pixels[off + 3] = color.a;
            }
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

    /// Blends a straight-alpha source pixel onto the framebuffer using Porter-Duff `source-over`.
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
        const sr_p = @as(f32, @floatFromInt(color.r)) * sa;
        const sg_p = @as(f32, @floatFromInt(color.g)) * sa;
        const sb_p = @as(f32, @floatFromInt(color.b)) * sa;
        self.blendPremulAt(off, sr_p, sg_p, sb_p, sa);
    }

    fn blendPremulAt(self: *Framebuffer, off: usize, sr_p: f32, sg_p: f32, sb_p: f32, sa: f32) void {
        const inv = 1.0 - sa;
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const out_a = sa + da * inv;
        if (out_a <= 1e-6) {
            self.pixels[off] = 0;
            self.pixels[off + 1] = 0;
            self.pixels[off + 2] = 0;
            self.pixels[off + 3] = 0;
            return;
        }
        const dr_p = @as(f32, @floatFromInt(self.pixels[off])) * da;
        const dg_p = @as(f32, @floatFromInt(self.pixels[off + 1])) * da;
        const db_p = @as(f32, @floatFromInt(self.pixels[off + 2])) * da;
        const out_r = (sr_p + dr_p * inv) / out_a;
        const out_g = (sg_p + dg_p * inv) / out_a;
        const out_b = (sb_p + db_p * inv) / out_a;
        self.pixels[off] = clampByte(out_r);
        self.pixels[off + 1] = clampByte(out_g);
        self.pixels[off + 2] = clampByte(out_b);
        self.pixels[off + 3] = clampByte(out_a * 255.0);
    }

    fn blendModePremulAt(
        self: *Framebuffer,
        off: usize,
        mode: compositing.MixBlendMode,
        sr_p: f32,
        sg_p: f32,
        sb_p: f32,
        sa: f32,
    ) void {
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const dr_p = (@as(f32, @floatFromInt(self.pixels[off])) / 255.0) * da;
        const dg_p = (@as(f32, @floatFromInt(self.pixels[off + 1])) / 255.0) * da;
        const db_p = (@as(f32, @floatFromInt(self.pixels[off + 2])) / 255.0) * da;
        const res = compositing.compositeBlendPremul(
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
        if (res.a <= 1e-6) {
            self.pixels[off] = 0;
            self.pixels[off + 1] = 0;
            self.pixels[off + 2] = 0;
            self.pixels[off + 3] = 0;
            return;
        }
        self.pixels[off] = clampByte((res.r_p / res.a) * 255.0);
        self.pixels[off + 1] = clampByte((res.g_p / res.a) * 255.0);
        self.pixels[off + 2] = clampByte((res.b_p / res.a) * 255.0);
        self.pixels[off + 3] = clampByte(res.a * 255.0);
    }
};

/// Offscreen premultiplied-RGBA8888 surface used for CSS `opacity < 1.0`,
/// `mix-blend-mode`, `isolation: isolate`, and `filter` group compositing.
const PremulLayer = struct {
    origin_x: i32,
    origin_y: i32,
    width: u32,
    height: u32,
    group_opacity: f32,
    blend_mode: compositing.MixBlendMode,
    filters: compositing.FilterList,
    pixels: []u8,

    fn init(
        allocator: std.mem.Allocator,
        bounds: IntClip,
        group_opacity: f32,
        blend_mode: compositing.MixBlendMode,
        filters: compositing.FilterList,
    ) RasterError!PremulLayer {
        const w: u32 = @intCast(bounds.x1 - bounds.x0);
        const h: u32 = @intCast(bounds.y1 - bounds.y0);
        const count: u64 = @as(u64, w) * @as(u64, h);
        if (count == 0 or count > pipeline.max_viewport_pixels) return error.InvalidDimensions;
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

    fn deinit(self: *PremulLayer, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }

    fn blendPixel(self: *PremulLayer, x: u32, y: u32, color: layout_v2.Color, coverage: f32) void {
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

    fn blendPremulAt(self: *PremulLayer, off: usize, sr_p: f32, sg_p: f32, sb_p: f32, sa: f32) void {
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
        mode: compositing.MixBlendMode,
        sr_p: f32,
        sg_p: f32,
        sb_p: f32,
        sa: f32,
    ) void {
        const dr_p: f32 = @as(f32, @floatFromInt(self.pixels[off])) / 255.0;
        const dg_p: f32 = @as(f32, @floatFromInt(self.pixels[off + 1])) / 255.0;
        const db_p: f32 = @as(f32, @floatFromInt(self.pixels[off + 2])) / 255.0;
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const res = compositing.compositeBlendPremul(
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

const RenderTarget = union(enum) {
    fb: *Framebuffer,
    layer: *PremulLayer,

    fn blendPixel(self: RenderTarget, x: u32, y: u32, color: layout_v2.Color, coverage: f32) void {
        switch (self) {
            .fb => |fb| fb.blendPixel(x, y, color, coverage),
            .layer => |layer| layer.blendPixel(x, y, color, coverage),
        }
    }

    fn blendPremulPixel(
        self: RenderTarget,
        x: u32,
        y: u32,
        mode: compositing.MixBlendMode,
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

fn compositePremulLayer(dst: RenderTarget, src: *const PremulLayer, clip_state: ClipState) void {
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

const LayerEntry = struct {
    layer: ?PremulLayer = null,
    scalar_opacity: f32 = 1.0,
    skip_subtree: bool = false,
};

const TransformEntry = struct {
    mat: transform.Affine2D = transform.Affine2D.identity,
    inv: ?transform.Affine2D = transform.Affine2D.identity,
    is_identity: bool = true,
    aa_scale: f32 = 1.0,
};

pub const IntClip = struct {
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

    fn expand(self: IntClip, pad: i32) IntClip {
        return .{
            .x0 = self.x0 - pad,
            .y0 = self.y0 - pad,
            .x1 = self.x1 + pad,
            .y1 = self.y1 + pad,
        };
    }

    fn isEmpty(self: IntClip) bool {
        return self.x1 <= self.x0 or self.y1 <= self.y0;
    }
};

const RoundedClip = struct {
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
};

const LocalClip = struct {
    rect: layout_v2.Rect,
    inv: transform.Affine2D,
    aa_scale: f32,
    radii: ?gradient.ResolvedCornerRadii = null,
};

const ClipEntry = struct {
    bounds: IntClip,
    rounded: ?RoundedClip = null,
    local_clip: ?LocalClip = null,
};

const ClipState = struct {
    stack: []const ClipEntry,
    has_complex: bool,

    fn bounds(self: ClipState) IntClip {
        return self.stack[self.stack.len - 1].bounds;
    }

    fn coverageAt(self: ClipState, px: f32, py: f32) f32 {
        if (!self.has_complex) return 1.0;
        var cov: f32 = 1.0;
        for (self.stack) |entry| {
            if (entry.local_clip) |lc| {
                const pt = lc.inv.apply(px, py);
                const d = if (lc.radii) |r|
                    roundedRectSdf(pt.x, pt.y, lc.rect, r)
                else
                    rectSdf(pt.x, pt.y, lc.rect);
                cov = @min(cov, std.math.clamp(0.5 - d * lc.aa_scale, 0.0, 1.0));
                if (cov <= 0.0) return 0.0;
            } else if (entry.rounded) |rc| {
                const d = roundedRectSdf(px, py, rc.rect, rc.radii);
                cov = @min(cov, std.math.clamp(0.5 - d, 0.0, 1.0));
                if (cov <= 0.0) return 0.0;
            }
        }
        return cov;
    }
};

fn computeAaScale(inv: transform.Affine2D) f32 {
    // Inverse of the average local-space step per viewport pixel.
    const sx = @sqrt(inv.a * inv.a + inv.b * inv.b);
    const sy = @sqrt(inv.c * inv.c + inv.d * inv.d);
    const step = @max(sx, sy);
    if (!std.math.isFinite(step) or step <= 1e-4) return 1.0;
    return std.math.clamp(1.0 / step, 0.05, 8.0);
}

fn activeTarget(fb: *Framebuffer, layer_stack: []LayerEntry) RenderTarget {
    var i = layer_stack.len;
    while (i > 0) {
        i -= 1;
        if (layer_stack[i].layer != null) {
            return .{ .layer = &layer_stack[i].layer.? };
        }
    }
    return .{ .fb = fb };
}

/// Software-rasterizes `page.render_list` into `fb`.
pub fn rasterize(
    page: *const pipeline.PageContext,
    fb: *Framebuffer,
    clear_color: layout_v2.Color,
) RasterError!void {
    return rasterizeClipped(page, fb, clear_color, null);
}

/// Rasterizes `page` into `fb`, restricted to `dirty_clip` when non-null.
/// Only pixels inside `dirty_clip` are cleared and repainted; output inside
/// `dirty_clip` is bit-exact with a full `rasterize` pass.
pub fn rasterizeClipped(
    page: *const pipeline.PageContext,
    fb: *Framebuffer,
    clear_color: layout_v2.Color,
    dirty_clip: ?IntClip,
) RasterError!void {
    const full_clip = IntClip.full(fb.width, fb.height);
    const root_clip = if (dirty_clip) |dc| dc.intersect(full_clip) else full_clip;
    if (root_clip.isEmpty()) return;

    if (dirty_clip != null) {
        fb.clearRect(root_clip, clear_color);
    } else {
        fb.clear(clear_color);
    }

    var clip_stack: [max_clip_depth]ClipEntry = undefined;
    var clip_len: usize = 1;
    clip_stack[0] = .{ .bounds = root_clip, .rounded = null, .local_clip = null };
    var complex_clip_count: usize = 0;

    var xform_stack: [max_transform_depth]TransformEntry = undefined;
    var xform_len: usize = 1;
    xform_stack[0] = .{};

    var layer_stack: [max_opacity_depth]LayerEntry = undefined;
    var layer_len: usize = 1;
    layer_stack[0] = .{ .layer = null, .scalar_opacity = 1.0, .skip_subtree = false };
    var active_layers: usize = 0;
    defer {
        var idx: usize = 0;
        while (idx < layer_len) : (idx += 1) {
            if (layer_stack[idx].layer) |*l| l.deinit(fb.allocator);
        }
    }

    var glyph_cache: ?font_v1.GlyphCache = null;
    defer if (glyph_cache) |*gc| gc.deinit();
    if (page.font != null) {
        glyph_cache = font_v1.GlyphCache.init(fb.allocator, 512, 4 * 1024 * 1024) catch null;
    }

    for (page.render_list.commands.items) |cmd| {
        const clip_state: ClipState = .{
            .stack = clip_stack[0..clip_len],
            .has_complex = complex_clip_count > 0,
        };
        const clip = clip_state.bounds();
        const cur_xf = xform_stack[xform_len - 1];
        const cur_entry = &layer_stack[layer_len - 1];
        const cur_opacity = cur_entry.scalar_opacity;
        const skip = cur_entry.skip_subtree;
        const target = activeTarget(fb, layer_stack[0..layer_len]);

        switch (cmd.kind) {
            .push_transform => {
                if (xform_len < max_transform_depth) {
                    const next_mat = cur_xf.mat.multiply(cmd.matrix);
                    const inv_opt = next_mat.invert();
                    xform_stack[xform_len] = .{
                        .mat = next_mat,
                        .inv = inv_opt,
                        .is_identity = next_mat.isIdentity(),
                        .aa_scale = if (inv_opt) |inv| computeAaScale(inv) else 1.0,
                    };
                    xform_len += 1;
                }
            },
            .pop_transform => {
                if (xform_len > 1) xform_len -= 1;
            },
            .push_clip => {
                var radii_opt: ?gradient.ResolvedCornerRadii = null;
                if (page.nodeExtra(cmd.node_id)) |extra| {
                    if (!extra.corner_radii.isZero()) {
                        const r = extra.corner_radii.resolve(cmd.rect.w, cmd.rect.h);
                        if (!r.isZero()) radii_opt = r;
                    }
                }
                if (clip_len < max_clip_depth) {
                    if (cur_xf.is_identity) {
                        const next = clip.intersect(IntClip.fromRect(cmd.rect));
                        const rounded: ?RoundedClip = if (radii_opt) |r| .{ .rect = cmd.rect, .radii = r } else null;
                        clip_stack[clip_len] = .{ .bounds = next, .rounded = rounded, .local_clip = null };
                        clip_len += 1;
                        if (rounded != null) complex_clip_count += 1;
                    } else if (cur_xf.inv) |inv| {
                        const aabb = cur_xf.mat.transformRectBounds(cmd.rect);
                        const next = clip.intersect(IntClip.fromRect(aabb));
                        clip_stack[clip_len] = .{
                            .bounds = next,
                            .rounded = null,
                            .local_clip = .{
                                .rect = cmd.rect,
                                .inv = inv,
                                .aa_scale = cur_xf.aa_scale,
                                .radii = radii_opt,
                            },
                        };
                        clip_len += 1;
                        complex_clip_count += 1;
                    } else {
                        // Singular transform: collapse clip to empty.
                        clip_stack[clip_len] = .{
                            .bounds = .{ .x0 = 0, .y0 = 0, .x1 = 0, .y1 = 0 },
                            .rounded = null,
                            .local_clip = null,
                        };
                        clip_len += 1;
                    }
                }
            },
            .pop_clip => {
                if (clip_len > 1) {
                    clip_len -= 1;
                    if ((clip_stack[clip_len].rounded != null or clip_stack[clip_len].local_clip != null) and complex_clip_count > 0) {
                        complex_clip_count -= 1;
                    }
                }
            },
            .push_layer => {
                const op = std.math.clamp(cmd.opacity, 0.0, 1.0);
                const needs_offscreen = (op < 0.999) or (cmd.blend_mode != .normal) or (!cmd.filters.isEmpty()) or cmd.isolate;
                if (layer_len < max_opacity_depth) {
                    if (skip or op <= 0.0 or clip.isEmpty()) {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = 0.0,
                            .skip_subtree = true,
                        };
                        layer_len += 1;
                    } else if (!needs_offscreen) {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = cur_opacity,
                            .skip_subtree = false,
                        };
                        layer_len += 1;
                    } else if (active_layers < max_offscreen_layers) {
                        const pad = cmd.filters.extraPadPx();
                        const layer_bounds = clip.expand(pad).intersect(IntClip.full(fb.width, fb.height));
                        if (layer_bounds.isEmpty()) {
                            layer_stack[layer_len] = .{
                                .layer = null,
                                .scalar_opacity = 0.0,
                                .skip_subtree = true,
                            };
                            layer_len += 1;
                        } else {
                            const layer = try PremulLayer.init(fb.allocator, layer_bounds, op, cmd.blend_mode, cmd.filters);
                            layer_stack[layer_len] = .{
                                .layer = layer,
                                .scalar_opacity = 1.0,
                                .skip_subtree = false,
                            };
                            layer_len += 1;
                            active_layers += 1;
                        }
                    } else {
                        layer_stack[layer_len] = .{
                            .layer = null,
                            .scalar_opacity = cur_opacity * op,
                            .skip_subtree = false,
                        };
                        layer_len += 1;
                    }
                }
            },
            .pop_layer => {
                if (layer_len > 1) {
                    layer_len -= 1;
                    if (layer_stack[layer_len].layer) |*layer| {
                        defer {
                            layer.deinit(fb.allocator);
                            layer_stack[layer_len].layer = null;
                            if (active_layers > 0) active_layers -= 1;
                        }
                        if (!layer.filters.isEmpty()) {
                            try compositing.applyFilterList(fb.allocator, layer.pixels, layer.width, layer.height, layer.filters);
                        }
                        const parent_target = activeTarget(fb, layer_stack[0..layer_len]);
                        compositePremulLayer(parent_target, layer, clip_state);
                    }
                }
            },
            .fill_rect, .rounded_rect => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    const radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);

                    // 1. Outer CSS box-shadows (painted in reverse declaration order beneath background).
                    if (extra) |ex| {
                        const shadows = page.getShadows(ex.shadows);
                        if (shadows.len > 0) {
                            var si = shadows.len;
                            while (si > 0) {
                                si -= 1;
                                const sh = shadows[si];
                                if (!sh.inset) {
                                    if (cur_xf.is_identity) {
                                        try drawOuterBoxShadow(fb.allocator, target, cmd.rect, radii, sh, cur_opacity, clip_state);
                                    } else {
                                        drawOuterBoxShadowTransformed(target, cmd.rect, radii, sh, cur_opacity, clip_state, cur_xf);
                                    }
                                }
                            }
                        }
                    }

                    // 2. Solid background fill.
                    const draw_solid = if (extra) |ex| ex.has_solid_bg else true;
                    if (draw_solid and cmd.color.a > 0) {
                        if (cur_xf.is_identity) {
                            drawRoundedRect(target, cmd.rect, radii, cmd.color, cur_opacity, clip_state);
                        } else {
                            drawRoundedRectTransformed(target, cmd.rect, radii, cmd.color, cur_opacity, clip_state, cur_xf);
                        }
                    }

                    // 3a. Background gradient (linear-gradient or radial-gradient).
                    if (extra) |ex| {
                        if (ex.gradient_index) |gi| {
                            if (page.getGradient(gi)) |grad| {
                                switch (grad.*) {
                                    .linear => |*lg| {
                                        if (cur_xf.is_identity) {
                                            drawLinearGradient(target, cmd.rect, radii, lg, cur_opacity, clip_state);
                                        } else {
                                            drawLinearGradientTransformed(target, cmd.rect, radii, lg, cur_opacity, clip_state, cur_xf);
                                        }
                                    },
                                    .radial => |*rg| {
                                        if (cur_xf.is_identity) {
                                            drawRadialGradient(target, cmd.rect, radii, rg, cur_opacity, clip_state);
                                        } else {
                                            drawRadialGradientTransformed(target, cmd.rect, radii, rg, cur_opacity, clip_state, cur_xf);
                                        }
                                    },
                                }
                            }
                        }
                    }

                    // 3b. CSS background-image (url(...) / data: URI with repeat, size, position, rounded clip).
                    if (extra) |ex| {
                        if (ex.bg_image.image_id > 0) {
                            if (page.findImage(ex.bg_image.image_id)) |img| {
                                drawBackgroundImage(target, img, cmd.rect, radii, ex.bg_image, ex.image_rendering, cur_opacity, clip_state, cur_xf);
                            }
                        }
                    }

                    // 4. Inset CSS box-shadows (painted above background, below borders/content).
                    if (extra) |ex| {
                        const shadows = page.getShadows(ex.shadows);
                        if (shadows.len > 0) {
                            var si = shadows.len;
                            while (si > 0) {
                                si -= 1;
                                const sh = shadows[si];
                                if (sh.inset) {
                                    if (cur_xf.is_identity) {
                                        try drawInsetBoxShadow(fb.allocator, target, cmd.rect, radii, ex.border_widths, sh, cur_opacity, clip_state);
                                    }
                                }
                            }
                        }
                    }
                }
            },
            .stroke_rect => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    const radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);
                    const styles = if (extra) |ex| ex.border_styles else effects.BorderEdgeStyles{};
                    const widths = resolveBorderWidths(extra, cmd.stroke_width);
                    const colors = if (extra) |ex| ex.border_colors else effects.BorderColors{};
                    if (cur_xf.is_identity) {
                        drawStrokeRect(target, cmd.rect, widths, styles, colors, cmd.color, radii, cur_opacity, clip_state);
                    } else {
                        drawStrokeRectTransformed(target, cmd.rect, widths, styles, colors, cmd.color, radii, cur_opacity, clip_state, cur_xf);
                    }
                }
            },
            .stroke_outline => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    const ol: effects.OutlineSpec = if (extra) |ex| ex.outline else .{
                        .width = cmd.stroke_width,
                        .style = .solid,
                        .color = cmd.color,
                        .offset = 0.0,
                    };
                    if (ol.isVisible()) {
                        const w = ol.width;
                        const expand = ol.offset + w;
                        const outer_w = cmd.rect.w + 2.0 * expand;
                        const outer_h = cmd.rect.h + 2.0 * expand;
                        if (outer_w > 0.0 and outer_h > 0.0) {
                            const outer_rect: layout_v2.Rect = .{
                                .x = cmd.rect.x - expand,
                                .y = cmd.rect.y - expand,
                                .w = outer_w,
                                .h = outer_h,
                            };
                            const base_radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);
                            const outer_radii = base_radii.adjustForSpread(expand, outer_w, outer_h);
                            const widths: effects.BorderWidths = .{ .top = w, .right = w, .bottom = w, .left = w };
                            const styles: effects.BorderEdgeStyles = .{
                                .top = ol.style,
                                .right = ol.style,
                                .bottom = ol.style,
                                .left = ol.style,
                            };
                            const colors: effects.BorderColors = .{};
                            if (cur_xf.is_identity) {
                                drawStrokeRect(target, outer_rect, widths, styles, colors, cmd.color, outer_radii, cur_opacity, clip_state);
                            } else {
                                drawStrokeRectTransformed(target, outer_rect, widths, styles, colors, cmd.color, outer_radii, cur_opacity, clip_state, cur_xf);
                            }
                        }
                    }
                }
            },
            .hit_box => {},
            .draw_text => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cmd.text.len > 0 and cur_xf.inv != null) {
                    const extra = page.nodeExtra(cmd.node_id);
                    try drawTextEnhanced(fb.allocator, target, page, if (glyph_cache) |*gc| gc else null, cmd, extra, cur_opacity, clip_state, cur_xf);
                }
            },
            .draw_image => {
                if (!skip and !clip.isEmpty() and cur_opacity > 0 and cmd.image_id > 0 and cur_xf.inv != null) {
                    if (page.findImage(cmd.image_id)) |img| {
                        const extra = page.nodeExtra(cmd.node_id);
                        const radii = resolveCmdRadii(extra, cmd.rect, cmd.radius);
                        const rendering = if (extra) |ex| ex.image_rendering else compositing.ImageRendering.auto;
                        const fit = if (extra) |ex| ex.object_fit else compositing.ObjectFit.fill;
                        const pos = if (extra) |ex| ex.object_position else compositing.Position2D.center;
                        drawImageEnhanced(target, img, cmd.rect, radii, rendering, fit, pos, cur_opacity, clip_state, cur_xf);
                    }
                }
            },
        }
    }
}

fn resolveCmdRadii(
    extra: ?*const pipeline.NodePaintExtra,
    rect: layout_v2.Rect,
    cmd_radius: f32,
) gradient.ResolvedCornerRadii {
    if (extra) |ex| {
        if (!ex.corner_radii.isZero()) {
            return ex.corner_radii.resolve(rect.w, rect.h);
        }
    }
    return gradient.ResolvedCornerRadii.uniform(cmd_radius, rect.w, rect.h);
}

fn resolveBorderWidths(extra: ?*const pipeline.NodePaintExtra, cmd_sw: f32) effects.BorderWidths {
    if (extra) |ex| {
        if (ex.border_widths.maxWidth() > 0.0) {
            return ex.border_widths;
        }
    }
    const sw = @max(0.0, cmd_sw);
    return .{ .top = sw, .right = sw, .bottom = sw, .left = sw };
}

fn rectSdf(px: f32, py: f32, rect: layout_v2.Rect) f32 {
    const dx = @max(rect.x - px, px - (rect.x + rect.w));
    const dy = @max(rect.y - py, py - (rect.y + rect.h));
    return @max(dx, dy);
}

fn drawOuterBoxShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    sh: effects.BoxShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;

    const sw = rect.w + 2.0 * sh.spread_radius;
    const sh_h = rect.h + 2.0 * sh.spread_radius;
    if (sw <= 0.0 or sh_h <= 0.0) return;

    const shadow_rect: layout_v2.Rect = .{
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
    if (total_px == 0 or total_px > pipeline.max_viewport_pixels) return;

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

    effects.blurAlphaSeparable(alpha, scratch, bw, bh, sh.blur_radius, 0);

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

fn drawOuterBoxShadowTransformed(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    sh: effects.BoxShadow,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;
    const sw = rect.w + 2.0 * sh.spread_radius;
    const sh_h = rect.h + 2.0 * sh.spread_radius;
    if (sw <= 0.0 or sh_h <= 0.0) return;
    const shadow_rect: layout_v2.Rect = .{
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

fn drawInsetBoxShadow(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    bw: effects.BorderWidths,
    sh: effects.BoxShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    if (sh.color.a == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;

    const pad_w = rect.w - bw.left - bw.right;
    const pad_h = rect.h - bw.top - bw.bottom;
    if (pad_w <= 0.0 or pad_h <= 0.0) return;

    const pad_rect: layout_v2.Rect = .{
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

    const hole_rect: layout_v2.Rect = .{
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
    if (total_px == 0 or total_px > pipeline.max_viewport_pixels) return;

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

    effects.blurAlphaSeparable(alpha, scratch, buf_w, buf_h, sh.blur_radius, 255);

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

fn drawFillRect(
    target: RenderTarget,
    rect: layout_v2.Rect,
    color: layout_v2.Color,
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

fn drawFillRectAny(
    target: RenderTarget,
    rect: layout_v2.Rect,
    color: layout_v2.Color,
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

/// Exact signed distance function for a per-corner rounded rectangle (circular or elliptical).
/// Negative inside, zero on boundary, positive outside.
pub fn roundedRectSdf(
    px: f32,
    py: f32,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
) f32 {
    const x0 = rect.x;
    const y0 = rect.y;
    const x1 = rect.x + rect.w;
    const y1 = rect.y + rect.h;

    if (radii.tl_x > 0.0 and radii.tl_y > 0.0 and px < x0 + radii.tl_x and py < y0 + radii.tl_y) {
        return cornerArcSdf((x0 + radii.tl_x) - px, (y0 + radii.tl_y) - py, radii.tl_x, radii.tl_y);
    }
    if (radii.tr_x > 0.0 and radii.tr_y > 0.0 and px > x1 - radii.tr_x and py < y0 + radii.tr_y) {
        return cornerArcSdf(px - (x1 - radii.tr_x), (y0 + radii.tr_y) - py, radii.tr_x, radii.tr_y);
    }
    if (radii.br_x > 0.0 and radii.br_y > 0.0 and px > x1 - radii.br_x and py > y1 - radii.br_y) {
        return cornerArcSdf(px - (x1 - radii.br_x), py - (y1 - radii.br_y), radii.br_x, radii.br_y);
    }
    if (radii.bl_x > 0.0 and radii.bl_y > 0.0 and px < x0 + radii.bl_x and py > y1 - radii.bl_y) {
        return cornerArcSdf((x0 + radii.bl_x) - px, py - (y1 - radii.bl_y), radii.bl_x, radii.bl_y);
    }

    const dx = @max(x0 - px, px - x1);
    const dy = @max(y0 - py, py - y1);
    return @max(dx, dy);
}

fn cornerArcSdf(ex: f32, ey: f32, rx: f32, ry: f32) f32 {
    if (@abs(rx - ry) <= 1e-4) {
        return @sqrt(ex * ex + ey * ey) - rx;
    }
    const nx = ex / rx;
    const ny = ey / ry;
    const k0 = @sqrt(nx * nx + ny * ny);
    if (k0 <= 1e-6) return -@min(rx, ry);
    const gx = nx / rx;
    const gy = ny / ry;
    const k1 = @sqrt(gx * gx + gy * gy);
    if (k1 <= 1e-6) return 0.0;
    return (k0 - 1.0) * k0 / k1;
}

fn drawRoundedRect(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    color: layout_v2.Color,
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

fn drawRoundedRectTransformed(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    color: layout_v2.Color,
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

fn drawLinearGradient(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    grad: *const gradient.LinearGradient,
    opacity: f32,
    clip_state: ClipState,
) void {
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const axis = grad.direction.resolveAxis(rect.w, rect.h);
    if (axis.length <= 1e-6) return;

    var resolved_buf: [gradient.max_stops]gradient.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(axis.length, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    const cx = rect.x + rect.w * 0.5;
    const cy = rect.y + rect.h * 0.5;
    const inv_len = 1.0 / axis.length;
    const half_len = axis.length * 0.5;
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const dy_term = (py - cy) * axis.dy + half_len;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            var cov: f32 = 1.0;
            if (has_radii) {
                const d = roundedRectSdf(px, py, rect, radii);
                cov = std.math.clamp(0.5 - d, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            const t = ((px - cx) * axis.dx + dy_term) * inv_len;
            const col = gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

fn drawLinearGradientTransformed(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    grad: *const gradient.LinearGradient,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const axis = grad.direction.resolveAxis(rect.w, rect.h);
    if (axis.length <= 1e-6) return;

    var resolved_buf: [gradient.max_stops]gradient.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(axis.length, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    const cx = rect.x + rect.w * 0.5;
    const cy = rect.y + rect.h * 0.5;
    const inv_len = 1.0 / axis.length;
    const half_len = axis.length * 0.5;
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
            const t = ((pt.x - cx) * axis.dx + (pt.y - cy) * axis.dy + half_len) * inv_len;
            const col = gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

fn drawRadialGradient(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    grad: *const gradient.RadialGradient,
    opacity: f32,
    clip_state: ClipState,
) void {
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(rect).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const geom = grad.resolveGeometry(rect.w, rect.h);
    const ray_len = @max(geom.rx, geom.ry);

    var resolved_buf: [gradient.max_stops]gradient.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(ray_len, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    // Degenerate zero-radius radial gradient renders as last stop color per CSS Images 3 §3.3.3.
    if (geom.rx <= 1e-6 or geom.ry <= 1e-6) {
        const last_col = stops[stop_len - 1].color;
        if (last_col.a > 0) {
            drawRoundedRect(target, rect, radii, last_col, opacity, clip_state);
        }
        return;
    }

    const cx = rect.x + geom.cx;
    const cy = rect.y + geom.cy;
    const inv_rx = 1.0 / geom.rx;
    const inv_ry = 1.0 / geom.ry;
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const ny = (py - cy) * inv_ry;
        const ny2 = ny * ny;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            var cov: f32 = 1.0;
            if (has_radii) {
                const d = roundedRectSdf(px, py, rect, radii);
                cov = std.math.clamp(0.5 - d, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            const nx = (px - cx) * inv_rx;
            const t = @sqrt(nx * nx + ny2);
            const col = gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

fn drawRadialGradientTransformed(
    target: RenderTarget,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    grad: *const gradient.RadialGradient,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (rect.w <= 0.0 or rect.h <= 0.0 or grad.stop_count < 2) return;
    const bounds = IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const geom = grad.resolveGeometry(rect.w, rect.h);
    const ray_len = @max(geom.rx, geom.ry);

    var resolved_buf: [gradient.max_stops]gradient.ResolvedStop = undefined;
    const stop_len = grad.resolveStops(ray_len, &resolved_buf);
    if (stop_len < 2) return;
    const stops = resolved_buf[0..stop_len];

    if (geom.rx <= 1e-6 or geom.ry <= 1e-6) {
        const last_col = stops[stop_len - 1].color;
        if (last_col.a > 0) {
            drawRoundedRectTransformed(target, rect, radii, last_col, opacity, clip_state, xf);
        }
        return;
    }

    const cx = rect.x + geom.cx;
    const cy = rect.y + geom.cy;
    const inv_rx = 1.0 / geom.rx;
    const inv_ry = 1.0 / geom.ry;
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
            const nx = (pt.x - cx) * inv_rx;
            const ny = (pt.y - cy) * inv_ry;
            const t = @sqrt(nx * nx + ny * ny);
            const col = gradient.LinearGradient.sampleResolved(grad.repeating, stops, t);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

fn drawStrokeRect(
    target: RenderTarget,
    rect: layout_v2.Rect,
    widths: effects.BorderWidths,
    styles: effects.BorderEdgeStyles,
    colors: effects.BorderColors,
    fallback_color: layout_v2.Color,
    radii: gradient.ResolvedCornerRadii,
    opacity: f32,
    clip_state: ClipState,
) void {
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

    const inner: layout_v2.Rect = .{
        .x = rect.x + widths.left,
        .y = rect.y + widths.top,
        .w = @max(0.0, rect.w - widths.left - widths.right),
        .h = @max(0.0, rect.h - widths.top - widths.bottom),
    };
    const inner_radii = radii.insetEdges(widths.top, widths.right, widths.bottom, widths.left, inner.w, inner.h);

    const uniform_color = colorEql(c_top, c_right) and colorEql(c_top, c_bottom) and colorEql(c_top, c_left);
    if (styles.isAllSolid() and uniform_color) {
        if (c_top.a == 0) return;
        var y = bounds.y0;
        while (y < bounds.y1) : (y += 1) {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var x = bounds.x0;
            while (x < bounds.x1) : (x += 1) {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const d_out = roundedRectSdf(px, py, rect, radii);
                const cov_out = std.math.clamp(0.5 - d_out, 0.0, 1.0);
                if (cov_out <= 0.0) continue;
                const cov_in = if (inner.w > 0 and inner.h > 0)
                    std.math.clamp(0.5 - roundedRectSdf(px, py, inner, inner_radii), 0.0, 1.0)
                else
                    0.0;
                var cov = @max(0.0, cov_out - cov_in);
                if (cov <= 0.0) continue;
                if (clip_state.has_complex) {
                    cov *= clip_state.coverageAt(px, py);
                    if (cov <= 0.0) continue;
                }
                target.blendPixel(@intCast(x), @intCast(y), c_top, cov * opacity);
            }
        }
        return;
    }

    // Rounded border with dashed, dotted, or mixed per-edge styles/colors.
    const sw_ref = @max(1.0, widths.maxWidth());
    const center_rect: layout_v2.Rect = .{
        .x = rect.x + widths.left * 0.5,
        .y = rect.y + widths.top * 0.5,
        .w = @max(0.0, rect.w - (widths.left + widths.right) * 0.5),
        .h = @max(0.0, rect.h - (widths.top + widths.bottom) * 0.5),
    };
    const center_radii = radii.insetEdges(widths.top * 0.5, widths.right * 0.5, widths.bottom * 0.5, widths.left * 0.5, center_rect.w, center_rect.h);
    const perim = RoundedPerimeter.init(center_rect, center_radii);
    if (perim.total_len <= 1e-4) return;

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
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const d_out = roundedRectSdf(px, py, rect, radii);
            const cov_out = std.math.clamp(0.5 - d_out, 0.0, 1.0);
            if (cov_out <= 0.0) continue;
            const cov_in = if (inner.w > 0 and inner.h > 0)
                std.math.clamp(0.5 - roundedRectSdf(px, py, inner, inner_radii), 0.0, 1.0)
            else
                0.0;
            var cov = @max(0.0, cov_out - cov_in);
            if (cov <= 0.0) continue;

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

fn drawStrokeRectTransformed(
    target: RenderTarget,
    rect: layout_v2.Rect,
    widths: effects.BorderWidths,
    styles: effects.BorderEdgeStyles,
    colors: effects.BorderColors,
    fallback_color: layout_v2.Color,
    radii: gradient.ResolvedCornerRadii,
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

    const inner: layout_v2.Rect = .{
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
    strip: layout_v2.Rect,
    horizontal: bool,
    style: effects.BorderLineStyle,
    stroke_w: f32,
    color: layout_v2.Color,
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
                const seg_rect: layout_v2.Rect = if (horizontal)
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
    color: layout_v2.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    const dot_rect: layout_v2.Rect = .{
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

fn classifyBorderEdge(px: f32, py: f32, rect: layout_v2.Rect) BorderEdge {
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
    rect: layout_v2.Rect,
    r: gradient.ResolvedCornerRadii,
    seg_end: [8]f32,
    total_len: f32,

    fn quarterEllipseLen(rx: f32, ry: f32) f32 {
        if (rx <= 0.0 or ry <= 0.0) return 0.0;
        if (@abs(rx - ry) <= 1e-4) return std.math.pi * 0.5 * rx;
        const h = ((rx - ry) * (rx - ry)) / ((rx + ry) * (rx + ry));
        return (std.math.pi * 0.25) * (rx + ry) * (1.0 + (3.0 * h) / (10.0 + @sqrt(@max(0.0, 4.0 - 3.0 * h))));
    }

    fn init(rect: layout_v2.Rect, r: gradient.ResolvedCornerRadii) RoundedPerimeter {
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

fn colorEql(a: layout_v2.Color, b: layout_v2.Color) bool {
    return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
}

fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}

fn resolveObjectFitRect(
    box: layout_v2.Rect,
    img_w: f32,
    img_h: f32,
    fit: compositing.ObjectFit,
    pos: compositing.Position2D,
) layout_v2.Rect {
    if (img_w <= 0.0 or img_h <= 0.0 or box.w <= 0.0 or box.h <= 0.0) return box;

    var draw_w = box.w;
    var draw_h = box.h;

    switch (fit) {
        .fill => {},
        .contain => {
            const scale = @min(box.w / img_w, box.h / img_h);
            draw_w = img_w * scale;
            draw_h = img_h * scale;
        },
        .cover => {
            const scale = @max(box.w / img_w, box.h / img_h);
            draw_w = img_w * scale;
            draw_h = img_h * scale;
        },
        .none => {
            draw_w = img_w;
            draw_h = img_h;
        },
        .scale_down => {
            const contain_scale = @min(box.w / img_w, box.h / img_h);
            const scale = @min(1.0, contain_scale);
            draw_w = img_w * scale;
            draw_h = img_h * scale;
        },
    }

    const off = pos.resolve(box.w, box.h, draw_w, draw_h);
    return .{
        .x = box.x + off.x,
        .y = box.y + off.y,
        .w = draw_w,
        .h = draw_h,
    };
}

fn sampleImageResampled(
    img: *const pipeline.DecodedImage,
    u: f32,
    v: f32,
    rendering: compositing.ImageRendering,
) layout_v2.Color {
    const sw_f: f32 = @floatFromInt(img.width);
    const sh_f: f32 = @floatFromInt(img.height);

    if (rendering.isNearest()) {
        const sx_f = std.math.clamp(@floor(u * sw_f), 0.0, sw_f - 1.0);
        const sy_f = std.math.clamp(@floor(v * sh_f), 0.0, sh_f - 1.0);
        return sampleImg(img, @intFromFloat(sx_f), @intFromFloat(sy_f));
    }

    const sx_f = std.math.clamp(u * sw_f - 0.5, 0.0, sw_f - 1.0);
    const sy_f = std.math.clamp(v * sh_f - 0.5, 0.0, sh_f - 1.0);
    const sx0: u32 = @intFromFloat(@floor(sx_f));
    const sy0: u32 = @intFromFloat(@floor(sy_f));
    const sx1: u32 = @min(sx0 + 1, img.width - 1);
    const sy1: u32 = @min(sy0 + 1, img.height - 1);
    const fx = sx_f - @as(f32, @floatFromInt(sx0));
    const fy = sy_f - @as(f32, @floatFromInt(sy0));

    const c00 = sampleImg(img, sx0, sy0);
    const c10 = sampleImg(img, sx1, sy0);
    const c01 = sampleImg(img, sx0, sy1);
    const c11 = sampleImg(img, sx1, sy1);
    return bilerpColor(c00, c10, c01, c11, fx, fy);
}

fn drawImageEnhanced(
    target: RenderTarget,
    img: *const pipeline.DecodedImage,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    rendering: compositing.ImageRendering,
    fit: compositing.ObjectFit,
    pos: compositing.Position2D,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    if (img.width == 0 or img.height == 0 or rect.w <= 0 or rect.h <= 0) return;
    const inv = xf.inv orelse return;

    const bounds = if (xf.is_identity)
        IntClip.fromRect(rect).intersect(clip_state.bounds())
    else
        IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const content_rect = resolveObjectFitRect(rect, @floatFromInt(img.width), @floatFromInt(img.height), fit, pos);
    if (content_rect.w <= 1e-4 or content_rect.h <= 1e-4) return;

    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = if (xf.is_identity)
                transform.Affine2D.identity.apply(px, py)
            else
                inv.apply(px, py);

            var cov: f32 = 1.0;
            if (!xf.is_identity or has_radii) {
                const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
                cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }

            const u = (pt.x - content_rect.x) / content_rect.w;
            const v = (pt.y - content_rect.y) / content_rect.h;
            if (u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0) continue;

            const col = sampleImageResampled(img, u, v, rendering);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
            }
        }
    }
}

fn resolveBackgroundAxisLength(
    len: layout_v2.Length,
    box_dim: f32,
    img_dim: f32,
) ?f32 {
    const avail = if (std.math.isFinite(box_dim) and box_dim > 0.0) box_dim else 0.0;
    const intrinsic = if (std.math.isFinite(img_dim) and img_dim > 0.0) img_dim else 0.0;
    return switch (len) {
        .auto => null,
        .px => |p| if (std.math.isFinite(p) and p >= 0.0) p else 0.0,
        .pct => |pc| if (std.math.isFinite(pc) and pc >= 0.0) avail * (pc * 0.01) else 0.0,
        .min_content, .max_content => intrinsic,
        .fit_content => |limit| blk: {
            const eff_avail = if (std.math.isFinite(limit) and limit > 0.0)
                @min(avail, limit)
            else
                avail;
            break :blk @min(intrinsic, eff_avail);
        },
    };
}

fn resolveBackgroundTileSize(
    box: layout_v2.Rect,
    img_w: f32,
    img_h: f32,
    size: compositing.BackgroundSize,
) struct { w: f32, h: f32 } {
    if (img_w <= 0.0 or img_h <= 0.0) return .{ .w = 0.0, .h = 0.0 };
    return switch (size) {
        .auto => .{ .w = img_w, .h = img_h },
        .cover => blk: {
            const scale = @max(box.w / img_w, box.h / img_h);
            break :blk .{ .w = img_w * scale, .h = img_h * scale };
        },
        .contain => blk: {
            const scale = @min(box.w / img_w, box.h / img_h);
            break :blk .{ .w = img_w * scale, .h = img_h * scale };
        },
        .explicit => |ex| blk: {
            const rw = resolveBackgroundAxisLength(ex.w, box.w, img_w);
            const rh = resolveBackgroundAxisLength(ex.h, box.h, img_h);
            if (rw != null and rh != null) {
                break :blk .{ .w = rw.?, .h = rh.? };
            } else if (rw) |w| {
                break :blk .{ .w = w, .h = w * (img_h / img_w) };
            } else if (rh) |h| {
                break :blk .{ .w = h * (img_w / img_h), .h = h };
            } else {
                break :blk .{ .w = img_w, .h = img_h };
            }
        },
    };
}

fn drawBackgroundImage(
    target: RenderTarget,
    img: *const pipeline.DecodedImage,
    rect: layout_v2.Rect,
    radii: gradient.ResolvedCornerRadii,
    spec: compositing.BackgroundImageSpec,
    rendering: compositing.ImageRendering,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    if (img.width == 0 or img.height == 0 or rect.w <= 0.0 or rect.h <= 0.0) return;
    const inv = xf.inv orelse return;

    const tile = resolveBackgroundTileSize(rect, @floatFromInt(img.width), @floatFromInt(img.height), spec.size);
    if (tile.w <= 1e-4 or tile.h <= 1e-4) return;

    const off = spec.position.resolve(rect.w, rect.h, tile.w, tile.h);
    const ox = rect.x + off.x;
    const oy = rect.y + off.y;

    const bounds = if (xf.is_identity)
        IntClip.fromRect(rect).intersect(clip_state.bounds())
    else
        IntClip.fromRect(xf.mat.transformRectBounds(rect)).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const rep_x = (spec.repeat == .repeat or spec.repeat == .repeat_x);
    const rep_y = (spec.repeat == .repeat or spec.repeat == .repeat_y);
    const has_radii = !radii.isZero();

    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = if (xf.is_identity)
                transform.Affine2D.identity.apply(px, py)
            else
                inv.apply(px, py);

            var cov: f32 = 1.0;
            if (!xf.is_identity or has_radii) {
                const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
                cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
                if (cov <= 0.0) continue;
            }
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }

            const rel_x = pt.x - ox;
            const rel_y = pt.y - oy;
            var tx = rel_x;
            var ty = rel_y;
            if (rep_x) {
                tx = @mod(rel_x, tile.w);
            } else if (rel_x < 0.0 or rel_x >= tile.w) {
                continue;
            }
            if (rep_y) {
                ty = @mod(rel_y, tile.h);
            } else if (rel_y < 0.0 or rel_y >= tile.h) {
                continue;
            }

            const col = sampleImageResampled(img, tx / tile.w, ty / tile.h, rendering);
            if (col.a > 0) {
                target.blendPixel(@intCast(x), @intCast(y), col, cov * opacity);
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
        .r = clampByte(@as(f32, @floatFromInt(c00.r)) * w00 + @as(f32, @floatFromInt(c10.r)) * w10 + @as(f32, @floatFromInt(c01.r)) * w01 + @as(f32, @floatFromInt(c11.r)) * w11),
        .g = clampByte(@as(f32, @floatFromInt(c00.g)) * w00 + @as(f32, @floatFromInt(c10.g)) * w10 + @as(f32, @floatFromInt(c01.g)) * w01 + @as(f32, @floatFromInt(c11.g)) * w11),
        .b = clampByte(@as(f32, @floatFromInt(c00.b)) * w00 + @as(f32, @floatFromInt(c10.b)) * w10 + @as(f32, @floatFromInt(c01.b)) * w01 + @as(f32, @floatFromInt(c11.b)) * w11),
        .a = clampByte(@as(f32, @floatFromInt(c00.a)) * w00 + @as(f32, @floatFromInt(c10.a)) * w10 + @as(f32, @floatFromInt(c01.a)) * w01 + @as(f32, @floatFromInt(c11.a)) * w11),
    };
}

const EllipsisPlan = struct {
    prefix_len: usize,
    append_ellipsis: bool,
    rendered_width: f32,
};

fn computeTextAdvance(
    font_opt: ?font_v1.Font,
    cache_opt: ?*font_v1.GlyphCache,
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
    font_opt: ?font_v1.Font,
    cache_opt: ?*font_v1.GlyphCache,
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

fn drawTextEnhanced(
    allocator: std.mem.Allocator,
    target: RenderTarget,
    page: *const pipeline.PageContext,
    cache_opt: ?*font_v1.GlyphCache,
    cmd: stacking.RenderCommand,
    extra: ?*const pipeline.NodePaintExtra,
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
    font_opt: ?font_v1.Font,
    cache_opt: ?*font_v1.GlyphCache,
    prefix: []const u8,
    append_ellipsis: bool,
    start_x: f32,
    baseline: f32,
    rendered_w: f32,
    fs: f32,
    sh: compositing.TextShadow,
    opacity: f32,
    clip_state: ClipState,
) RasterError!void {
    const pad: i32 = @as(i32, @intFromFloat(@ceil(sh.blur_radius * 1.5))) + 2;
    const text_box: layout_v2.Rect = .{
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
    if (total_px == 0 or total_px > pipeline.max_viewport_pixels) return;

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
        layout_v2.Color.white,
        1.0,
        local_clip_state,
        .{},
    );

    var i: usize = 0;
    while (i < total_px) : (i += 1) {
        alpha[i] = mask_layer.pixels[i * 4 + 3];
    }

    effects.blurAlphaSeparable(alpha, scratch, bw, bh, sh.blur_radius, 0);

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
    color: layout_v2.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const size = @max(2.0, fs * 0.35);
    const rect: layout_v2.Rect = .{ .x = x + (w - size) / 2.0, .y = baseline - fs * 0.36 - size / 2.0, .w = size, .h = size };
    const radii = gradient.ResolvedCornerRadii.uniform(size / 2.0, size, size);
    if (xf.is_identity) {
        drawRoundedRect(target, rect, radii, color, opacity, clip_state);
    } else {
        drawRoundedRectTransformed(target, rect, radii, color, opacity, clip_state, xf);
    }
}

fn drawTextRun(
    target: RenderTarget,
    font_opt: ?font_v1.Font,
    cache_opt: ?*font_v1.GlyphCache,
    prefix: []const u8,
    append_ellipsis: bool,
    start_x: f32,
    baseline: f32,
    fs: f32,
    color: layout_v2.Color,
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
                        if (cp == pipeline.password_bullet and gid == 0) {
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
            if (cp == pipeline.password_bullet) {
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
                    const px_rect: layout_v2.Rect = .{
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
    glyph: font_v1.Bitmap,
    dst_x: i32,
    dst_y: i32,
    color: layout_v2.Color,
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
    glyph: font_v1.Bitmap,
    dst_x: f32,
    dst_y: f32,
    color: layout_v2.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    const g_rect: layout_v2.Rect = .{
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
