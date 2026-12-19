const media = @import("root.zig");

var rgba_buf: [64]u8 = undefined;
var idat_buf: [128]u8 = undefined;
var raw_buf: [128]u8 = undefined;

pub export fn browser_media_probe_width(ptr: [*]const u8, len: usize) u32 {
    const header = media.probeHeader(ptr[0..len]) catch return 0;
    return header.width;
}

pub export fn browser_media_decode_png_premul(ptr: [*]const u8, len: usize) u32 {
    const limits: media.Limits = .{
        .max_width = 4,
        .max_height = 4,
        .max_pixels = 16,
        .max_compressed_bytes = 128,
        .max_chunks = 16,
    };
    const surf = media.decodePngInto(
        ptr[0..len],
        limits,
        .premultiplied,
        &rgba_buf,
        &idat_buf,
        &raw_buf,
    ) catch return 0;
    return @intCast(surf.pixelCount());
}

pub export fn browser_media_decode_jpeg(ptr: [*]const u8, len: usize) u32 {
    const limits: media.Limits = .{
        .max_width = 4,
        .max_height = 4,
        .max_pixels = 16,
        .max_compressed_bytes = 4096,
        .max_chunks = 64,
    };
    const surf = media.decodeJpegInto(
        ptr[0..len],
        limits,
        .straight,
        &rgba_buf,
    ) catch return 0;
    return @intCast(surf.pixelCount());
}
