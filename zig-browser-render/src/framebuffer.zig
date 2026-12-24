const std = @import("std");
const layout_mod = @import("layout");
const page = @import("page.zig");
const clip_state = @import("clip_state.zig");
const blend_mode = @import("blend_mode.zig");

const IntClip = clip_state.IntClip;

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
            width > page.max_viewport_dim or height > page.max_viewport_dim)
        {
            return error.InvalidDimensions;
        }
        const count: u64 = @as(u64, width) * @as(u64, height);
        if (count > page.max_viewport_pixels) return error.InvalidDimensions;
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

    pub fn clear(self: *Framebuffer, color: layout_mod.Color) void {
        var i: usize = 0;
        while (i < self.pixels.len) : (i += 4) {
            self.pixels[i] = color.r;
            self.pixels[i + 1] = color.g;
            self.pixels[i + 2] = color.b;
            self.pixels[i + 3] = color.a;
        }
    }

    pub fn clearRect(self: *Framebuffer, rect: IntClip, color: layout_mod.Color) void {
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

    pub fn getPixel(self: *const Framebuffer, x: u32, y: u32) layout_mod.Color {
        if (x >= self.width or y >= self.height) return layout_mod.Color.transparent;
        const off = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return .{
            .r = self.pixels[off],
            .g = self.pixels[off + 1],
            .b = self.pixels[off + 2],
            .a = self.pixels[off + 3],
        };
    }

    /// Blends a straight-alpha source pixel onto the framebuffer using Porter-Duff `source-over`.
    pub fn blendPixel(self: *Framebuffer, x: u32, y: u32, color: layout_mod.Color, coverage: f32) void {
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

    pub fn blendPremulAt(self: *Framebuffer, off: usize, sr_p: f32, sg_p: f32, sb_p: f32, sa: f32) void {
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

    pub fn blendModePremulAt(
        self: *Framebuffer,
        off: usize,
        mode: blend_mode.MixBlendMode,
        sr_p: f32,
        sg_p: f32,
        sb_p: f32,
        sa: f32,
    ) void {
        const da: f32 = @as(f32, @floatFromInt(self.pixels[off + 3])) / 255.0;
        const dr_p = (@as(f32, @floatFromInt(self.pixels[off])) / 255.0) * da;
        const dg_p = (@as(f32, @floatFromInt(self.pixels[off + 1])) / 255.0) * da;
        const db_p = (@as(f32, @floatFromInt(self.pixels[off + 2])) / 255.0) * da;
        const res = blend_mode.compositeBlendPremul(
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

pub fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}
