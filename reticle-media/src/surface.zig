//! The decoded image and the limits that every decoder enforces.

const std = @import("std");

pub const AlphaMode = enum {
    straight,
    premultiplied,
};

/// Bounds on what a decoder accepts. They are checked before any allocation
/// whose size comes from the input.
pub const Limits = struct {
    max_width: u32 = 32768,
    max_height: u32 = 32768,
    /// Pixels in the decoded surface, after any JPEG reduction.
    max_pixels: u64 = 64 * 1024 * 1024,
    max_compressed_bytes: usize = 256 * 1024 * 1024,
    max_chunks: usize = 65536,

    pub const DimensionError = error{
        InvalidDimensions,
        DimensionsExceedLimit,
        PixelBudgetExceeded,
    };

    /// The axes of the original image must fit even when decoding at a smaller size.
    pub fn validateSourceDimensions(self: Limits, width: u32, height: u32) DimensionError!void {
        if (width == 0 or height == 0) return error.InvalidDimensions;
        if (width > self.max_width or height > self.max_height) return error.DimensionsExceedLimit;
    }

    /// Returns the pixel count of an image that is within these limits.
    pub fn validateDimensions(self: Limits, width: u32, height: u32) DimensionError!u64 {
        try self.validateSourceDimensions(width, height);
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

    /// The pixel in column `x` of row `y`, or transparent black outside of the
    /// image.
    pub fn pixelAt(self: RgbaSurface, x: u32, y: u32) [4]u8 {
        if (x >= self.width or y >= self.height) return @splat(0);
        const offset = (@as(usize, y) * @as(usize, self.width) + @as(usize, x)) * 4;
        return self.pixels[offset..][0..4].*;
    }

    pub fn toPremultipliedInPlace(self: *RgbaSurface) void {
        self.assertInvariants();
        if (self.alpha_mode == .premultiplied) return;
        var i: usize = 0;
        while (i < self.pixels.len) : (i += 4) {
            const a = self.pixels[i + 3];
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

/// Whether two byte ranges share a byte. An empty range shares none.
pub fn overlap(a: []const u8, b: []const u8) bool {
    if (a.len == 0 or b.len == 0) return false;
    const x = @intFromPtr(a.ptr);
    const y = @intFromPtr(b.ptr);
    return if (x <= y) y - x < a.len else x - y < b.len;
}

pub fn premulChannel(channel: u8, alpha: u8) u8 {
    return @intCast((@as(u16, channel) * alpha + 127) / 255);
}
