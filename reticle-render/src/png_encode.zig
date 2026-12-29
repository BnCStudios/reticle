const std = @import("std");

/// A picture of a whole document can be larger than a viewport.
pub const max_png_dim: u32 = 16384;
pub const max_png_pixels: u64 = 2 * 4096 * 4096;
/// Bytes that one stored DEFLATE block can hold.
const max_block = 65535;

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
    const num_blocks = (raw_len + max_block - 1) / max_block;
    const zlib_len: usize = 2 + raw_len + num_blocks * 5 + 4;

    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], height, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // color type: RGBA
    ihdr[10] = 0; // compression
    ihdr[11] = 0; // filter
    ihdr[12] = 0; // interlace

    const chunk_extra = 12;
    var out: Output = .{ .bytes = try allocator.alloc(u8, png_signature.len + (chunk_extra + ihdr.len) + (chunk_extra + zlib_len) + chunk_extra) };
    out.put(&png_signature);

    const header = out.beginChunk("IHDR", ihdr.len);
    out.put(&ihdr);
    out.endChunk(header);

    const data = out.beginChunk("IDAT", zlib_len);
    // CMF=0x78 (DEFLATE, 32K window), FLG=0x01 (FCHECK makes 0x7801 % 31 == 0).
    out.put(&.{ 0x78, 0x01 });
    var stored: Stored = .{ .out = &out, .left = raw_len };
    for (0..height) |y| {
        stored.put(&.{0}); // filter: none
        stored.put(pixels[y * row_bytes ..][0..row_bytes]);
    }
    std.debug.assert(stored.left == 0 and stored.room == 0);
    out.putInt(u32, stored.adler.adler, .big);
    out.endChunk(data);

    out.endChunk(out.beginChunk("IEND", 0));
    std.debug.assert(out.len == out.bytes.len);
    return out.bytes;
}

/// The finished file, whose length is known before its first byte.
const Output = struct {
    bytes: []u8,
    len: usize = 0,

    fn put(self: *Output, bytes: []const u8) void {
        @memcpy(self.bytes[self.len..][0..bytes.len], bytes);
        self.len += bytes.len;
    }

    fn putInt(self: *Output, comptime T: type, value: T, endian: std.builtin.Endian) void {
        std.mem.writeInt(T, self.bytes[self.len..][0..@sizeOf(T)], value, endian);
        self.len += @sizeOf(T);
    }

    /// Returns where the bytes start that the chunk's checksum covers.
    fn beginChunk(self: *Output, chunk_type: *const [4]u8, len: usize) usize {
        self.putInt(u32, @intCast(len), .big);
        const start = self.len;
        self.put(chunk_type);
        return start;
    }

    fn endChunk(self: *Output, start: usize) void {
        self.putInt(u32, crc32(self.bytes[start..self.len]), .big);
    }
};

/// Splits what is put into it into stored DEFLATE blocks.
const Stored = struct {
    out: *Output,
    /// Bytes still to come, the current block's included.
    left: usize,
    /// Bytes still to come in the current block.
    room: usize = 0,
    adler: std.hash.Adler32 = .{},

    fn put(self: *Stored, bytes: []const u8) void {
        self.adler.update(bytes);
        var rest = bytes;
        while (rest.len > 0) {
            if (self.room == 0) {
                self.room = @min(self.left, max_block);
                self.out.put(&.{@intFromBool(self.room == self.left)});
                self.out.putInt(u16, @intCast(self.room), .little);
                self.out.putInt(u16, ~@as(u16, @intCast(self.room)), .little);
            }
            const n = @min(rest.len, self.room);
            self.out.put(rest[0..n]);
            rest = rest[n..];
            self.room -= n;
            self.left -= n;
        }
    }
};

/// `crc_tables[k][b]` is the CRC of the byte `b` followed by `k` zero bytes.
const crc_tables: [8][256]u32 = tables: {
    @setEvalBranchQuota(20_000);
    var out: [8][256]u32 = undefined;
    for (&out[0], 0..) |*entry, i| {
        var crc: u32 = i;
        for (0..8) |_| crc = if (crc & 1 == 1) 0xedb88320 ^ (crc >> 1) else crc >> 1;
        entry.* = crc;
    }
    for (1..8) |k| for (&out[k], out[k - 1]) |*entry, shorter| {
        entry.* = out[0][shorter & 0xff] ^ (shorter >> 8);
    };
    break :tables out;
};

/// The checksum of PNG chunks. `std.hash.Crc32` gives the same but takes one
/// byte at a time.
fn crc32(data: []const u8) u32 {
    const t = &crc_tables;
    var crc: u32 = 0xffffffff;
    var rest = data;
    while (rest.len >= 8) : (rest = rest[8..]) {
        const low = crc ^ std.mem.readInt(u32, rest[0..4], .little);
        const high = std.mem.readInt(u32, rest[4..8], .little);
        crc = t[7][low & 0xff] ^ t[6][low >> 8 & 0xff] ^ t[5][low >> 16 & 0xff] ^ t[4][low >> 24] ^
            t[3][high & 0xff] ^ t[2][high >> 8 & 0xff] ^ t[1][high >> 16 & 0xff] ^ t[0][high >> 24];
    }
    for (rest) |byte| crc = t[0][(crc ^ byte) & 0xff] ^ (crc >> 8);
    return ~crc;
}
