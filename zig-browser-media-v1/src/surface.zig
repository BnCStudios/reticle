const std = @import("std");

pub const AlphaMode = enum {
    straight,
    premultiplied,
};

pub const Limits = struct {
    max_width: u32 = 4096,
    max_height: u32 = 4096,
    max_pixels: u64 = 4096 * 4096,
    max_compressed_bytes: usize = 16 * 1024 * 1024,
    max_chunks: usize = 4096,

    pub fn validateDimensions(self: Limits, width: u32, height: u32) !u64 {
        if (width == 0 or height == 0) return error.InvalidDimensions;
        if (width > self.max_width or height > self.max_height) return error.DimensionsExceedLimit;
        const pixels: u64 = @as(u64, width) * @as(u64, height);
        if (pixels > self.max_pixels) return error.PixelBudgetExceeded;
        return pixels;
    }
};

pub const RgbaSurface = struct {
    width: u32,
    height: u32,
    alpha_mode: AlphaMode,
    pixels: []u8,

    pub fn stride(self: RgbaSurface) usize {
        return @as(usize, self.width) * 4;
    }

    pub fn pixelCount(self: RgbaSurface) usize {
        return @as(usize, self.width) * @as(usize, self.height);
    }

    pub fn byteLen(self: RgbaSurface) usize {
        return self.pixelCount() * 4;
    }

    pub fn assertInvariants(self: RgbaSurface) void {
        std.debug.assert(self.width > 0);
        std.debug.assert(self.height > 0);
        std.debug.assert(self.pixels.len == self.byteLen());
    }

    pub fn pixelAt(self: RgbaSurface, x: u32, y: u32) [4]u8 {
        std.debug.assert(x < self.width and y < self.height);
        const offset = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return self.pixels[offset..][0..4].*;
    }

    pub fn toPremultipliedInPlace(self: *RgbaSurface) void {
        self.assertInvariants();
        if (self.alpha_mode == .premultiplied) return;
        var i: usize = 0;
        while (i < self.pixels.len) : (i += 4) {
            const a: u16 = self.pixels[i + 3];
            self.pixels[i + 0] = premulChannel(self.pixels[i + 0], a);
            self.pixels[i + 1] = premulChannel(self.pixels[i + 1], a);
            self.pixels[i + 2] = premulChannel(self.pixels[i + 2], a);
        }
        self.alpha_mode = .premultiplied;
    }

    pub fn deinit(self: *RgbaSurface, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }
};

pub fn premulChannel(channel: u8, alpha: u16) u8 {
    return @intCast((@as(u16, channel) * alpha + 127) / 255);
}
