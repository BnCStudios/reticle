const std = @import("std");
const render = @import("render_v2");

/// Generates a tiny 4x4 solid RGBA PNG and returns its base64 `data:image/png;base64,...` URI.
pub fn makeSolidPngDataUri(allocator: std.mem.Allocator, r: u8, g: u8, b: u8, a: u8) ![]u8 {
    var pixels: [4 * 4 * 4]u8 = undefined;
    var i: usize = 0;
    while (i < pixels.len) : (i += 4) {
        pixels[i] = r;
        pixels[i + 1] = g;
        pixels[i + 2] = b;
        pixels[i + 3] = a;
    }
    const png_bytes = try render.encodePng(allocator, 4, 4, &pixels);
    defer allocator.free(png_bytes);

    const enc_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
    const prefix = "data:image/png;base64,";
    const out = try allocator.alloc(u8, prefix.len + enc_len);
    @memcpy(out[0..prefix.len], prefix);
    _ = std.base64.standard.Encoder.encode(out[prefix.len..], png_bytes);
    return out;
}

pub fn fnv1a64(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

pub fn sha256Pixels(pixels: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(pixels, &digest, .{});
    return digest;
}

pub fn makeChecker2x2Png(allocator: std.mem.Allocator) ![]u8 {
    // 2x2 RGBA: TL=red, TR=green, BL=blue, BR=white
    const rgba = [_]u8{
        255, 0, 0,   255, 0,   255, 0,   255,
        0,   0, 255, 255, 255, 255, 255, 255,
    };
    return render.encodePng(allocator, 2, 2, &rgba);
}

pub fn makeWide4x2Png(allocator: std.mem.Allocator) ![]u8 {
    // 4x2 RGBA: left half pure red, right half pure blue.
    var rgba: [4 * 2 * 4]u8 = undefined;
    var y: usize = 0;
    while (y < 2) : (y += 1) {
        var x: usize = 0;
        while (x < 4) : (x += 1) {
            const off = (y * 4 + x) * 4;
            if (x < 2) {
                rgba[off] = 255;
                rgba[off + 1] = 0;
                rgba[off + 2] = 0;
                rgba[off + 3] = 255;
            } else {
                rgba[off] = 0;
                rgba[off + 1] = 0;
                rgba[off + 2] = 255;
                rgba[off + 3] = 255;
            }
        }
    }
    return render.encodePng(allocator, 4, 2, &rgba);
}
