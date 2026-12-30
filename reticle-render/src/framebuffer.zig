const std = @import("std");
const layout_mod = @import("layout");
const page = @import("page.zig");
const clip_state = @import("clip_state.zig");
const pixel_ops = @import("pixel_ops.zig");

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
        const fb = try uninitialized(allocator, width, height);
        @memset(fb.pixels, 0);
        return fb;
    }

    /// Only for a full paint that will clear every pixel.
    pub fn uninitialized(allocator: std.mem.Allocator, width: u32, height: u32) RasterError!Framebuffer {
        if (width == 0 or height == 0 or
            width > page.max_viewport_dim or height > page.max_viewport_dim)
        {
            return error.InvalidDimensions;
        }
        const count: u64 = @as(u64, width) * @as(u64, height);
        if (count > page.max_viewport_pixels) return error.InvalidDimensions;
        const pixels = try allocator.alloc(u8, @intCast(count * 4));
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
        self.clearRect(.full(self.width, self.height), color);
    }

    pub fn clearRect(self: *Framebuffer, rect: IntClip, color: layout_mod.Color) void {
        const clamped = rect.intersect(IntClip.full(self.width, self.height));
        if (clamped.isEmpty()) return;
        const pixels: [][4]u8 = @ptrCast(self.pixels);
        const x0: usize = @intCast(clamped.x0);
        const x1: usize = @intCast(clamped.x1);
        for (@intCast(clamped.y0)..@intCast(clamped.y1)) |y| {
            const row = pixels[y * self.width ..][0..self.width];
            @memset(row[x0..x1], .{ color.r, color.g, color.b, color.a });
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
        if (x >= self.width or y >= self.height) return;
        const alpha = pixel_ops.unitToByte(coverage);
        if (alpha == 0 or color.a == 0) return;
        const off = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        const px = self.pixels[off..][0..4];
        storeStraight(px, pixel_ops.overCovered(pixel_ops.premultiply(color, color.a), loadStraight(px), alpha));
    }
};

/// Reads a straight-alpha pixel as a premultiplied one.
pub inline fn loadStraight(px: *const [4]u8) pixel_ops.Rgba {
    if (px[3] == 255) return px.*;
    return pixel_ops.premultiply(.{ .r = px[0], .g = px[1], .b = px[2], .a = px[3] }, px[3]);
}

pub inline fn storeStraight(px: *[4]u8, value: pixel_ops.Rgba) void {
    px.* = if (value[3] == 255) value else pixel_ops.unpremultiply(value);
}

pub fn clampByte(v: f32) u8 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 255.0)));
}
