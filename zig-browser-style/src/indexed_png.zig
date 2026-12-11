//! Bounded 8-bit indexed or opaque RGB PNG decode for source-pinned images.
//! No permissive profile conversion, palette fallback, or partial output.
const std = @import("std");

pub const max_input_bytes = 8192;
pub const max_axis = 256;
pub const Rgba = [4]u8;
pub const Image = struct {
    width: u16,
    height: u16,
    pixels: []Rgba,

    pub fn free(image: Image, allocator: std.mem.Allocator) void {
        allocator.free(image.pixels);
    }
};
pub const Error = error{ UnsupportedPng, InvalidPng } || std.mem.Allocator.Error;
const signature = &[_]u8{ 137, 80, 78, 71, 13, 10, 26, 10 };

pub fn decode(input: []const u8, allocator: std.mem.Allocator) Error!Image {
    return decodeBounded(input, allocator, .indexed);
}

/// This entry point accepts only opaque RGB and never changes the indexed route.
pub fn decodeRgb8(input: []const u8, allocator: std.mem.Allocator) Error!Image {
    return decodeBounded(input, allocator, .rgb);
}

const Profile = enum { indexed, rgb };
pub const Dimensions = struct { width: u16, height: u16 };

/// Header-only sizing; the caller still needs the distinct pinned
/// capture and a successful full decode before any paint.
pub fn rgb8Dimensions(input: []const u8) Error!Dimensions {
    if (input.len < 33 or input.len > max_input_bytes or
        !std.mem.eql(u8, input[0..8], signature) or
        std.mem.readInt(u32, input[8..12], .big) != 13 or
        !std.mem.eql(u8, input[12..16], "IHDR") or
        std.hash.Crc32.hash(input[12..29]) != std.mem.readInt(u32, input[29..33], .big))
        return error.InvalidPng;
    return checkedDimensions(input[16..29], .rgb);
}
fn checkedDimensions(data: []const u8, comptime profile: Profile) Error!Dimensions {
    if (data.len != 13) return error.InvalidPng;
    const color_type: u8 = if (profile == .rgb) 2 else 3;
    const w = std.mem.readInt(u32, data[0..4], .big);
    const h = std.mem.readInt(u32, data[4..8], .big);
    if (w == 0 or h == 0 or w > max_axis or h > max_axis or
        !std.mem.eql(u8, data[8..13], &.{ 8, color_type, 0, 0, 0 })) return error.UnsupportedPng;
    return .{ .width = @intCast(w), .height = @intCast(h) };
}

fn decodeBounded(input: []const u8, allocator: std.mem.Allocator, comptime profile: Profile) Error!Image {
    const channels = if (profile == .rgb) 3 else 1;
    if (input.len > max_input_bytes or input.len < signature.len or
        !std.mem.eql(u8, input[0..signature.len], signature)) return error.InvalidPng;
    var chunks = input[signature.len..];
    var width: u16 = 0;
    var height: u16 = 0;
    var palette: [256]Rgba = undefined;
    var palette_len: usize = 0;
    var saw_alpha = false;
    var saw_finish = false;
    var compressed: [max_input_bytes]u8 = undefined;
    var used: usize = 0;
    while (chunks.len != 0) {
        if (chunks.len < 12 or saw_finish) return error.InvalidPng;
        const len: usize = std.mem.readInt(u32, chunks[0..4], .big);
        if (len > chunks.len - 12) return error.InvalidPng;
        const kind = chunks[4..8];
        const data = chunks[8..][0..len];
        const crc = std.mem.readInt(u32, chunks[8 + len ..][0..4], .big);
        if (std.hash.Crc32.hash(chunks[4 .. 8 + len]) != crc) return error.InvalidPng;
        chunks = chunks[12 + len ..];
        if (std.mem.eql(u8, kind, "IHDR")) {
            if (width != 0) return error.InvalidPng;
            const size = try checkedDimensions(data, profile);
            width = size.width;
            height = size.height;
        } else if (width == 0) return error.InvalidPng else if (std.mem.eql(u8, kind, "PLTE")) {
            if (profile == .rgb) return error.UnsupportedPng;
            if (palette_len != 0 or used != 0 or len < 3 or len > 768 or len % 3 != 0) return error.InvalidPng;
            palette_len = len / 3;
            for (palette[0..palette_len], 0..) |*color, i| color.* = .{ data[i * 3], data[i * 3 + 1], data[i * 3 + 2], 255 };
        } else if (std.mem.eql(u8, kind, "tRNS")) {
            if (profile == .rgb) return error.UnsupportedPng;
            if (palette_len == 0 or saw_alpha or used != 0 or len == 0 or len > palette_len) return error.InvalidPng;
            saw_alpha = true;
            for (data, palette[0..len]) |alpha, *color| color[3] = alpha;
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            if ((profile == .indexed and palette_len == 0) or len == 0 or len > compressed.len - used) return error.InvalidPng;
            @memcpy(compressed[used..][0..len], data);
            used += len;
        } else if (std.mem.eql(u8, kind, "IEND")) {
            if (len != 0 or (profile == .indexed and palette_len == 0) or used == 0) return error.InvalidPng;
            saw_finish = true;
        } else {
            // Headers that imply different gamut, transfer or background
            // semantics are outside this exact base profile as well.
            return error.UnsupportedPng;
        }
    }
    if (!saw_finish) return error.InvalidPng;
    const stride: usize = @as(usize, width) * channels + 1;
    const filtered = try allocator.alloc(u8, stride * height);
    defer allocator.free(filtered);
    const history = try allocator.alloc(u8, std.compress.flate.max_window_len);
    defer allocator.free(history);
    var source: std.Io.Reader = .fixed(compressed[0..used]);
    var inflater: std.compress.flate.Decompress = .init(&source, .zlib, history);
    inflater.reader.readSliceAll(filtered) catch return error.InvalidPng;
    var probe: [1]u8 = undefined;
    if ((inflater.reader.readSliceShort(&probe) catch return error.InvalidPng) != 0 or
        source.bufferedLen() != 0)
        return error.InvalidPng;

    const pixels = try allocator.alloc(Rgba, @as(usize, width) * height);
    errdefer allocator.free(pixels);
    var prior: ?[]const u8 = null;
    for (0..height) |y| {
        const scan = filtered[y * stride ..][0..stride];
        const filter = scan[0];
        if (filter > 4) return error.InvalidPng;
        const row = scan[1..];
        for (row, 0..) |*value, x| {
            const left = if (x < channels) 0 else row[x - channels];
            const above = if (prior) |prev| prev[x] else 0;
            const corner = if (prior) |prev| if (x < channels) 0 else prev[x - channels] else 0;
            value.* +%= switch (filter) {
                0 => 0,
                1 => left,
                2 => above,
                3 => @intCast((@as(u16, left) + above) / 2),
                4 => paeth(left, above, corner),
                else => unreachable,
            };
            if (profile == .indexed) {
                if (value.* >= palette_len) return error.InvalidPng;
                pixels[y * width + x] = palette[value.*];
            }
        }
        if (profile == .rgb) {
            for (0..width) |x| {
                const offset = x * channels;
                pixels[y * width + x] = .{ row[offset], row[offset + 1], row[offset + 2], 255 };
            }
        }
        prior = row;
    }
    return .{ .width = width, .height = height, .pixels = pixels };
}

fn paeth(left: u8, above: u8, upper_left: u8) u8 {
    const a: i32 = left;
    const b: i32 = above;
    const c: i32 = upper_left;
    const p = a + b - c;
    const da = @abs(p - a);
    const db = @abs(p - b);
    const dc = @abs(p - c);
    return if (da <= db and da <= dc) left else if (db <= dc) above else upper_left;
}

const synthetic = [_]u8{ 137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 5, 8, 3, 0, 0, 0, 88, 109, 205, 174, 0, 0, 0, 9, 80, 76, 84, 69, 255, 0, 0, 0, 255, 0, 0, 0, 255, 45, 74, 205, 138, 0, 0, 0, 2, 116, 82, 78, 83, 0, 127, 182, 41, 161, 149, 0, 0, 0, 4, 73, 68, 65, 84, 120, 156, 99, 96, 179, 195, 119, 220, 0, 0, 0, 17, 73, 68, 65, 84, 96, 4, 2, 38, 198, 127, 204, 12, 140, 44, 140, 255, 0, 8, 107, 2, 13, 89, 104, 209, 97, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130 };

test "indexed draw reconstructs all row filters, split IDAT and partial palette alpha" {
    const allocator = std.testing.allocator;
    const image = try decode(&synthetic, allocator);
    defer image.free(allocator);
    try std.testing.expectEqual(@as(u16, 2), image.width);
    try std.testing.expectEqual(@as(u16, 5), image.height);
    const r: Rgba = .{ 255, 0, 0, 0 };
    const g: Rgba = .{ 0, 255, 0, 127 };
    const b: Rgba = .{ 0, 0, 255, 255 };
    try std.testing.expectEqualSlices(Rgba, &.{ r, g, g, b, b, r, g, g, b, r }, image.pixels);
    var corrupt = synthetic;
    corrupt[45] ^= 1;
    try std.testing.expectError(error.InvalidPng, decode(&corrupt, allocator));
    try std.testing.expectError(error.InvalidPng, decode(synthetic[0 .. synthetic.len - 1], allocator));
}

const bad_palette = [_]u8{ 137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 5, 8, 3, 0, 0, 0, 88, 109, 205, 174, 0, 0, 0, 9, 80, 76, 84, 69, 255, 0, 0, 0, 255, 0, 0, 0, 255, 45, 74, 205, 138, 0, 0, 0, 2, 116, 82, 78, 83, 0, 127, 182, 41, 161, 149, 0, 0, 0, 4, 73, 68, 65, 84, 120, 156, 99, 96, 179, 195, 119, 220, 0, 0, 0, 17, 73, 68, 65, 84, 96, 4, 2, 38, 198, 127, 204, 12, 140, 44, 76, 13, 0, 7, 239, 1, 144, 214, 227, 233, 200, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130 };

test "a CRC-valid source with an invalid palette index cannot publish a partial image" {
    try std.testing.expectError(error.InvalidPng, decode(&bad_palette, std.testing.allocator));
}

const rgb_example = [_]u8{ 137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 5, 8, 2, 0, 0, 0, 224, 209, 170, 203, 0, 0, 0, 8, 73, 68, 65, 84, 120, 156, 99, 224, 18, 145, 75, 9, 115, 177, 18, 120, 0, 0, 0, 36, 73, 68, 65, 84, 112, 99, 84, 206, 59, 97, 62, 221, 156, 105, 213, 202, 15, 107, 216, 167, 51, 47, 249, 154, 253, 146, 183, 143, 69, 88, 41, 193, 251, 179, 46, 0, 202, 249, 12, 180, 219, 4, 184, 129, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130 };

test "opaque RGB uses three-byte neighbors for all five filters without changing indexed admission" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.UnsupportedPng, decode(&rgb_example, allocator));
    try std.testing.expectError(error.UnsupportedPng, decodeRgb8(&synthetic, allocator));
    const image = try decodeRgb8(&rgb_example, allocator);
    defer image.free(allocator);
    try std.testing.expectEqual(@as(u16, 2), image.width);
    try std.testing.expectEqual(@as(u16, 5), image.height);
    try std.testing.expectEqualSlices(Rgba, &.{
        .{ 10, 20, 30, 255 },   .{ 100, 80, 70, 255 },
        .{ 35, 110, 200, 255 }, .{ 90, 5, 255, 255 },
        .{ 205, 23, 184, 255 }, .{ 6, 12, 150, 255 },
        .{ 10, 0, 199, 255 },   .{ 241, 19, 60, 255 },
        .{ 29, 34, 39, 255 },   .{ 60, 21, 84, 255 },
    }, image.pixels);
}
