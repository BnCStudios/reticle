//! The PNG decoder.

const std = @import("std");
const media = @import("root.zig");
const support = @import("test_support.zig");

const t = std.testing;
const appendChunk = support.appendChunk;
const buildPng = support.buildPng;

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
        const raw = try support.filterRows(t.allocator, &expected, width, height, 4, filter_type);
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
        var raw_buf: [height * (width * 4 + 1) + 1]u8 = undefined;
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
    const compressed_png = support.checker_png;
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

    const deflate_bomb = support.deflate_bomb;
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

const Kind = struct { color_type: u8, bit_depth: u8, channels: u8 };

const kinds = [_]Kind{
    .{ .color_type = 0, .bit_depth = 1, .channels = 1 },
    .{ .color_type = 0, .bit_depth = 2, .channels = 1 },
    .{ .color_type = 0, .bit_depth = 4, .channels = 1 },
    .{ .color_type = 0, .bit_depth = 8, .channels = 1 },
    .{ .color_type = 2, .bit_depth = 8, .channels = 3 },
    .{ .color_type = 3, .bit_depth = 1, .channels = 1 },
    .{ .color_type = 3, .bit_depth = 2, .channels = 1 },
    .{ .color_type = 3, .bit_depth = 4, .channels = 1 },
    .{ .color_type = 3, .bit_depth = 8, .channels = 1 },
    .{ .color_type = 4, .bit_depth = 8, .channels = 2 },
    .{ .color_type = 6, .bit_depth = 8, .channels = 4 },
};

/// Encodes random samples of one kind with the given row filters, then checks
/// every decoded pixel against the samples themselves.
fn expectKind(kind: Kind, width: usize, height: usize, filters: []const u8, with_trns: bool) !void {
    var prng: std.Random.DefaultPrng = .init(@as(u64, kind.color_type) * 1000 + @as(u64, kind.bit_depth) * 100 + width);
    const random = prng.random();
    const gpa = t.allocator;

    const max_sample: u16 = (@as(u16, 1) << @intCast(kind.bit_depth)) - 1;
    const samples = try gpa.alloc(u8, width * height * kind.channels);
    defer gpa.free(samples);
    for (samples) |*s| s.* = @intCast(random.uintAtMost(u16, max_sample));

    const row_bytes = (width * kind.channels * kind.bit_depth + 7) / 8;
    const packed_rows = try gpa.alloc(u8, row_bytes * height);
    defer gpa.free(packed_rows);
    @memset(packed_rows, 0);
    for (0..height) |y| {
        for (0..width * kind.channels) |i| {
            const bit = i * kind.bit_depth;
            const shift: u3 = @intCast(8 - kind.bit_depth - bit % 8);
            packed_rows[y * row_bytes + bit / 8] |= samples[y * width * kind.channels + i] << shift;
        }
    }
    const bpp = @max(1, @as(usize, kind.channels) * kind.bit_depth / 8);
    const raw = try support.filterPacked(gpa, packed_rows, row_bytes, height, bpp, filters);
    defer gpa.free(raw);

    var palette: [768]u8 = undefined;
    random.bytes(&palette);
    var alphas: [256]u8 = undefined;
    random.bytes(&alphas);
    const palette_len: usize = @as(usize, max_sample) + 1;
    const alpha_len = (palette_len + 1) / 2;
    var key: [6]u8 = @splat(0);
    var trns: ?[]const u8 = null;
    if (with_trns) switch (kind.color_type) {
        0 => {
            key[1] = samples[0];
            trns = key[0..2];
        },
        2 => {
            for (0..3) |c| key[c * 2 + 1] = samples[c];
            trns = &key;
        },
        3 => trns = alphas[0..alpha_len],
        else => unreachable,
    };

    const file = try buildPng(gpa, .{
        .width = @intCast(width),
        .height = @intCast(height),
        .bit_depth = kind.bit_depth,
        .color_type = kind.color_type,
        .plte = if (kind.color_type == 3) palette[0 .. palette_len * 3] else null,
        .trns = trns,
    }, raw);
    defer gpa.free(file);

    var surf = try media.decodePng(gpa, file, .{}, .straight);
    defer surf.deinit(gpa);
    for (0..height) |y| {
        for (0..width) |x| {
            const s = samples[(y * width + x) * kind.channels ..][0..kind.channels];
            const want: [4]u8 = switch (kind.color_type) {
                0 => gray: {
                    const g: u8 = @intCast(@as(u16, s[0]) * 255 / max_sample);
                    const clear = with_trns and s[0] == key[1];
                    break :gray .{ g, g, g, if (clear) 0 else 255 };
                },
                2 => rgb: {
                    const clear = with_trns and s[0] == key[1] and s[1] == key[3] and s[2] == key[5];
                    break :rgb .{ s[0], s[1], s[2], if (clear) 0 else 255 };
                },
                3 => indexed: {
                    const i: usize = s[0];
                    const a: u8 = if (with_trns and i < alpha_len) alphas[i] else 255;
                    break :indexed .{ palette[i * 3], palette[i * 3 + 1], palette[i * 3 + 2], a };
                },
                4 => .{ s[0], s[0], s[0], s[1] },
                else => .{ s[0], s[1], s[2], s[3] },
            };
            try t.expectEqual(want, surf.pixelAt(@intCast(x), @intCast(y)));
        }
    }
}

test "png every colour type and bit depth decodes under every filter" {
    for (kinds) |kind| {
        for (0..5) |filter| {
            for ([_]usize{ 1, 3, 9, 17 }) |width| {
                try expectKind(kind, width, 5, &.{@intCast(filter)}, false);
                if (kind.color_type == 0 or kind.color_type == 2 or kind.color_type == 3) {
                    try expectKind(kind, width, 5, &.{@intCast(filter)}, true);
                }
            }
        }
    }
}

test "png rows may change filter from one row to the next" {
    for (kinds) |kind| {
        try expectKind(kind, 11, 11, &.{ 4, 3, 2, 1, 0, 4, 4, 3, 3, 1, 2 }, false);
    }
}

test "png paeth picks left, then up, then up-left" {
    // Two rows of two gray pixels. The second row is filtered with Paeth.
    const cases = [_]struct { c: u8, b: u8, a: u8, want: u8 }{
        .{ .c = 10, .b = 10, .a = 50, .want = 50 }, // left is nearest
        .{ .c = 10, .b = 50, .a = 10, .want = 50 }, // up is nearest
        .{ .c = 20, .b = 30, .a = 10, .want = 20 }, // up-left is nearest
        .{ .c = 10, .b = 12, .a = 6, .want = 6 }, // left ties with up-left
        .{ .c = 10, .b = 6, .a = 12, .want = 6 }, // up ties with up-left
    };
    for (cases) |case| {
        // Rows: (c, b) and (a, x) with x stored as 0, so x decodes to the prediction.
        const raw = [_]u8{ 0, case.c, case.b, 4, case.a -% case.c, 0 };
        const file = try buildPng(t.allocator, .{ .width = 2, .height = 2, .bit_depth = 8, .color_type = 0 }, &raw);
        defer t.allocator.free(file);
        var surf = try media.decodePng(t.allocator, file, .{}, .straight);
        defer surf.deinit(t.allocator);
        try t.expectEqual(case.a, surf.pixelAt(0, 1)[0]);
        try t.expectEqual(case.want, surf.pixelAt(1, 1)[0]);
    }
}

test "png rejects bit depths and colour types it does not decode" {
    const bad = [_][2]u8{
        .{ 0, 16 }, .{ 0, 3 }, .{ 2, 4 },  .{ 2, 16 }, .{ 3, 16 }, .{ 4, 4 },
        .{ 4, 16 }, .{ 6, 4 }, .{ 6, 16 }, .{ 1, 8 },  .{ 5, 8 },  .{ 7, 8 },
    };
    for (bad) |pair| {
        const file = try buildPng(t.allocator, .{ .width = 1, .height = 1, .color_type = pair[0], .bit_depth = pair[1] }, &.{ 0, 0 });
        defer t.allocator.free(file);
        try t.expectError(error.UnsupportedFormat, media.decodePng(t.failing_allocator, file, .{}, .straight));
    }
}

/// A 1x1 RGBA image whose pixel data is followed by `empty_blocks` stored
/// blocks of length 0, the last of them final. Go's compressor ends its streams
/// with one.
fn emptyTailPng(allocator: std.mem.Allocator, raw: []const u8, empty_blocks: usize) ![]u8 {
    var z: std.ArrayList(u8) = .empty;
    defer z.deinit(allocator);
    try z.appendSlice(allocator, &.{ 0x78, 0x9c, 0x00, @intCast(raw.len), 0x00, @intCast(255 - raw.len), 0xff });
    try z.appendSlice(allocator, raw);
    for (0..empty_blocks) |i| {
        try z.appendSlice(allocator, &.{ @intFromBool(i + 1 == empty_blocks), 0x00, 0x00, 0xff, 0xff });
    }
    var adler: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler, std.hash.Adler32.hash(raw), .big);
    try z.appendSlice(allocator, &adler);
    return support.buildPngZlib(allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 6 }, z.items);
}

test "png accepts empty stored blocks after the last pixel" {
    const raw = [_]u8{ 0, 1, 2, 3, 4 };
    for (1..4) |empty_blocks| {
        const file = try emptyTailPng(t.allocator, &raw, empty_blocks);
        defer t.allocator.free(file);
        var surf = try media.decodePng(t.allocator, file, .{}, .straight);
        defer surf.deinit(t.allocator);
        try t.expectEqual([4]u8{ 1, 2, 3, 4 }, surf.pixelAt(0, 0));
    }
}

test "png rejects a stream one byte long or one byte short" {
    for ([_]usize{ 4, 6, 7 }) |len| {
        const raw: [7]u8 = @splat(0);
        const file = try emptyTailPng(t.allocator, raw[0..len], 1);
        defer t.allocator.free(file);
        const want: media.png.DecodeError = if (len < 5) error.TruncatedData else error.DecompressionOverflow;
        try t.expectError(want, media.decodePng(t.allocator, file, .{}, .straight));
    }
}

test "png pixel data may be split into one-byte IDAT chunks" {
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(t.allocator);
    // The signature and IHDR of the checkerboard, then its zlib stream byte by
    // byte, with empty chunks between.
    try file.appendSlice(t.allocator, support.checker_png[0..33]);
    for (support.checker_png[41..][0..28]) |byte| {
        try appendChunk(&file, t.allocator, "IDAT", &.{byte});
        try appendChunk(&file, t.allocator, "IDAT", &.{});
    }
    try appendChunk(&file, t.allocator, "IEND", &.{});
    var surf = try media.decodePng(t.allocator, file.items, .{}, .straight);
    defer surf.deinit(t.allocator);
    try support.expectPixelHash(surf.pixels, support.checker_hash);
}

test "png decoded pixels of the compressed fixture match their hash" {
    var surf = try media.decodePng(t.allocator, &support.checker_png, .{}, .straight);
    defer surf.deinit(t.allocator);
    try support.expectPixelHash(surf.pixels, support.checker_hash);
}

test "png reports an overlong stream that is also damaged as overlong" {
    // One stored block of one byte too many, then a block of the reserved type.
    const zdata = [_]u8{ 0x78, 0x9c, 0x00, 0x06, 0x00, 0xf9, 0xff, 0, 0, 0, 0, 0, 0, 0x07 };
    const file = try support.buildPngZlib(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 6 }, &zdata);
    defer t.allocator.free(file);
    try t.expectError(error.DecompressionOverflow, media.decodePng(t.allocator, file, .{}, .straight));

    // The same block of the right length leaves only the damage.
    const short = [_]u8{ 0x78, 0x9c, 0x00, 0x05, 0x00, 0xfa, 0xff, 0, 0, 0, 0, 0, 0x07 };
    const other = try support.buildPngZlib(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 6 }, &short);
    defer t.allocator.free(other);
    try t.expectError(error.InvalidDeflateStream, media.decodePng(t.allocator, other, .{}, .straight));
}

test "png refuses more palette entries than the bit depth can name" {
    const palette: [768]u8 = @splat(77);
    for ([_]u8{ 1, 2, 4, 8 }) |depth| {
        const most = @as(usize, 1) << @intCast(depth);
        for ([_]usize{ 1, most - 1, most, most + 1, 256 }) |count| {
            errdefer std.debug.print("{d} entries for {d} bits\n", .{ count, depth });
            if (count * 3 > palette.len) continue;
            const file = try buildPng(t.allocator, .{ .width = 1, .height = 1, .bit_depth = depth, .color_type = 3, .plte = palette[0 .. count * 3] }, &.{ 0, 0 });
            defer t.allocator.free(file);
            if (count > most) {
                try t.expectError(error.InvalidChunk, media.decodePng(t.failing_allocator, file, .{}, .straight));
            } else {
                var surf = try media.decodePng(t.allocator, file, .{}, .straight);
                defer surf.deinit(t.allocator);
                try t.expectEqual([4]u8{ 77, 77, 77, 255 }, surf.pixelAt(0, 0));
            }
        }
    }
    // An RGB image only suggests its palette.
    const file = try buildPng(t.allocator, .{ .width = 1, .height = 1, .bit_depth = 8, .color_type = 2, .plte = &palette }, &.{ 0, 1, 2, 3 });
    defer t.allocator.free(file);
    var surf = try media.decodePng(t.allocator, file, .{}, .straight);
    defer surf.deinit(t.allocator);
    try t.expectEqual([4]u8{ 1, 2, 3, 255 }, surf.pixelAt(0, 0));
}
