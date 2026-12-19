const std = @import("std");
const media = @import("root.zig");
const t = std.testing;

fn appendChunk(list: *std.ArrayList(u8), allocator: std.mem.Allocator, chunk_type: *const [4]u8, data: []const u8) !void {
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

fn zlibStored(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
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

const PngSpec = struct {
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

fn buildPng(allocator: std.mem.Allocator, spec: PngSpec, raw_scanlines: []const u8) ![]u8 {
    const zdata = try zlibStored(allocator, raw_scanlines);
    defer allocator.free(zdata);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, &media.png.png_signature);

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

fn paeth(a: u8, b: u8, c: u8) u8 {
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

fn filterRows(allocator: std.mem.Allocator, pixels: []const u8, width: usize, height: usize, bpp: usize, filter_type: u8) ![]u8 {
    const row_bytes = width * bpp;
    const out = try allocator.alloc(u8, height * (row_bytes + 1));
    for (0..height) |y| {
        const row = pixels[y * row_bytes .. (y + 1) * row_bytes];
        const prev: ?[]const u8 = if (y == 0) null else pixels[(y - 1) * row_bytes .. y * row_bytes];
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

test "png decodes all five scanline filters identically and matches straight vs premultiplied" {
    const width: usize = 4;
    const height: usize = 3;
    var expected: [width * height * 4]u8 = undefined;
    for (0..height) |y| {
        for (0..width) |x| {
            const i = (y * width + x) * 4;
            expected[i + 0] = @intCast((x * 53 + y * 29 + 17) & 0xff);
            expected[i + 1] = @intCast((x * 97 + y * 41 + 61) & 0xff);
            expected[i + 2] = @intCast((x * 31 + y * 83 + 11) & 0xff);
            expected[i + 3] = if ((x + y) % 2 == 0) 255 else 128;
        }
    }

    for (0..5) |f_idx| {
        const filter_type: u8 = @intCast(f_idx);
        const raw = try filterRows(t.allocator, &expected, width, height, 4, filter_type);
        defer t.allocator.free(raw);

        const png_bytes = try buildPng(t.allocator, .{
            .width = width,
            .height = height,
            .bit_depth = 8,
            .color_type = 6,
            .split_idat = (f_idx % 2 == 1),
            .ancillary = .{ .tag = "tEXt", .data = "Title\x00filter-test" },
        }, raw);
        defer t.allocator.free(png_bytes);

        const header = try media.probeHeader(png_bytes);
        try t.expectEqual(media.Format.png, header.format);
        try t.expectEqual(@as(u32, width), header.width);
        try t.expectEqual(@as(u32, height), header.height);

        var straight = try media.decodePng(t.allocator, png_bytes, .{}, .straight);
        defer straight.deinit(t.allocator);
        try t.expectEqual(media.AlphaMode.straight, straight.alpha_mode);
        try t.expectEqualSlices(u8, &expected, straight.pixels);

        var premul = try media.decodePng(t.allocator, png_bytes, .{}, .premultiplied);
        defer premul.deinit(t.allocator);
        try t.expectEqual(media.AlphaMode.premultiplied, premul.alpha_mode);

        straight.toPremultipliedInPlace();
        try t.expectEqualSlices(u8, premul.pixels, straight.pixels);

        var rgba_buf: [width * height * 4]u8 = undefined;
        var idat_buf: [256]u8 = undefined;
        var raw_buf: [height * (width * 4 + 1)]u8 = undefined;
        const fixed_surf = try media.decodePngInto(png_bytes, .{}, .premultiplied, &rgba_buf, &idat_buf, &raw_buf);
        try t.expectEqualSlices(u8, premul.pixels, fixed_surf.pixels);
    }
}

test "png decodes grayscale 1/2/4/8-bit, rgb with tRNS, grayscale+alpha, and indexed palette with tRNS" {
    {
        const raw = [_]u8{ 0, 0x10, 0x80, 0xff };
        const trns = [_]u8{ 0x00, 0x80 };
        const png_bytes = try buildPng(t.allocator, .{
            .width = 3,
            .height = 1,
            .bit_depth = 8,
            .color_type = 0,
            .trns = &trns,
        }, &raw);
        defer t.allocator.free(png_bytes);

        var surf = try media.decodePng(t.allocator, png_bytes, .{}, .straight);
        defer surf.deinit(t.allocator);
        try t.expectEqual([4]u8{ 0x10, 0x10, 0x10, 255 }, surf.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 0x80, 0x80, 0x80, 0 }, surf.pixelAt(1, 0));
        try t.expectEqual([4]u8{ 0xff, 0xff, 0xff, 255 }, surf.pixelAt(2, 0));
    }

    {
        const raw_1bit = [_]u8{ 0, 0b1010_0000 };
        const png_1 = try buildPng(t.allocator, .{ .width = 4, .height = 1, .bit_depth = 1, .color_type = 0 }, &raw_1bit);
        defer t.allocator.free(png_1);
        var s1 = try media.decodePng(t.allocator, png_1, .{}, .straight);
        defer s1.deinit(t.allocator);
        try t.expectEqual([4]u8{ 255, 255, 255, 255 }, s1.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 0, 0, 0, 255 }, s1.pixelAt(1, 0));
        try t.expectEqual([4]u8{ 255, 255, 255, 255 }, s1.pixelAt(2, 0));
        try t.expectEqual([4]u8{ 0, 0, 0, 255 }, s1.pixelAt(3, 0));

        const raw_2bit = [_]u8{ 0, 0b00_01_10_11 };
        const png_2 = try buildPng(t.allocator, .{ .width = 4, .height = 1, .bit_depth = 2, .color_type = 0 }, &raw_2bit);
        defer t.allocator.free(png_2);
        var s2 = try media.decodePng(t.allocator, png_2, .{}, .straight);
        defer s2.deinit(t.allocator);
        try t.expectEqual([4]u8{ 0, 0, 0, 255 }, s2.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 85, 85, 85, 255 }, s2.pixelAt(1, 0));
        try t.expectEqual([4]u8{ 170, 170, 170, 255 }, s2.pixelAt(2, 0));
        try t.expectEqual([4]u8{ 255, 255, 255, 255 }, s2.pixelAt(3, 0));

        const raw_4bit = [_]u8{ 0, 0x0f, 0x85 };
        const png_4 = try buildPng(t.allocator, .{ .width = 3, .height = 1, .bit_depth = 4, .color_type = 0 }, &raw_4bit);
        defer t.allocator.free(png_4);
        var s4 = try media.decodePng(t.allocator, png_4, .{}, .straight);
        defer s4.deinit(t.allocator);
        try t.expectEqual([4]u8{ 0, 0, 0, 255 }, s4.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 255, 255, 255, 255 }, s4.pixelAt(1, 0));
        try t.expectEqual([4]u8{ 136, 136, 136, 255 }, s4.pixelAt(2, 0));
    }

    {
        const raw = [_]u8{ 0, 10, 20, 30, 40, 50, 60 };
        const trns = [_]u8{ 0, 40, 0, 50, 0, 60 };
        const png_bytes = try buildPng(t.allocator, .{
            .width = 2,
            .height = 1,
            .bit_depth = 8,
            .color_type = 2,
            .trns = &trns,
        }, &raw);
        defer t.allocator.free(png_bytes);
        var surf = try media.decodePng(t.allocator, png_bytes, .{}, .straight);
        defer surf.deinit(t.allocator);
        try t.expectEqual([4]u8{ 10, 20, 30, 255 }, surf.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 40, 50, 60, 0 }, surf.pixelAt(1, 0));
    }

    {
        const raw = [_]u8{ 0, 100, 200, 250, 50 };
        const png_bytes = try buildPng(t.allocator, .{
            .width = 2,
            .height = 1,
            .bit_depth = 8,
            .color_type = 4,
        }, &raw);
        defer t.allocator.free(png_bytes);
        var surf = try media.decodePng(t.allocator, png_bytes, .{}, .straight);
        defer surf.deinit(t.allocator);
        try t.expectEqual([4]u8{ 100, 100, 100, 200 }, surf.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 250, 250, 250, 50 }, surf.pixelAt(1, 0));
    }

    {
        const plte = [_]u8{ 255, 0, 0, 0, 255, 0, 0, 0, 255 };
        const trns = [_]u8{ 0, 128 };
        const raw = [_]u8{ 0, 0x01, 0x20 };
        const png_bytes = try buildPng(t.allocator, .{
            .width = 3,
            .height = 1,
            .bit_depth = 4,
            .color_type = 3,
            .plte = &plte,
            .trns = &trns,
        }, &raw);
        defer t.allocator.free(png_bytes);
        var surf = try media.decodePng(t.allocator, png_bytes, .{}, .straight);
        defer surf.deinit(t.allocator);
        try t.expectEqual([4]u8{ 255, 0, 0, 0 }, surf.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 0, 255, 0, 128 }, surf.pixelAt(1, 0));
        try t.expectEqual([4]u8{ 0, 0, 255, 255 }, surf.pixelAt(2, 0));
    }
}

test "probeHeader sniffs JPEG SOF0/SOF2, GIF87a/GIF89a, and WebP VP8/VP8L/VP8X" {
    const jpeg_sof0 = [_]u8{
        0xff, 0xd8,
        0xff, 0xe0,
        0x00, 0x06,
        'J',  'F',
        'I',  'F',
        0xff, 0xff,
        0xc0, 0x00,
        0x0b, 0x08,
        0x01, 0xe0,
        0x02, 0x80,
        0x03, 0x01,
        0x11, 0x00,
    };
    const j0 = try media.probeHeader(&jpeg_sof0);
    try t.expectEqual(media.Format.jpeg, j0.format);
    try t.expectEqual(@as(u32, 640), j0.width);
    try t.expectEqual(@as(u32, 480), j0.height);

    const jpeg_sof2 = [_]u8{
        0xff, 0xd8,
        0xff, 0xd0,
        0xff, 0xc2,
        0x00, 0x0b,
        0x08, 0x04,
        0x38, 0x07,
        0x80, 0x03,
        0x01, 0x11,
        0x00,
    };
    const j2 = try media.probeHeader(&jpeg_sof2);
    try t.expectEqual(media.Format.jpeg, j2.format);
    try t.expectEqual(@as(u32, 1920), j2.width);
    try t.expectEqual(@as(u32, 1080), j2.height);

    const gif89 = [_]u8{ 'G', 'I', 'F', '8', '9', 'a', 0x40, 0x01, 0xf0, 0x00 };
    const g = try media.probeHeader(&gif89);
    try t.expectEqual(media.Format.gif, g.format);
    try t.expectEqual(@as(u32, 320), g.width);
    try t.expectEqual(@as(u32, 240), g.height);

    const webp_vp8 = [_]u8{
        'R',  'I',  'F',  'F',  0x1e, 0x00, 0x00, 0x00,
        'W',  'E',  'B',  'P',  'V',  'P',  '8',  ' ',
        0x0a, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x9d,
        0x01, 0x2a, 0x20, 0x03, 0x58, 0x02,
    };
    const w_vp8 = try media.probeHeader(&webp_vp8);
    try t.expectEqual(media.Format.webp, w_vp8.format);
    try t.expectEqual(@as(u32, 800), w_vp8.width);
    try t.expectEqual(@as(u32, 600), w_vp8.height);

    const vp8l_bits: u32 = (127) | (@as(u32, 63) << 14);
    var webp_vp8l = [_]u8{
        'R',  'I',  'F',  'F',  0x15, 0x00, 0x00, 0x00,
        'W',  'E',  'B',  'P',  'V',  'P',  '8',  'L',
        0x05, 0x00, 0x00, 0x00, 0x2f, 0x00, 0x00, 0x00,
        0x00,
    };
    std.mem.writeInt(u32, webp_vp8l[21..25], vp8l_bits, .little);
    const w_vp8l = try media.probeHeader(&webp_vp8l);
    try t.expectEqual(media.Format.webp, w_vp8l.format);
    try t.expectEqual(@as(u32, 128), w_vp8l.width);
    try t.expectEqual(@as(u32, 64), w_vp8l.height);

    const webp_vp8x = [_]u8{
        'R',  'I',  'F',  'F',  0x1e, 0x00, 0x00, 0x00,
        'W',  'E',  'B',  'P',  'V',  'P',  '8',  'X',
        0x0a, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xff, 0x03, 0x00, 0xff, 0x01, 0x00,
    };
    const w_vp8x = try media.probeHeader(&webp_vp8x);
    try t.expectEqual(media.Format.webp, w_vp8x.format);
    try t.expectEqual(@as(u32, 1024), w_vp8x.width);
    try t.expectEqual(@as(u32, 512), w_vp8x.height);

    try t.expectError(error.TruncatedHeader, media.probeHeader(&.{ 0x89, 'P' }));
    try t.expectError(error.UnsupportedFormat, media.probeHeader("NOT_AN_IMAGE"));
    try t.expectError(error.InvalidDimensions, media.probeHeader(&.{ 'G', 'I', 'F', '8', '7', 'a', 0, 0, 10, 0 }));
}

test "png fails closed on bad CRC, truncated IDAT, bomb dimensions, overflow payload, and invalid chunks" {
    const raw_1x1 = [_]u8{ 0, 10, 20, 30, 255 };
    const valid = try buildPng(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 6 }, &raw_1x1);
    defer t.allocator.free(valid);

    var bad_crc = try t.allocator.dupe(u8, valid);
    defer t.allocator.free(bad_crc);
    bad_crc[bad_crc.len - 17] ^= 0x01;
    try t.expectError(error.InvalidCrc, media.decodePng(t.allocator, bad_crc, .{}, .straight));

    try t.expectError(error.TruncatedInput, media.decodePng(t.allocator, valid[0 .. valid.len - 5], .{}, .straight));

    var bad_sig = try t.allocator.dupe(u8, valid);
    defer t.allocator.free(bad_sig);
    bad_sig[0] = 0x00;
    try t.expectError(error.InvalidSignature, media.decodePng(t.allocator, bad_sig, .{}, .straight));

    try t.expectError(
        error.InputTooLarge,
        media.decodePng(t.allocator, valid, .{ .max_compressed_bytes = 16 }, .straight),
    );

    const bomb_dims = try buildPng(t.allocator, .{ .width = 2000, .height = 2000, .bit_depth = 8, .color_type = 6 }, &raw_1x1);
    defer t.allocator.free(bomb_dims);
    try t.expectError(
        error.DimensionsExceedLimit,
        media.decodePng(t.allocator, bomb_dims, .{ .max_width = 1024, .max_height = 1024 }, .straight),
    );
    try t.expectError(
        error.PixelBudgetExceeded,
        media.decodePng(t.allocator, bomb_dims, .{ .max_width = 4096, .max_height = 4096, .max_pixels = 100_000 }, .straight),
    );

    const oversized_raw: [32]u8 = @splat(0);
    const bomb_payload = try buildPng(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 6 }, &oversized_raw);
    defer t.allocator.free(bomb_payload);
    try t.expectError(error.DecompressionOverflow, media.decodePng(t.allocator, bomb_payload, .{}, .straight));

    const bad_filter_raw = [_]u8{ 5, 10, 20, 30, 255 };
    const bad_filter = try buildPng(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 6 }, &bad_filter_raw);
    defer t.allocator.free(bad_filter);
    try t.expectError(error.InvalidFilterType, media.decodePng(t.allocator, bad_filter, .{}, .straight));

    const no_plte = try buildPng(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 3 }, &.{ 0, 0 });
    defer t.allocator.free(no_plte);
    try t.expectError(error.MissingPalette, media.decodePng(t.allocator, no_plte, .{}, .straight));

    const plte_1 = [_]u8{ 1, 2, 3 };
    const oob_idx = try buildPng(t.allocator, .{
        .width = 1,
        .height = 1,
        .bit_depth = 8,
        .color_type = 3,
        .plte = &plte_1,
    }, &.{ 0, 5 });
    defer t.allocator.free(oob_idx);
    try t.expectError(error.PaletteIndexOutOfBounds, media.decodePng(t.allocator, oob_idx, .{}, .straight));

    const bad_trns = try buildPng(t.allocator, .{
        .width = 1,
        .height = 1,
        .bit_depth = 8,
        .color_type = 6,
        .trns = &.{0},
    }, &raw_1x1);
    defer t.allocator.free(bad_trns);
    try t.expectError(error.InvalidChunk, media.decodePng(t.allocator, bad_trns, .{}, .straight));

    const unknown_crit = try buildPng(t.allocator, .{
        .width = 1,
        .height = 1,
        .bit_depth = 8,
        .color_type = 6,
        .ancillary = .{ .tag = "FOOB", .data = "x" },
    }, &raw_1x1);
    defer t.allocator.free(unknown_crit);
    try t.expectError(error.UnsupportedCriticalChunk, media.decodePng(t.allocator, unknown_crit, .{}, .straight));

    const interlaced = try buildPng(t.allocator, .{
        .width = 1,
        .height = 1,
        .bit_depth = 8,
        .color_type = 6,
        .interlace = 1,
    }, &raw_1x1);
    defer t.allocator.free(interlaced);
    try t.expectError(error.UnsupportedInterlace, media.decodePng(t.allocator, interlaced, .{}, .straight));
}

test "seeded adversarial byte mutations never panic or leak" {
    const raw = [_]u8{ 0, 1, 2, 3, 255, 4, 5, 6, 128 };
    const base_png = try buildPng(t.allocator, .{ .width = 2, .height = 1, .bit_depth = 8, .color_type = 6 }, &raw);
    defer t.allocator.free(base_png);

    var prng = std.Random.DefaultPrng.init(0x5eed_2026_1219);
    const rand = prng.random();

    var scratch = try t.allocator.dupe(u8, base_png);
    defer t.allocator.free(scratch);

    for (0..256) |_| {
        @memcpy(scratch, base_png);
        const mutations = rand.intRangeAtMost(usize, 1, 4);
        for (0..mutations) |_| {
            const idx = rand.uintLessThan(usize, scratch.len);
            scratch[idx] ^= rand.intRangeAtMost(u8, 1, 255);
        }
        const cut_len = rand.intRangeAtMost(usize, 0, scratch.len);
        const slice = scratch[0..cut_len];

        _ = media.probeHeader(slice) catch {};
        if (media.decodePng(t.allocator, slice, .{
            .max_width = 64,
            .max_height = 64,
            .max_pixels = 4096,
            .max_compressed_bytes = 4096,
        }, .premultiplied)) |*surf| {
            var owned = surf.*;
            owned.assertInvariants();
            owned.deinit(t.allocator);
        } else |_| {}
    }
}

test "png decodes real Huffman+LZ77 compressed stream and rejects high-ratio deflate bomb and non-contiguous IDAT" {
    const compressed_png = [_]u8{ 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x08, 0x08, 0x06, 0x00, 0x00, 0x00, 0xc4, 0x0f, 0xbe, 0x8b, 0x00, 0x00, 0x00, 0x1c, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0x63, 0xb8, 0xb7, 0x76, 0xdf, 0x7f, 0x01, 0x05, 0x83, 0x06, 0x5c, 0x34, 0x03, 0x3e, 0x49, 0x10, 0xcd, 0x30, 0x2c, 0x4c, 0x00, 0x00, 0x7b, 0xc4, 0x85, 0x01, 0x2d, 0x39, 0x7b, 0x9b, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82 };
    var surf = try media.decodePng(t.allocator, &compressed_png, .{}, .straight);
    defer surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 8), surf.width);
    try t.expectEqual(@as(u32, 8), surf.height);
    for (0..8) |y| {
        for (0..8) |x| {
            const want: [4]u8 = if ((x + y) % 2 == 0) .{ 0xde, 0xad, 0xbe, 0xff } else .{ 0x10, 0x20, 0x30, 0x80 };
            try t.expectEqual(want, surf.pixelAt(@intCast(x), @intCast(y)));
        }
    }

    const deflate_bomb = [_]u8{ 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, 0x54, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0xed, 0xc1, 0x01, 0x01, 0x00, 0x00, 0x00, 0x80, 0x90, 0xfe, 0xaf, 0xee, 0x08, 0x0a, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x6a, 0x00, 0x0f, 0x00, 0x01, 0x27, 0xdc, 0xdd, 0x09, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82 };
    try t.expect(deflate_bomb.len < 256);
    try t.expectError(error.DecompressionOverflow, media.decodePng(t.allocator, &deflate_bomb, .{}, .straight));

    var tiny_rgba: [4]u8 = undefined;
    var tiny_idat: [4]u8 = undefined;
    var tiny_raw: [4]u8 = undefined;
    try t.expectError(
        error.OutputBufferTooSmall,
        media.decodePngInto(&compressed_png, .{}, .straight, &tiny_rgba, &tiny_idat, &tiny_raw),
    );

    var non_contig: std.ArrayList(u8) = .empty;
    defer non_contig.deinit(t.allocator);
    try non_contig.appendSlice(t.allocator, &media.png.png_signature);
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], 1, .big);
    std.mem.writeInt(u32, ihdr[4..8], 1, .big);
    ihdr[8] = 8;
    ihdr[9] = 6;
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = 0;
    try appendChunk(&non_contig, t.allocator, "IHDR", &ihdr);
    try appendChunk(&non_contig, t.allocator, "IDAT", &[_]u8{ 0x78, 0x01 });
    try appendChunk(&non_contig, t.allocator, "tEXt", "k\x00v");
    try appendChunk(&non_contig, t.allocator, "IDAT", &[_]u8{ 0x01, 0x00, 0x00, 0xff, 0xff });
    try appendChunk(&non_contig, t.allocator, "IEND", &.{});
    try t.expectError(error.NonContiguousIdat, media.decodePng(t.allocator, non_contig.items, .{}, .straight));
}

const jpeg_fixtures = @import("jpeg_fixtures.zig");

fn expectRgbaClose(actual: []const u8, expected: []const u8, max_diff: u8) !void {
    try t.expectEqual(expected.len, actual.len);
    var i: usize = 0;
    while (i < actual.len) : (i += 4) {
        try t.expectEqual(@as(u8, 255), actual[i + 3]);
        inline for (0..3) |c| {
            const a: i16 = actual[i + c];
            const b: i16 = expected[i + c];
            const diff: u16 = @intCast(@abs(a - b));
            if (diff > max_diff) {
                std.debug.print(
                    "pixel byte {d} channel {d}: got {d}, want {d} (diff {d} > {d})\n",
                    .{ i / 4, c, actual[i + c], expected[i + c], diff, max_diff },
                );
                return error.PixelMismatch;
            }
        }
    }
}

test "jpeg decodes baseline 4:4:4, 4:2:2, 4:2:0, grayscale, non-multiple-of-8, and DRI restart markers" {
    const Case = struct { fx: jpeg_fixtures.Fixture, tol: u8 };
    const cases = [_]Case{
        .{ .fx = jpeg_fixtures.jpeg_444_13x9, .tol = 3 },
        .{ .fx = jpeg_fixtures.jpeg_422_16x8, .tol = 12 },
        .{ .fx = jpeg_fixtures.jpeg_420_17x13, .tol = 16 },
        .{ .fx = jpeg_fixtures.jpeg_gray_9x7, .tol = 3 },
        .{ .fx = jpeg_fixtures.jpeg_dri_16x16, .tol = 3 },
    };

    for (cases) |c| {
        const fx = c.fx;
        const hdr = try media.probeHeader(fx.jpeg);
        try t.expectEqual(media.Format.jpeg, hdr.format);
        try t.expectEqual(fx.width, hdr.width);
        try t.expectEqual(fx.height, hdr.height);

        var surf = try media.decodeJpeg(t.allocator, fx.jpeg, .{}, .straight);
        defer surf.deinit(t.allocator);
        surf.assertInvariants();
        try t.expectEqual(fx.width, surf.width);
        try t.expectEqual(fx.height, surf.height);
        try t.expectEqual(media.AlphaMode.straight, surf.alpha_mode);
        try expectRgbaClose(surf.pixels, fx.ref_rgba, c.tol);
    }
}

test "jpeg decodeJpegInto zero-heap path and buffer bounds" {
    const fx = jpeg_fixtures.jpeg_420_17x13;
    var out_buf: [17 * 13 * 4]u8 = undefined;
    const surf = try media.decodeJpegInto(fx.jpeg, .{}, .straight, &out_buf);
    surf.assertInvariants();
    try t.expectEqual(fx.width, surf.width);
    try t.expectEqual(fx.height, surf.height);
    try expectRgbaClose(surf.pixels, fx.ref_rgba, 16);

    var tiny_buf: [16]u8 = undefined;
    try t.expectError(error.OutputBufferTooSmall, media.decodeJpegInto(fx.jpeg, .{}, .straight, &tiny_buf));
}

test "decodeImage auto-sniffs PNG and JPEG and rejects unknown or truncated inputs" {
    const png_bytes = [_]u8{ 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x08, 0x08, 0x06, 0x00, 0x00, 0x00, 0xc4, 0x0f, 0xbe, 0x8b, 0x00, 0x00, 0x00, 0x1c, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0x63, 0xb8, 0xb7, 0x76, 0xdf, 0x7f, 0x01, 0x05, 0x83, 0x06, 0x5c, 0x34, 0x03, 0x3e, 0x49, 0x10, 0xcd, 0x30, 0x2c, 0x4c, 0x00, 0x00, 0x7b, 0xc4, 0x85, 0x01, 0x2d, 0x39, 0x7b, 0x9b, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82 };

    var png_surf = try media.decodeImage(t.allocator, &png_bytes, .{});
    defer png_surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 8), png_surf.width);
    try t.expectEqual(@as(u32, 8), png_surf.height);
    try t.expectEqual([4]u8{ 0xde, 0xad, 0xbe, 0xff }, png_surf.pixelAt(0, 0));

    var jpeg_surf = try media.decodeImage(t.allocator, jpeg_fixtures.jpeg_444_13x9.jpeg, .{});
    defer jpeg_surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 13), jpeg_surf.width);
    try t.expectEqual(@as(u32, 9), jpeg_surf.height);
    try expectRgbaClose(jpeg_surf.pixels, jpeg_fixtures.jpeg_444_13x9.ref_rgba, 3);

    try t.expectError(error.TruncatedInput, media.decodeImage(t.allocator, &.{}, .{}));
    try t.expectError(error.MissingImageData, media.decodeImage(t.allocator, &.{ 0xff, 0xd8 }, .{}));
    try t.expectError(error.UnsupportedFormat, media.decodeImage(t.allocator, "GIF89a\x01\x00\x01\x00", .{}));
    try t.expectError(error.UnsupportedFormat, media.decodeImage(t.allocator, "RIFF\x00\x00\x00\x00WEBP", .{}));
}

test "decodeDataUri decodes base64 PNG and JPEG and enforces MIME, base64, and size bounds" {
    const png_bytes = [_]u8{ 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x08, 0x08, 0x06, 0x00, 0x00, 0x00, 0xc4, 0x0f, 0xbe, 0x8b, 0x00, 0x00, 0x00, 0x1c, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0x63, 0xb8, 0xb7, 0x76, 0xdf, 0x7f, 0x01, 0x05, 0x83, 0x06, 0x5c, 0x34, 0x03, 0x3e, 0x49, 0x10, 0xcd, 0x30, 0x2c, 0x4c, 0x00, 0x00, 0x7b, 0xc4, 0x85, 0x01, 0x2d, 0x39, 0x7b, 0x9b, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82 };

    const png_b64_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
    const png_b64 = try t.allocator.alloc(u8, png_b64_len);
    defer t.allocator.free(png_b64);
    _ = std.base64.standard.Encoder.encode(png_b64, &png_bytes);

    const png_uri = try std.fmt.allocPrint(t.allocator, "data:image/png;base64,{s}", .{png_b64});
    defer t.allocator.free(png_uri);
    var png_surf = try media.decodeDataUri(t.allocator, png_uri, .{});
    defer png_surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 8), png_surf.width);
    try t.expectEqual([4]u8{ 0xde, 0xad, 0xbe, 0xff }, png_surf.pixelAt(0, 0));

    const jpg = jpeg_fixtures.jpeg_gray_9x7;
    const jpg_b64_len = std.base64.standard.Encoder.calcSize(jpg.jpeg.len);
    const jpg_b64 = try t.allocator.alloc(u8, jpg_b64_len);
    defer t.allocator.free(jpg_b64);
    _ = std.base64.standard.Encoder.encode(jpg_b64, jpg.jpeg);

    // Case-insensitive scheme/media type + embedded whitespace in base64 payload.
    const jpg_uri = try std.fmt.allocPrint(t.allocator, "DATA:IMAGE/JPEG;BASE64, {s}\r\n{s} ", .{ jpg_b64[0..16], jpg_b64[16..] });
    defer t.allocator.free(jpg_uri);
    var jpg_surf = try media.decodeDataUri(t.allocator, jpg_uri, .{});
    defer jpg_surf.deinit(t.allocator);
    try t.expectEqual(jpg.width, jpg_surf.width);
    try t.expectEqual(jpg.height, jpg_surf.height);
    try expectRgbaClose(jpg_surf.pixels, jpg.ref_rgba, 3);

    // MIME mismatch: JPEG bytes declared as image/png.
    const mismatch_uri = try std.fmt.allocPrint(t.allocator, "data:image/png;base64,{s}", .{jpg_b64});
    defer t.allocator.free(mismatch_uri);
    try t.expectError(error.InvalidSignature, media.decodeDataUri(t.allocator, mismatch_uri, .{}));

    // MIME mismatch: PNG bytes declared as image/jpeg.
    const mismatch_uri2 = try std.fmt.allocPrint(t.allocator, "data:image/jpeg;base64,{s}", .{png_b64});
    defer t.allocator.free(mismatch_uri2);
    try t.expectError(error.InvalidSignature, media.decodeDataUri(t.allocator, mismatch_uri2, .{}));

    // Bound enforcement before decoding/allocating.
    try t.expectError(error.InputTooLarge, media.decodeDataUri(t.allocator, jpg_uri, .{ .max_compressed_bytes = 64 }));

    // Invalid URI / non-base64 / unsupported MIME / bad base64.
    try t.expectError(error.InvalidDataUri, media.decodeDataUri(t.allocator, "https://example.com/a.png", .{}));
    try t.expectError(error.InvalidDataUri, media.decodeDataUri(t.allocator, "data:image/png;base64", .{}));
    try t.expectError(error.UnsupportedDataUri, media.decodeDataUri(t.allocator, "data:image/png,rawbytes", .{}));
    try t.expectError(error.UnsupportedDataUri, media.decodeDataUri(t.allocator, "data:text/plain;base64,SGVsbG8=", .{}));
    try t.expectError(error.InvalidBase64, media.decodeDataUri(t.allocator, "data:image/png;base64,!!!invalid!!!", .{}));
    try t.expectError(error.InvalidBase64, media.decodeDataUri(t.allocator, "data:image/png;base64,ABC", .{}));
}

test "jpeg rejects progressive, invalid tables, limits, corrupt restart markers, and marker floods" {
    // Progressive SOF2 rejected.
    try t.expectError(error.UnsupportedFormat, media.decodeJpeg(t.allocator, &jpeg_fixtures.jpeg_progressive_8x8, .{}, .straight));

    // Dimension and pixel limits enforced.
    try t.expectError(error.DimensionsExceedLimit, media.decodeJpeg(t.allocator, jpeg_fixtures.jpeg_420_17x13.jpeg, .{ .max_width = 16 }, .straight));
    try t.expectError(error.PixelBudgetExceeded, media.decodeJpeg(t.allocator, jpeg_fixtures.jpeg_420_17x13.jpeg, .{ .max_pixels = 100 }, .straight));
    try t.expectError(error.InputTooLarge, media.decodeJpeg(t.allocator, jpeg_fixtures.jpeg_420_17x13.jpeg, .{ .max_compressed_bytes = 100 }, .straight));

    // 16-bit DQT rejected.
    var dqt16: [137]u8 = @splat(0x01);
    @memcpy(dqt16[0..7], &[_]u8{ 0xff, 0xd8, 0xff, 0xdb, 0x00, 0x83, 0x10 });
    @memcpy(dqt16[135..137], &[_]u8{ 0xff, 0xd9 });
    try t.expectError(error.UnsupportedFormat, media.decodeJpeg(t.allocator, &dqt16, .{}, .straight));

    // Zero quantization value rejected.
    var dqt_zero: [73]u8 = @splat(0x01);
    @memcpy(dqt_zero[0..8], &[_]u8{ 0xff, 0xd8, 0xff, 0xdb, 0x00, 0x43, 0x00, 0x00 });
    @memcpy(dqt_zero[71..73], &[_]u8{ 0xff, 0xd9 });
    try t.expectError(error.InvalidQuantTable, media.decodeJpeg(t.allocator, &dqt_zero, .{}, .straight));

    // Oversized Huffman code-space (3 symbols of length 1 > 2 slots) rejected.
    const bad_dht = [_]u8{
        0xff, 0xd8,
        0xff, 0xc4, 0x00, 0x16, // DHT len=22 (2 + 1 + 16 + 3)
        0x00, // class=0 (DC), id=0
        0x03,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x01,
        0x02,
        0xff,
        0xd9,
    };
    try t.expectError(error.InvalidHuffmanTable, media.decodeJpeg(t.allocator, &bad_dht, .{}, .straight));

    // Marker flood rejected by max_chunks.
    var flood: std.ArrayList(u8) = .empty;
    defer flood.deinit(t.allocator);
    try flood.appendSlice(t.allocator, &.{ 0xff, 0xd8 });
    for (0..20) |_| {
        try flood.appendSlice(t.allocator, &.{ 0xff, 0xfe, 0x00, 0x02 }); // empty COM
    }
    try flood.appendSlice(t.allocator, &.{ 0xff, 0xd9 });
    try t.expectError(error.TooManyMarkers, media.decodeJpeg(t.allocator, flood.items, .{ .max_chunks = 8 }, .straight));

    // Corrupt restart marker (mutate first RST0 0xFF 0xD0 -> 0xFF 0xD5).
    const dri_copy = try t.allocator.dupe(u8, jpeg_fixtures.jpeg_dri_16x16.jpeg);
    defer t.allocator.free(dri_copy);
    var mutated = false;
    var idx: usize = 0;
    while (idx + 1 < dri_copy.len) : (idx += 1) {
        if (dri_copy[idx] == 0xff and dri_copy[idx + 1] == 0xd0) {
            dri_copy[idx + 1] = 0xd5;
            mutated = true;
            break;
        }
    }
    try t.expect(mutated);
    try t.expectError(error.InvalidRestartMarker, media.decodeJpeg(t.allocator, dri_copy, .{}, .straight));
}

test "jpeg truncation sweep and deterministic mutation fuzz never panic or leak" {
    const targets = [_][]const u8{
        jpeg_fixtures.jpeg_420_17x13.jpeg,
        jpeg_fixtures.jpeg_dri_16x16.jpeg,
    };
    for (targets) |bytes| {
        for (0..bytes.len) |cut| {
            if (media.decodeJpeg(t.allocator, bytes[0..cut], .{
                .max_width = 64,
                .max_height = 64,
                .max_pixels = 4096,
                .max_compressed_bytes = 4096,
            }, .straight)) |*surf| {
                var owned = surf.*;
                owned.assertInvariants();
                owned.deinit(t.allocator);
            } else |_| {}
        }
    }

    var prng = std.Random.DefaultPrng.init(0x9e37_79b9_7f4a_7c15);
    const rand = prng.random();
    const work = try t.allocator.dupe(u8, jpeg_fixtures.jpeg_444_13x9.jpeg);
    defer t.allocator.free(work);

    for (0..256) |_| {
        @memcpy(work, jpeg_fixtures.jpeg_444_13x9.jpeg);
        const flips = rand.intRangeAtMost(usize, 1, 6);
        for (0..flips) |_| {
            const pos = rand.uintLessThan(usize, work.len);
            work[pos] ^= rand.int(u8);
        }
        if (media.decodeJpeg(t.allocator, work, .{
            .max_width = 64,
            .max_height = 64,
            .max_pixels = 4096,
            .max_compressed_bytes = 4096,
        }, .straight)) |*surf| {
            var owned = surf.*;
            owned.assertInvariants();
            owned.deinit(t.allocator);
        } else |_| {}
    }
}
