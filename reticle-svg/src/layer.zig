//! Pixels of a picture, or of a part of it that is composited later.

const std = @import("std");
const svg = @import("svg.zig");
const Work = @import("work.zig").Work;

/// Columns `x0..x1` and rows `y0..y1` of the picture.
pub const Area = struct {
    x0: usize = 0,
    y0: usize = 0,
    x1: usize = 0,
    y1: usize = 0,

    pub fn width(self: Area) usize {
        return self.x1 - self.x0;
    }

    pub fn height(self: Area) usize {
        return self.y1 - self.y0;
    }

    fn isEmpty(self: Area) bool {
        return self.x0 >= self.x1 or self.y0 >= self.y1;
    }

    fn holds(self: Area, other: Area) bool {
        return self.x0 <= other.x0 and self.y0 <= other.y0 and self.x1 >= other.x1 and self.y1 >= other.y1;
    }

    /// Large enough for both, and twice as long towards each side that has to
    /// move, so that it moves few times.
    fn grown(self: Area, other: Area, picture: Area) Area {
        if (self.isEmpty()) return other;
        return .{
            .x0 = if (other.x0 < self.x0) @min(other.x0, self.x0 -| self.width()) else self.x0,
            .y0 = if (other.y0 < self.y0) @min(other.y0, self.y0 -| self.height()) else self.y0,
            .x1 = if (other.x1 > self.x1) @min(picture.x1, @max(other.x1, self.x1 + self.width())) else self.x1,
            .y1 = if (other.y1 > self.y1) @min(picture.y1, @max(other.y1, self.y1 + self.height())) else self.y1,
        };
    }
};

/// What all layers of a render share.
pub const Pool = struct {
    allocator: std.mem.Allocator,
    work: *Work,
    picture: Area,
    /// Pixels that layers may still allocate.
    pixels_left: usize,
};

/// Straight-alpha RGBA of the area drawn so far. The rest is transparent.
pub const Layer = struct {
    area: Area = .{},
    pixels: []u8 = &.{},

    /// Makes room for `needed`, which lies within the picture.
    pub fn cover(self: *Layer, pool: *Pool, needed: Area) svg.SvgError!void {
        if (needed.isEmpty() or self.area.holds(needed)) return;
        const area = self.area.grown(needed, pool.picture);
        const count = area.width() * area.height();
        try pool.work.charge(count);
        if (count > pool.pixels_left) return error.LayerLimitExceeded;
        const pixels = try pool.allocator.alloc(u8, count * 4);
        pool.pixels_left -= count;
        @memset(pixels, 0);

        var next: Layer = .{ .area = area, .pixels = pixels };
        for (self.area.y0..self.area.y1) |y| {
            const from = self.row(y);
            @memcpy(next.row(y)[(self.area.x0 - area.x0) * 4 ..][0..from.len], from);
        }
        self.free(pool);
        self.* = next;
    }

    pub fn free(self: *Layer, pool: *Pool) void {
        pool.pixels_left += self.pixels.len / 4;
        pool.allocator.free(self.pixels);
        self.* = .{};
    }

    pub fn row(self: *const Layer, y: usize) []u8 {
        const stride = self.area.width() * 4;
        return self.pixels[(y - self.area.y0) * stride ..][0..stride];
    }

    /// Draws `top` over this one as a whole. `clip_mask` covers the whole picture.
    pub fn composite(self: *Layer, pool: *Pool, top: *const Layer, opacity: f32, clip_mask: ?[]const u8) svg.SvgError!void {
        if (top.area.isEmpty()) return;
        try pool.work.charge(top.area.width() * top.area.height());
        try self.cover(pool, top.area);
        for (top.area.y0..top.area.y1) |y| {
            const from = top.row(y);
            const to = self.row(y)[(top.area.x0 - self.area.x0) * 4 ..][0..from.len];
            for (top.area.x0..top.area.x1, 0..) |x, column| {
                const i = column * 4;
                const share = if (clip_mask) |m| @as(f32, @floatFromInt(m[y * pool.picture.x1 + x])) / 255.0 else 1.0;
                const color: svg.Color = .{ .r = from[i], .g = from[i + 1], .b = from[i + 2], .a = from[i + 3] };
                blendPixel(to[i..][0..4], color, opacity * share);
            }
        }
    }
};

pub fn blendPixel(pixel: *[4]u8, src: svg.Color, factor: f32) void {
    const sa = (@as(f32, @floatFromInt(src.a)) / 255.0) * std.math.clamp(factor, 0.0, 1.0);
    if (sa <= 1e-4) return;

    const sr = @as(f32, @floatFromInt(src.r)) / 255.0;
    const sg = @as(f32, @floatFromInt(src.g)) / 255.0;
    const sb = @as(f32, @floatFromInt(src.b)) / 255.0;

    const da = @as(f32, @floatFromInt(pixel[3])) / 255.0;
    const dr = @as(f32, @floatFromInt(pixel[0])) / 255.0;
    const dg = @as(f32, @floatFromInt(pixel[1])) / 255.0;
    const db = @as(f32, @floatFromInt(pixel[2])) / 255.0;

    const out_a = sa + da * (1.0 - sa);
    if (out_a <= 1e-5) {
        pixel.* = @splat(0);
        return;
    }

    const out_r = (sr * sa + dr * da * (1.0 - sa)) / out_a;
    const out_g = (sg * sa + dg * da * (1.0 - sa)) / out_a;
    const out_b = (sb * sa + db * da * (1.0 - sa)) / out_a;

    pixel[0] = svg.toByte(out_r * 255.0);
    pixel[1] = svg.toByte(out_g * 255.0);
    pixel[2] = svg.toByte(out_b * 255.0);
    pixel[3] = svg.toByte(out_a * 255.0);
}
