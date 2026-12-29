//! Decoder for the 8-bit, non-interlaced RGB and RGBA PNGs both browsers emit.

const std = @import("std");

pub const max_dimension: u32 = 8192;
pub const signature = [8]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };

pub const Image = struct {
    width: u32,
    height: u32,
    /// Row-major RGBA8888.
    rgba: []const u8,
};

pub const Error = error{ NotPng, CorruptPng, UnsupportedPng, OutOfMemory };

pub fn decode(arena: std.mem.Allocator, bytes: []const u8) Error!Image {
    if (!std.mem.startsWith(u8, bytes, &signature)) return error.NotPng;

    var width: u32 = 0;
    var height: u32 = 0;
    var channels: usize = 0;
    var idat: std.ArrayList(u8) = .empty;
    var ended = false;

    var pos: usize = signature.len;
    while (!ended) {
        if (bytes.len - pos < 12) return error.CorruptPng;
        const len = std.mem.readInt(u32, bytes[pos..][0..4], .big);
        if (len > bytes.len - pos - 12) return error.CorruptPng;
        const kind = bytes[pos + 4 ..][0..4];
        const data = bytes[pos + 8 ..][0..len];
        const crc = std.mem.readInt(u32, bytes[pos + 8 + len ..][0..4], .big);
        if (std.hash.Crc32.hash(bytes[pos + 4 ..][0 .. 4 + len]) != crc) return error.CorruptPng;
        pos += 12 + len;

        if (std.mem.eql(u8, kind, "IHDR")) {
            if (len != 13 or channels != 0) return error.CorruptPng;
            width = std.mem.readInt(u32, data[0..4], .big);
            height = std.mem.readInt(u32, data[4..8], .big);
            if (width == 0 or height == 0) return error.CorruptPng;
            if (width > max_dimension or height > max_dimension) return error.UnsupportedPng;
            if (data[8] != 8 or data[10] != 0 or data[11] != 0 or data[12] != 0) return error.UnsupportedPng;
            channels = switch (data[9]) {
                2 => 3,
                6 => 4,
                else => return error.UnsupportedPng,
            };
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            try idat.appendSlice(arena, data);
        } else if (std.mem.eql(u8, kind, "IEND")) {
            ended = true;
        } else if (kind[0] & 0x20 == 0) {
            // Unknown critical chunks change how pixels must be read.
            return error.UnsupportedPng;
        }
    }
    if (channels == 0) return error.CorruptPng;

    const stride = @as(usize, width) * channels;
    const raw = try arena.alloc(u8, @as(usize, height) * (stride + 1));
    const window = try arena.alloc(u8, std.compress.flate.max_window_len);
    var input: std.Io.Reader = .fixed(idat.items);
    var inflate: std.compress.flate.Decompress = .init(&input, .zlib, window);
    inflate.reader.readSliceAll(raw) catch return error.CorruptPng;

    const rgba = try arena.alloc(u8, @as(usize, width) * height * 4);
    var previous: ?[]const u8 = null;
    for (0..height) |y| {
        const line = raw[y * (stride + 1) ..][0 .. stride + 1];
        const row = line[1..];
        try unfilter(line[0], row, previous, channels);
        previous = row;
        for (0..width) |x| {
            const out = rgba[(y * width + x) * 4 ..][0..4];
            @memcpy(out[0..3], row[x * channels ..][0..3]);
            out[3] = if (channels == 4) row[x * channels + 3] else 255;
        }
    }
    return .{ .width = width, .height = height, .rgba = rgba };
}

fn unfilter(kind: u8, row: []u8, previous: ?[]const u8, bpp: usize) Error!void {
    if (kind > 4) return error.CorruptPng;
    for (row, 0..) |*byte, i| {
        const left: u8 = if (i >= bpp) row[i - bpp] else 0;
        const up: u8 = if (previous) |p| p[i] else 0;
        const corner: u8 = if (i >= bpp) (if (previous) |p| p[i - bpp] else 0) else 0;
        const predicted: u8 = switch (kind) {
            0 => 0,
            1 => left,
            2 => up,
            3 => @intCast((@as(u16, left) + up) / 2),
            else => paeth(left, up, corner),
        };
        byte.* +%= predicted;
    }
}

pub fn paeth(left: u8, up: u8, corner: u8) u8 {
    const estimate = @as(i16, left) + up - corner;
    const to_left = @abs(estimate - left);
    const to_up = @abs(estimate - up);
    const to_corner = @abs(estimate - corner);
    if (to_left <= to_up and to_left <= to_corner) return left;
    return if (to_up <= to_corner) up else corner;
}
