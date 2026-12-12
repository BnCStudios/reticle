//! Deterministic PNG transport for an already-computed native gradient.
//! No external image fetch, byte interpretation, or compression dependency.
const std = @import("std");
const cascade = @import("cascade");
pub const max_pixels = 24_576;

fn u32bytes(n: u32) [4]u8 {
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, n, .big);
    return bytes;
}
fn chunk(dst: []u8, name: *const [4]u8, bytes: []const u8) usize {
    @memcpy(dst[0..4], &u32bytes(@intCast(bytes.len)));
    @memcpy(dst[4..8], name);
    @memcpy(dst[8..][0..bytes.len], bytes);
    const range = dst[4 .. 8 + bytes.len];
    @memcpy(dst[8 + bytes.len ..][0..4], &u32bytes(std.hash.Crc32.hash(range)));
    return 12 + bytes.len;
}
pub fn encode(a: std.mem.Allocator, g: cascade.StaticBackground.Conic.Gradient, w: u32, h: u32) ![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > max_pixels) return error.ConicRasterLimit;
    const channels: u32 = if (g.hasAlpha()) 4 else 3;
    const stride = w * channels + 1;
    const byte_count = stride * h;
    const raw = try a.alloc(u8, byte_count);
    defer a.free(raw);
    for (0..h) |y| {
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        if (g.axis == .toward_top) {
            const pixel = g.rgba(w, h, 0, @intCast(y));
            for (0..w) |x| @memcpy(row[1 + x * channels ..][0..channels], pixel[0..channels]);
        } else for (0..w) |x| @memcpy(row[1 + x * channels ..][0..channels], g.rgba(w, h, @intCast(x), @intCast(y))[0..channels]);
    }
    return encodeRows(a, raw, w, h, channels);
}

/// Bound only the emitted crop. The source tile retains its original
/// positioning dimensions and modulo phase, including a painted border.
pub fn encodeAperture(a: std.mem.Allocator, g: cascade.StaticBackground.Conic.Gradient, aperture: @import("intake").ConicAperture.Used) ![]u8 {
    const w = aperture.crop.w;
    const h = aperture.crop.h;
    if (w == 0 or h == 0 or aperture.tile.w == 0 or aperture.tile.h == 0 or g.hasAlpha() or g.axis != .conic or
        @as(u64, w) * h > @import("intake").ConicAperture.max_pixels)
        return error.ConicRasterLimit;
    const stride = w * 3 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    for (0..h) |y| {
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        for (0..w) |x| {
            const u = aperture.at(@intCast(x), @intCast(y));
            row[1 + x * 3 ..][0..3].* = g.pixel(aperture.tile.w, aperture.tile.h, u[0], u[1]);
        }
    }
    return encodeRows(a, raw, w, h, 3);
}

/// Device-space raster tile whose final opaque RGB pixels have already been
/// computed by the native compositor, not raw-author PNG or SVG data.
pub fn encodeOpaqueTile(a: std.mem.Allocator, pixels: []const [3]u8, w: u32, h: u32) ![]u8 {
    if (w == 0 or h == 0 or w > 128 or h > 128 or w * h > 4096 or pixels.len != w * h)
        return error.NativeTileRasterLimit;
    const stride = w * 3 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    for (0..h) |y| {
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        @memcpy(row[1..], std.mem.sliceAsBytes(pixels[y * w ..][0..w]));
    }
    return encodeRows(a, raw, w, h, 3);
}

pub fn encodeRgbaTile(a: std.mem.Allocator, pixels: []const [4]u8, w: u32, h: u32) ![]u8 {
    if (w == 0 or h == 0 or w > 256 or h > 256 or w * h > 4096 or pixels.len != w * h)
        return error.NativeTileRasterLimit;
    const stride = w * 4 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    for (0..h) |y| {
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        @memcpy(row[1..], std.mem.sliceAsBytes(pixels[y * w ..][0..w]));
    }
    return encodeRows(a, raw, w, h, 4);
}

pub fn encodeLayered(a: std.mem.Allocator, layers: cascade.StaticBackground.Layered.Resolved, w: u32, h: u32, x0: u32, y0: u32) ![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > 400_000) return error.LayeredRasterLimit;
    const stride = w * 3 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    for (0..h) |yy| {
        const y: u32 = @intCast(yy);
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        for (0..w) |xx| {
            const x: u32 = @intCast(xx);
            row[1 + x * 3 ..][0..3].* = layers.pixel(w, h, x, y, x0 + x, y0 + y);
        }
    }
    return encodeRows(a, raw, w, h, 3);
}

pub fn encodeDiagonalLinear(a: std.mem.Allocator, value: cascade.StaticBackground.DiagonalLinear.Gradient, w: u32, h: u32, x0: u32, y0: u32) ![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > cascade.StaticBackground.DiagonalLinear.max_pixels)
        return error.LayeredRasterLimit;
    const stride = w * 3 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    for (0..h) |yy| {
        const y: u32 = @intCast(yy);
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        for (0..w) |xx| {
            const x: u32 = @intCast(xx);
            row[1 + x * 3 ..][0..3].* = value.pixel(w, h, x, y, x0 + x, y0 + y);
        }
    }
    return encodeRows(a, raw, w, h, 3);
}

pub fn encodeLocalPolygon(a: std.mem.Allocator, g: cascade.OrthogonalClip.Geometry, ink: [3]u8, canvas: [3]u8, w: u32, h: u32) ![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > 80_000) return error.LocalPolygonRasterLimit;
    const stride = w * 3 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    const coverage = @import("polygon_coverage.zig");
    for (0..h) |y| {
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        for (0..w) |x| {
            const a8 = coverage.alpha(g.points[0..g.count], @intCast(x), @intCast(y));
            const rgb = switch (a8) {
                0 => canvas,
                128 => [3]u8{ coverage.opaqueHalf(ink[0], canvas[0]), coverage.opaqueHalf(ink[1], canvas[1]), coverage.opaqueHalf(ink[2], canvas[2]) },
                255 => ink,
                else => return error.LocalPolygonRasterLimit,
            };
            row[1 + x * 3 ..][0..3].* = rgb;
        }
    }
    return encodeRows(a, raw, w, h, 3);
}

pub fn encodePeelRgb(a: std.mem.Allocator, pixels: []const [3]u8, w: u32, h: u32) ![]u8 {
    if (w == 0 or h == 0 or @as(u64, w) * h > 100_000 or pixels.len != w * h) return error.UnprovedCalibratedPeelScope;
    const stride = w * 3 + 1;
    const raw = try a.alloc(u8, stride * h);
    defer a.free(raw);
    for (0..h) |y| {
        const row = raw[y * stride ..][0..stride];
        row[0] = 0;
        @memcpy(row[1..], std.mem.sliceAsBytes(pixels[y * w ..][0..w]));
    }
    return encodeRows(a, raw, w, h, 3);
}

fn encodeRows(a: std.mem.Allocator, raw: []const u8, w: u32, h: u32, channels: u32) ![]u8 {
    const byte_count = raw.len;
    const z = try a.alloc(u8, 2 + byte_count + 5 * ((byte_count + 65534) / 65535) + 4);
    defer a.free(z);
    z[0..2].* = .{ 0x78, 0x01 };
    var src: usize = 0;
    var at: usize = 2;
    while (src < raw.len) {
        const n: u16 = @intCast(@min(raw.len - src, 65535));
        z[at] = @intFromBool(src + n == raw.len);
        std.mem.writeInt(u16, z[at + 1 ..][0..2], n, .little);
        std.mem.writeInt(u16, z[at + 3 ..][0..2], ~n, .little);
        @memcpy(z[at + 5 ..][0..n], raw[src..][0..n]);
        at += 5 + @as(usize, n);
        src += n;
    }
    @memcpy(z[at..][0..4], &u32bytes(std.hash.Adler32.hash(raw)));
    const png = try a.alloc(u8, 8 + 25 + (12 + z.len) + 12);
    png[0..8].* = .{ 137, 80, 78, 71, 13, 10, 26, 10 };
    var info: [13]u8 = undefined;
    @memcpy(info[0..4], &u32bytes(w));
    @memcpy(info[4..8], &u32bytes(h));
    info[8..13].* = .{ 8, if (channels == 4) 6 else 2, 0, 0, 0 };
    at = 8 + chunk(png[8..], "IHDR", &info);
    at += chunk(png[at..], "IDAT", z);
    at += chunk(png[at..], "IEND", "");
    std.debug.assert(at == png.len);
    return png;
}

test "native opaque tile limits and fixed transport" {
    const alloc = std.testing.allocator;
    const sample: [4][3]u8 = .{ .{ 1, 2, 3 }, .{ 4, 5, 6 }, .{ 7, 8, 9 }, .{ 10, 11, 12 } };
    const png = try encodeOpaqueTile(alloc, &sample, 2, 2);
    defer alloc.free(png);
    try std.testing.expectEqualSlices(u8, &.{ 137, 80, 78, 71, 13, 10, 26, 10 }, png[0..8]);
    try std.testing.expectEqualStrings("IHDR", png[12..16]);
    try std.testing.expectEqualStrings("IDAT", png[37..41]);
    try std.testing.expectEqualStrings("IEND", png[png.len - 8 ..][0..4]);
    try std.testing.expectError(error.NativeTileRasterLimit, encodeOpaqueTile(alloc, &sample, 0, 2));
    try std.testing.expectError(error.NativeTileRasterLimit, encodeOpaqueTile(alloc, &sample, 2, 3));
    try std.testing.expectError(error.NativeTileRasterLimit, encodeOpaqueTile(alloc, &sample, 129, 1));
}
