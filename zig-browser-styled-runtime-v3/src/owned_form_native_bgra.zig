//! Pure-Zig final device-pixel sink for a closed ordinary paint profile.
//! Producers must project every ordered instance/material from one certified
//! layout. Nothing here recognizes HTML, SVG, page glyph IDs or permissions.
const std = @import("std");
// Keep this type in the painter module. The application adapts its
// independent semantic lease by value; no Zig source is imported twice.
pub const Revision = struct {
    nonce: [16]u8,
    revision: u64,
};

pub const Pixel = [4]u8; // opaque BGRA, little-endian wl_shm XRGB8888 payload
pub const Rgb = [3]u8;
pub const max_side = 1024;
pub const max_commands = 512;

pub const Bounds = struct {
    x: i32,
    y: i32,
    w: u32,
    h: u32,

    fn valid(b: Bounds) bool {
        return b.x >= -max_side and b.y >= -max_side and b.x < 2 * max_side and b.y < 2 * max_side and
            b.w > 0 and b.h > 0 and b.w <= max_side and b.h <= max_side;
    }
};

pub const Draw = union(enum) {
    rect: struct { bounds: Bounds, rgb: Rgb },
    /// Actual coverage from the certified font face's typed outline. Empty
    /// glyphs are counted separately by preflight, not invented as rectangles.
    glyph: struct { bounds: Bounds, rgb: Rgb, coverage: []const u16 },
};

pub const Receipt = struct {
    revision: Revision,
    width: u32,
    height: u32,
    ordered_draws: u32,
    glyph_draws: u32,
    glyph_covered_samples: u32, // includes legitimate overlaps
    bytes_sha256: [32]u8,
};

pub const Frame = struct {
    allocator: std.mem.Allocator,
    pixels: []const Pixel,
    receipt: Receipt,

    pub fn deinit(self: *Frame) void {
        self.allocator.free(self.pixels);
        self.* = undefined;
    }
};

fn bgra(rgb: Rgb) Pixel {
    return .{ rgb[2], rgb[1], rgb[0], 255 };
}

fn over(dst: Pixel, src: Pixel, alpha: u16) Pixel {
    const a: u32 = alpha;
    var p: Pixel = .{ 0, 0, 0, 255 };
    for (0..3) |i| {
        const weighted = @as(u32, src[i]) * a + @as(u32, dst[i]) * (65535 - a);
        p[i] = @intCast((weighted + 32767) / 65535);
    }
    return p;
}

/// No caller-visible buffer is mutated. Reject incomplete known material
/// census, invalid masks, or missing glyph ink before ownership is returned.
/// This does not certify the order itself: only the frame planner has that
/// authority and must reject any unsupported PaintEvent or instance up front.
pub fn raster(a: std.mem.Allocator, rev: Revision, width: u32, height: u32, canvas: Rgb, commands: []const Draw, planned_elts: usize) !Frame {
    if (width == 0 or width > max_side or height == 0 or height > max_side or
        commands.len != planned_elts or commands.len == 0 or commands.len > max_commands)
        return error.UnprovedOwnedFormRaster;
    for (commands) |item| {
        switch (item) {
            .rect => |r| if (!r.bounds.valid()) return error.UnprovedOwnedFormRaster,
            .glyph => |g| {
                if (!g.bounds.valid() or g.coverage.len != @as(usize, g.bounds.w) * g.bounds.h)
                    return error.UnprovedOwnedFormRaster;
            },
        }
    }

    const pixels = try a.alloc(Pixel, @as(usize, width) * height);
    errdefer a.free(pixels);
    @memset(pixels, bgra(canvas));
    var glyphs: u32 = 0;
    var coverage_samples: u32 = 0;
    for (commands) |item| {
        const b = switch (item) {
            .rect => |r| r.bounds,
            .glyph => |g| g.bounds,
        };
        const viewport_w: i32 = @intCast(width);
        const viewport_h: i32 = @intCast(height);
        const left: i32 = @max(0, b.x);
        const top: i32 = @max(0, b.y);
        const right = @min(viewport_w, b.x + @as(i32, @intCast(b.w)));
        const bottom = @min(viewport_h, b.y + @as(i32, @intCast(b.h)));
        if (left >= right or top >= bottom) continue;
        const src = bgra(switch (item) {
            .rect => |r| r.rgb,
            .glyph => |g| g.rgb,
        });
        if (item == .glyph) glyphs += 1;
        var y = top;
        while (y < bottom) : (y += 1) {
            var x = left;
            while (x < right) : (x += 1) {
                const i: usize = @as(usize, @intCast(y)) * width + @as(usize, @intCast(x));
                switch (item) {
                    .rect => pixels[i] = src,
                    .glyph => |g| {
                        const j: usize = @as(usize, @intCast(y - b.y)) * b.w + @as(usize, @intCast(x - b.x));
                        const alpha = g.coverage[j];
                        if (alpha == 0) continue;
                        coverage_samples += 1;
                        pixels[i] = over(pixels[i], src, alpha);
                    },
                }
            }
        }
    }
    if (coverage_samples == 0) return error.UnprovedOwnedFormRaster;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(pixels), &digest, .{});
    return .{
        .allocator = a,
        .pixels = pixels,
        .receipt = .{
            .revision = rev,
            .width = width,
            .height = height,
            .ordered_draws = @intCast(commands.len),
            .glyph_draws = glyphs,
            .glyph_covered_samples = coverage_samples,
            .bytes_sha256 = digest,
        },
    };
}

test "ordered rect, clipped partial glyph, opaque device bytes, atomic census" {
    const a = std.testing.allocator;
    const r = Revision{ .nonce = @splat(8), .revision = 4 };
    const c = [_]Draw{
        .{ .rect = .{ .bounds = .{ .x = 0, .y = 0, .w = 2, .h = 1 }, .rgb = .{ 32, 64, 96 } } },
        .{ .glyph = .{ .bounds = .{ .x = -1, .y = 0, .w = 2, .h = 1 }, .rgb = .{ 0, 0, 0 }, .coverage = &.{ 65535, 32768 } } },
    };
    try std.testing.expectError(error.UnprovedOwnedFormRaster, raster(a, r, 2, 2, @splat(255), &c, 1));
    var frame = try raster(a, r, 2, 2, @splat(255), &c, 2);
    defer frame.deinit();
    try std.testing.expectEqualDeep(Pixel{ 48, 32, 16, 255 }, frame.pixels[0]);
    try std.testing.expectEqualDeep(Pixel{ 96, 64, 32, 255 }, frame.pixels[1]);
    try std.testing.expectEqualDeep(Pixel{ 255, 255, 255, 255 }, frame.pixels[2]);
    try std.testing.expectEqual(@as(u32, 1), frame.receipt.glyph_covered_samples);
}
