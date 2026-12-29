//! Builds PNG files for the tests, with its own checksums, filters and zlib
//! framing, and holds the fixtures that more than one test file uses.

const std = @import("std");
const png = @import("png.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;

pub fn appendChunk(list: *std.ArrayList(u8), allocator: Allocator, chunk_type: *const [4]u8, data: []const u8) !void {
    var len_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_buf, @intCast(data.len), .big);
    try list.appendSlice(allocator, &len_buf);
    try list.appendSlice(allocator, chunk_type);
    try list.appendSlice(allocator, data);

    var crc = std.hash.Crc32.init();
    crc.update(chunk_type);
    crc.update(data);
    var crc_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc_buf, crc.final(), .big);
    try list.appendSlice(allocator, &crc_buf);
}

pub fn zlibStored(allocator: Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, &.{ 0x78, 0x01 });

    var offset: usize = 0;
    while (true) {
        const remaining = raw.len - offset;
        const block_len: usize = @min(remaining, 65535);
        const is_final: u8 = if (offset + block_len >= raw.len) 1 else 0;
        try out.append(allocator, is_final);
        var hdr: [4]u8 = undefined;
        const len16: u16 = @intCast(block_len);
        std.mem.writeInt(u16, hdr[0..2], len16, .little);
        std.mem.writeInt(u16, hdr[2..4], ~len16, .little);
        try out.appendSlice(allocator, &hdr);
        try out.appendSlice(allocator, raw[offset .. offset + block_len]);
        offset += block_len;
        if (is_final == 1) break;
    }

    var adler_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler_buf, std.hash.Adler32.hash(raw), .big);
    try out.appendSlice(allocator, &adler_buf);

    return out.toOwnedSlice(allocator);
}

pub const PngSpec = struct {
    width: u32,
    height: u32,
    bit_depth: u8,
    color_type: u8,
    interlace: u8 = 0,
    plte: ?[]const u8 = null,
    trns: ?[]const u8 = null,
    ancillary: ?struct { tag: *const [4]u8, data: []const u8 } = null,
    split_idat: bool = false,
};

/// A PNG around a zlib stream that the caller made.
pub fn buildPngZlib(allocator: Allocator, spec: PngSpec, zdata: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, &png.png_signature);

    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], spec.width, .big);
    std.mem.writeInt(u32, ihdr[4..8], spec.height, .big);
    ihdr[8] = spec.bit_depth;
    ihdr[9] = spec.color_type;
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = spec.interlace;
    try appendChunk(&out, allocator, "IHDR", &ihdr);

    if (spec.ancillary) |anc| {
        try appendChunk(&out, allocator, anc.tag, anc.data);
    }
    if (spec.plte) |p| {
        try appendChunk(&out, allocator, "PLTE", p);
    }
    if (spec.trns) |tr| {
        try appendChunk(&out, allocator, "tRNS", tr);
    }

    if (spec.split_idat and zdata.len >= 4) {
        const mid = zdata.len / 2;
        try appendChunk(&out, allocator, "IDAT", zdata[0..mid]);
        try appendChunk(&out, allocator, "IDAT", zdata[mid..]);
    } else {
        try appendChunk(&out, allocator, "IDAT", zdata);
    }

    try appendChunk(&out, allocator, "IEND", &.{});
    return out.toOwnedSlice(allocator);
}

pub fn buildPng(allocator: Allocator, spec: PngSpec, raw_scanlines: []const u8) ![]u8 {
    const zdata = try zlibStored(allocator, raw_scanlines);
    defer allocator.free(zdata);
    return buildPngZlib(allocator, spec, zdata);
}

pub fn paeth(a: u8, b: u8, c: u8) u8 {
    const ai: i32 = a;
    const bi: i32 = b;
    const ci: i32 = c;
    const p: i32 = ai + bi - ci;
    const pa: u32 = @abs(p - ai);
    const pb: u32 = @abs(p - bi);
    const pc: u32 = @abs(p - ci);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

/// Filters packed rows of `row_bytes`, taking the filter of row `y` from
/// `filters[y % filters.len]`. `bpp` is the filter distance in bytes.
pub fn filterPacked(
    allocator: Allocator,
    packed_rows: []const u8,
    row_bytes: usize,
    height: usize,
    bpp: usize,
    filters: []const u8,
) ![]u8 {
    const out = try allocator.alloc(u8, height * (row_bytes + 1));
    for (0..height) |y| {
        const filter_type = filters[y % filters.len];
        const row = packed_rows[y * row_bytes .. (y + 1) * row_bytes];
        const prev: ?[]const u8 = if (y == 0) null else packed_rows[(y - 1) * row_bytes .. y * row_bytes];
        const dst = out[y * (row_bytes + 1) .. (y + 1) * (row_bytes + 1)];
        dst[0] = filter_type;
        for (0..row_bytes) |x| {
            const left: u8 = if (x >= bpp) row[x - bpp] else 0;
            const up: u8 = if (prev) |p| p[x] else 0;
            const up_left: u8 = if (prev) |p| (if (x >= bpp) p[x - bpp] else 0) else 0;
            dst[1 + x] = switch (filter_type) {
                0 => row[x],
                1 => row[x] -% left,
                2 => row[x] -% up,
                3 => row[x] -% @as(u8, @intCast((@as(u16, left) + @as(u16, up)) >> 1)),
                4 => row[x] -% paeth(left, up, up_left),
                else => unreachable,
            };
        }
    }
    return out;
}

pub fn filterRows(allocator: Allocator, pixels: []const u8, width: usize, height: usize, bpp: usize, filter_type: u8) ![]u8 {
    return filterPacked(allocator, pixels, width * bpp, height, bpp, &.{filter_type});
}

/// Rewrites the checksum of every chunk that still lies inside `file`, so that
/// damaged bytes reach the code behind the checksum test.
pub fn repairCrcs(file: []u8) void {
    var pos: usize = png.png_signature.len;
    while (pos < file.len and file.len - pos >= 12) {
        const len: usize = std.mem.readInt(u32, file[pos..][0..4], .big);
        if (len > file.len - pos - 12) return;
        const crc = std.hash.Crc32.hash(file[pos + 4 .. pos + 8 + len]);
        std.mem.writeInt(u32, file[pos + 8 + len ..][0..4], crc, .big);
        pos += 12 + len;
    }
}

pub fn expectPixelHash(pixels: []const u8, expected_hex: *const [64]u8) !void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(pixels, &digest, .{});
    try testing.expectEqualStrings(expected_hex, &std.fmt.bytesToHex(digest, .lower));
}

/// 8x8 RGBA checkerboard, compressed by zlib with Huffman codes and matches.
pub const checker_png = [_]u8{
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x08, 0x08, 0x06, 0x00, 0x00, 0x00, 0xc4, 0x0f, 0xbe,
    0x8b, 0x00, 0x00, 0x00, 0x1c, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0x63, 0xb8, 0xb7, 0x76, 0xdf,
    0x7f, 0x01, 0x05, 0x83, 0x06, 0x5c, 0x34, 0x03, 0x3e, 0x49, 0x10, 0xcd, 0x30, 0x2c, 0x4c, 0x00,
    0x00, 0x7b, 0xc4, 0x85, 0x01, 0x2d, 0x39, 0x7b, 0x9b, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e,
    0x44, 0xae, 0x42, 0x60, 0x82,
};

pub const checker_hash = "16cb2688343970f7f402c18530515f6b36b77631171e3b24c8850a65dde1622c";

/// A 1x1 image whose zlib stream inflates to far more than one pixel.
pub const deflate_bomb = [_]u8{
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
    0x89, 0x00, 0x00, 0x00, 0x54, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0xed, 0xc1, 0x01, 0x01, 0x00,
    0x00, 0x00, 0x80, 0x90, 0xfe, 0xaf, 0xee, 0x08, 0x0a, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x6a, 0x00, 0x0f, 0x00, 0x01, 0x27, 0xdc, 0xdd,
    0x09, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
};

pub const JpegComponent = struct {
    id: u8,
    /// Horizontal factor in the high four bits, vertical in the low four.
    sampling: u8 = 0x11,
};

/// A marker segment: the marker byte after 0xff and the payload after the length.
pub const JpegSegment = struct { marker: u8, payload: []const u8 };

/// One AC symbol as it is written: run and size, then `value` in `size` bits.
pub const JpegAc = struct { rs: u8, value: i16 = 0 };

pub const end_of_block = [_]JpegAc{.{ .rs = 0x00 }};

/// A block: its DC coefficient, not the difference, and its AC symbols.
pub const JpegBlock = struct {
    dc: i16 = 0,
    ac: []const JpegAc = &end_of_block,

    /// The DC-only block whose 64 samples are all `sample`.
    pub fn flat(sample: u8) JpegBlock {
        return .{ .dc = (@as(i16, sample) - 128) * 8 };
    }
};

pub const JpegSpec = struct {
    width: u16,
    height: u16,
    components: []const JpegComponent,
    /// Segments placed before the frame header.
    segments: []const JpegSegment = &.{},
    /// How many components the scan header names; null for all of them.
    scan_components: ?u8 = null,
    /// The blocks in the order the scan holds them.
    blocks: []const JpegBlock,
};

/// The AC symbols of the Huffman table that `buildJpeg` writes. All codes are 8
/// bits long, and a symbol's code is its index here.
const ac_symbols = symbols: {
    var out: [162]u8 = undefined;
    out[0] = 0x00; // EOB
    out[1] = 0xf0; // ZRL
    var n: usize = 2;
    for (0..16) |run| {
        for (1..11) |size| {
            out[n] = run << 4 | size;
            n += 1;
        }
    }
    break :symbols out;
};

const EntropyWriter = struct {
    out: *std.ArrayList(u8),
    allocator: Allocator,
    bits: u32 = 0,
    count: u5 = 0,

    fn put(self: *EntropyWriter, value: u32, len: u5) !void {
        var left = len;
        while (left > 0) {
            left -= 1;
            self.bits = self.bits << 1 | (value >> left & 1);
            self.count += 1;
            if (self.count == 8) try self.flush();
        }
    }

    fn flush(self: *EntropyWriter) !void {
        const byte: u8 = @truncate(self.bits);
        try self.out.append(self.allocator, byte);
        // A zero after 0xff says that it is data and not a marker.
        if (byte == 0xff) try self.out.append(self.allocator, 0);
        self.bits = 0;
        self.count = 0;
    }

    /// The `size` bits that follow a code of that size (T.81, F.1.2.1).
    fn amplitude(self: *EntropyWriter, value: i32, size: u5) !void {
        const coded = if (value >= 0) value else value + (@as(i32, 1) << size) - 1;
        try self.put(@intCast(coded), size);
    }
};

fn appendSegment(list: *std.ArrayList(u8), allocator: Allocator, marker: u8, payload: []const u8) !void {
    try list.appendSlice(allocator, &.{ 0xff, marker });
    var len: [2]u8 = undefined;
    std.mem.writeInt(u16, &len, @intCast(payload.len + 2), .big);
    try list.appendSlice(allocator, &len);
    try list.appendSlice(allocator, payload);
}

/// A baseline JPEG with a quantization table of ones, so that the coefficients
/// given are the coefficients decoded.
pub fn buildJpeg(allocator: Allocator, spec: JpegSpec) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, &.{ 0xff, 0xd8 });
    for (spec.segments) |segment| try appendSegment(&out, allocator, segment.marker, segment.payload);

    const dqt = [_]u8{0} ++ @as([64]u8, @splat(1));
    try appendSegment(&out, allocator, 0xdb, &dqt);

    var sof: [6 + 3 * 3]u8 = undefined;
    sof[0] = 8;
    std.mem.writeInt(u16, sof[1..3], spec.height, .big);
    std.mem.writeInt(u16, sof[3..5], spec.width, .big);
    sof[5] = @intCast(spec.components.len);
    for (spec.components, 0..) |c, i| sof[6 + i * 3 ..][0..3].* = .{ c.id, c.sampling, 0 };
    try appendSegment(&out, allocator, 0xc0, sof[0 .. 6 + spec.components.len * 3]);

    // DC: the twelve categories, as 4-bit codes.
    const dc_table = [_]u8{ 0x00, 0, 0, 0, 12 } ++ @as([12]u8, @splat(0)) ++ [_]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };
    try appendSegment(&out, allocator, 0xc4, &dc_table);
    const ac_table = [_]u8{0x10} ++ @as([7]u8, @splat(0)) ++ [_]u8{ac_symbols.len} ++ @as([8]u8, @splat(0)) ++ ac_symbols;
    try appendSegment(&out, allocator, 0xc4, &ac_table);

    const ns: u8 = spec.scan_components orelse @intCast(spec.components.len);
    var sos: [1 + 3 * 2 + 3]u8 = undefined;
    sos[0] = ns;
    for (spec.components[0..ns], 0..) |c, i| sos[1 + i * 2 ..][0..2].* = .{ c.id, 0x00 };
    sos[1 + @as(usize, ns) * 2 ..][0..3].* = .{ 0, 63, 0 };
    try appendSegment(&out, allocator, 0xda, sos[0 .. 4 + @as(usize, ns) * 2]);

    // The component of each block of one MCU, to keep a DC prediction for each.
    var order: [48]u2 = undefined;
    var per_mcu: usize = 0;
    for (spec.components, 0..) |c, ci| {
        const count = if (spec.components.len == 1) 1 else (c.sampling >> 4) * (c.sampling & 0x0f);
        for (0..count) |_| {
            order[per_mcu] = @intCast(ci);
            per_mcu += 1;
        }
    }

    var writer: EntropyWriter = .{ .out = &out, .allocator = allocator };
    var predictions: [3]i32 = @splat(0);
    for (spec.blocks, 0..) |block, i| {
        const ci = order[i % per_mcu];
        const diff = @as(i32, block.dc) - predictions[ci];
        predictions[ci] = block.dc;
        const category: u5 = @intCast(32 - @clz(@abs(diff)));
        try writer.put(category, 4);
        try writer.amplitude(diff, category);
        for (block.ac) |ac| {
            const code = std.mem.findScalar(u8, &ac_symbols, ac.rs).?;
            try writer.put(@intCast(code), 8);
            const size: u5 = @intCast(ac.rs & 0x0f);
            if (size != 0) try writer.amplitude(ac.value, size);
        }
    }
    // Pad the last byte with ones.
    while (writer.count != 0) try writer.put(1, 1);
    try out.appendSlice(allocator, &.{ 0xff, 0xd9 });
    return out.toOwnedSlice(allocator);
}

pub const Sampling = struct { h: u8, v: u8 };

/// The flat value of one block of `sampledJpeg`, by its component and its place
/// in that component's grid of blocks.
pub fn blockSample(ci: usize, gx: usize, gy: usize) u8 {
    return @intCast(20 + ci * 70 + (gx * 7 + gy * 19) % 61);
}

/// A three-component image with ids 'R', 'G', 'B', which is read as RGB, so its
/// pixels are the block values with no colour conversion between.
pub fn sampledJpeg(allocator: Allocator, width: u16, height: u16, layout: [3]Sampling) ![]u8 {
    var max_h: usize = 1;
    var max_v: usize = 1;
    for (layout) |s| {
        max_h = @max(max_h, s.h);
        max_v = @max(max_v, s.v);
    }
    const mcus_x = (width + 8 * max_h - 1) / (8 * max_h);
    const mcus_y = (height + 8 * max_v - 1) / (8 * max_v);

    var blocks: std.ArrayList(JpegBlock) = .empty;
    defer blocks.deinit(allocator);
    for (0..mcus_y) |my| {
        for (0..mcus_x) |mx| {
            for (layout, 0..) |s, ci| {
                for (0..s.v) |by| {
                    for (0..s.h) |bx| {
                        try blocks.append(allocator, .flat(blockSample(ci, mx * s.h + bx, my * s.v + by)));
                    }
                }
            }
        }
    }
    var components: [3]JpegComponent = undefined;
    for (&components, layout, "RGB") |*c, s, id| c.* = .{ .id = id, .sampling = s.h << 4 | s.v };
    return buildJpeg(allocator, .{ .width = width, .height = height, .components = &components, .blocks = blocks.items });
}
