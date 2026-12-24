const std = @import("std");

pub const max_png_dim: u32 = 4096;
pub const max_png_pixels: u64 = 4096 * 4096;

pub const EncodeError = error{
    InvalidDimensions,
    BufferTooSmall,
    OutOfMemory,
};

const png_signature = [8]u8{ 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a };

/// Encodes an RGBA8888 pixel buffer into a valid, spec-compliant PNG byte slice
/// using zlib stored (uncompressed) DEFLATE blocks.
pub fn encodeRgba(
    allocator: std.mem.Allocator,
    width: u32,
    height: u32,
    pixels: []const u8,
) EncodeError![]u8 {
    if (width == 0 or height == 0 or width > max_png_dim or height > max_png_dim) {
        return error.InvalidDimensions;
    }
    const pixel_count: u64 = @as(u64, width) * @as(u64, height);
    if (pixel_count > max_png_pixels) return error.InvalidDimensions;
    const expected_bytes: usize = @intCast(pixel_count * 4);
    if (pixels.len < expected_bytes) return error.BufferTooSmall;

    const row_bytes: usize = @as(usize, width) * 4;
    const raw_len: usize = @as(usize, height) * (1 + row_bytes);

    // Build zlib stream: 2-byte header + stored DEFLATE blocks + 4-byte Adler-32.
    const max_block: usize = 65535;
    const num_blocks: usize = if (raw_len == 0) 1 else (raw_len + max_block - 1) / max_block;
    const zlib_len: usize = 2 + raw_len + num_blocks * 5 + 4;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, 8 + (12 + 13) + (12 + zlib_len) + 12);

    try out.appendSlice(allocator, &png_signature);

    // IHDR chunk
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], height, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // color type: RGBA
    ihdr[10] = 0; // compression
    ihdr[11] = 0; // filter
    ihdr[12] = 0; // interlace
    try appendChunk(allocator, &out, "IHDR", &ihdr);

    // Build filtered scanlines (filter type 0 = None per row) and zlib wrapper.
    var raw = try allocator.alloc(u8, raw_len);
    defer allocator.free(raw);

    var y: usize = 0;
    while (y < height) : (y += 1) {
        const dst_off = y * (1 + row_bytes);
        raw[dst_off] = 0;
        const src_off = y * row_bytes;
        @memcpy(raw[dst_off + 1 .. dst_off + 1 + row_bytes], pixels[src_off .. src_off + row_bytes]);
    }

    var zlib = try std.ArrayList(u8).initCapacity(allocator, zlib_len);
    defer zlib.deinit(allocator);

    // Zlib header: CMF=0x78 (DEFLATE, 32K window), FLG=0x01 (FCHECK makes 0x7801 % 31 == 0).
    try zlib.appendSlice(allocator, &.{ 0x78, 0x01 });

    var offset: usize = 0;
    while (offset < raw.len) {
        const remaining = raw.len - offset;
        const chunk_len: u16 = @intCast(@min(remaining, max_block));
        const is_final: u8 = if (offset + chunk_len >= raw.len) 1 else 0;
        try zlib.append(allocator, is_final);
        var len_bytes: [4]u8 = undefined;
        std.mem.writeInt(u16, len_bytes[0..2], chunk_len, .little);
        std.mem.writeInt(u16, len_bytes[2..4], ~chunk_len, .little);
        try zlib.appendSlice(allocator, &len_bytes);
        try zlib.appendSlice(allocator, raw[offset .. offset + chunk_len]);
        offset += chunk_len;
    }

    const adler = adler32(raw);
    var adler_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler_bytes, adler, .big);
    try zlib.appendSlice(allocator, &adler_bytes);

    try appendChunk(allocator, &out, "IDAT", zlib.items);
    try appendChunk(allocator, &out, "IEND", &.{});

    return out.toOwnedSlice(allocator);
}

fn appendChunk(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    chunk_type: *const [4]u8,
    data: []const u8,
) EncodeError!void {
    var len_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_buf, @intCast(data.len), .big);
    try out.appendSlice(allocator, &len_buf);
    try out.appendSlice(allocator, chunk_type);
    try out.appendSlice(allocator, data);

    var crc = std.hash.Crc32.init();
    crc.update(chunk_type);
    crc.update(data);
    var crc_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc_buf, crc.final(), .big);
    try out.appendSlice(allocator, &crc_buf);
}

fn adler32(data: []const u8) u32 {
    const mod: u32 = 65521;
    var s1: u32 = 1;
    var s2: u32 = 0;
    for (data) |b| {
        s1 = (s1 + b) % mod;
        s2 = (s2 + s1) % mod;
    }
    return (s2 << 16) | s1;
}
