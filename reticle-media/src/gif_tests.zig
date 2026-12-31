const std = @import("std");
const gif = @import("gif.zig");
const probe = @import("probe.zig");
const surface = @import("surface.zig");
const t = std.testing;

const red = [4]u8{ 255, 0, 0, 255 };
const blue = [4]u8{ 0, 0, 255, 255 };
const clear = [4]u8{ 0, 0, 0, 0 };
const table = "\xff\x00\x00\x00\x00\xff";
const header = "GIF87a\x02\x00\x01\x00\x80\x00\x00" ++ table;
const origin = "\x2c\x00\x00\x00\x00";
const descriptor = origin ++ "\x02\x00\x01\x00\x00";
// Clear, red, blue, end. Each code is three bits, low bits first.
const red_blue = "\x02\x02\x44\x0a\x00";
const gif87 = header ++ descriptor ++ red_blue ++ "\x3b";
const gce = "\x21\xf9\x04\x01\x00\x00\x01\x00";
const comment = "\x21\xfe\x03abc\x02de\x00";
const loop = "\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00";
const partial = "\x2c\x01\x00\x01\x00\x02\x00\x01\x00\x80" ++ "\x12\x34\x56\x78\x9a\xbc" ++ red_blue;
const screen = "GIF89a\x04\x00\x03\x00\x80\x01\x00" ++ table;
const first = screen ++ loop ++ gce ++ comment ++ partial;
const animated = first ++ descriptor ++ red_blue ++ "\x3b";

test "GIF87a decodes global RGB entries in raster order" {
    var image = try gif.decode(t.allocator, gif87, .{}, .straight);
    defer image.deinit(t.allocator);
    try t.expectEqual(2, image.width);
    try t.expectEqual(1, image.height);
    try t.expectEqualSlices(u8, &(red ++ blue), image.pixels);
}

test "GIF accepts a trailing byte after the engine's lazy image" {
    // The 1x1 red GIF in reticle-engine/src/tests/frame_pictures.zig.
    const lazy = "GIF89a\x01\x00\x01\x00\x80\x00\x00\xff\x00\x00\xff\xff\xff" ++
        origin ++ "\x01\x00\x01\x00\x00\x02\x02\x44\x01\x00\x3b";
    var image = try gif.decode(t.allocator, lazy ++ "\x00", .{}, .straight);
    defer image.deinit(t.allocator);
    try t.expectEqualSlices(u8, &red, image.pixels);
}

test "GIF stops at the first complete image regardless of later blocks or trailer" {
    const complete = header ++ descriptor ++ red_blue;
    for ([_][]const u8{
        complete,
        complete ++ "\x2c", // truncated second descriptor
        complete ++ comment ++ comment ++ "\x3b",
    }) |input| {
        var image = try gif.decode(t.allocator, input, .{ .max_chunks = 1 }, .straight);
        defer image.deinit(t.allocator);
        try t.expectEqualSlices(u8, &(red ++ blue), image.pixels);
    }
}

test "GIF accepts disposal 4 and ignores out-of-palette control and background indices" {
    const body = descriptor ++ red_blue ++ "\x3b";
    for ([_][]const u8{
        header ++ "\x21\xf9\x04\x10\x00\x00\x00\x00" ++ body,
        header ++ "\x21\xf9\x04\x01\x00\x00\x02\x00" ++ body,
        "GIF89a\x02\x00\x01\x00\x80\x02\x00" ++ table ++ body,
    }) |input| {
        var image = try gif.decode(t.allocator, input, .{}, .straight);
        defer image.deinit(t.allocator);
        try t.expectEqualSlices(u8, &(red ++ blue), image.pixels);
    }
}

test "GIF grows a small or empty logical screen to fit the first image at its offset" {
    for ([_][]const u8{
        header ++ partial ++ "\x3b",
        "GIF89a\x00\x00\x00\x00\x00\x00\x00" ++ partial ++ "\x3b",
    }) |input| {
        const size = try probe.probeHeader(input);
        var image = try gif.decode(t.allocator, input, .{}, .straight);
        defer image.deinit(t.allocator);
        try t.expectEqual(3, image.width);
        try t.expectEqual(2, image.height);
        try t.expectEqual(size.width, image.width);
        try t.expectEqual(size.height, image.height);
        try t.expectEqual(clear, image.pixelAt(0, 0));
        try t.expectEqual([4]u8{ 0x12, 0x34, 0x56, 255 }, image.pixelAt(1, 1));
        try t.expectEqual([4]u8{ 0x78, 0x9a, 0xbc, 255 }, image.pixelAt(2, 1));
    }
}

test "GIF89a keeps only the first image, preserving control across comments and selecting its local palette" {
    for ([_]surface.AlphaMode{ .straight, .premultiplied }) |mode| {
        var image = try gif.decode(t.allocator, animated, .{}, mode);
        defer image.deinit(t.allocator);
        try t.expectEqual(mode, image.alpha_mode);
        try t.expectEqual(4, image.width);
        try t.expectEqual(3, image.height);
        for (0..3) |y| {
            for (0..4) |x| {
                const expected = if (x == 1 and y == 1) [4]u8{ 0x12, 0x34, 0x56, 0xff } else clear;
                try t.expectEqual(expected, image.pixelAt(@intCast(x), @intCast(y)));
            }
        }
    }
}

test "GIF leaves uncovered pixels transparent with or without a global table" {
    const plain_text = "\x21\x01\x0c\x00\x00\x00\x00\x01\x00\x01\x00\x01\x01\x00\x01\x01A\x00";
    var image = try gif.decode(t.allocator, screen ++ gce ++ plain_text ++ partial ++ "\x3b", .{}, .straight);
    defer image.deinit(t.allocator);
    try t.expectEqual(clear, image.pixelAt(0, 0));
    try t.expectEqual([4]u8{ 0x78, 0x9a, 0xbc, 255 }, image.pixelAt(2, 1));
    var local = try gif.decode(t.allocator, "GIF89a\x04\x00\x03\x00\x00\x00\x00" ++ partial ++ "\x3b", .{}, .straight);
    defer local.deinit(t.allocator);
    try t.expectEqual(clear, local.pixelAt(0, 0));
    try t.expectEqual([4]u8{ 0x12, 0x34, 0x56, 255 }, local.pixelAt(1, 1));
}

test "GIF four interlace passes visit rows 0 8, 4, 2 6 10, 1 3 5 7 9" {
    const interlaced = "GIF89a\x01\x00\x0b\x00\x83\x00\x00" ++
        "\x00\x00\x00\x01\x00\x00\x02\x00\x00\x03\x00\x00" ++
        "\x04\x00\x00\x05\x00\x00\x06\x00\x00\x07\x00\x00" ++
        "\x08\x00\x00\x09\x00\x00\x0a\x00\x00\x0b\x00\x00" ++
        "\x0c\x00\x00\x0d\x00\x00\x0e\x00\x00\x0f\x00\x00" ++
        origin ++ "\x01\x00\x0b\x00\x40\x04\x09\x10\x20\x22\x8c\x0a\xa3\x9c\x14\x01\x00\x3b";
    var image = try gif.decode(t.allocator, interlaced, .{}, .straight);
    defer image.deinit(t.allocator);
    for (0..11) |y| {
        try t.expectEqual([4]u8{ @intCast(y), 0, 0, 255 }, image.pixelAt(0, @intCast(y)));
    }
    const tiny = header ++ origin ++ "\x02\x00\x01\x00\x40" ++ red_blue ++ "\x3b";
    var single = try gif.decode(t.allocator, tiny, .{}, .straight);
    defer single.deinit(t.allocator);
    try t.expectEqualSlices(u8, &(red ++ blue), single.pixels);
}

test "GIF LZW handles next-code references, sub-block boundaries, width growth and clear" {
    // 4,0,6,7 at three bits, 8,1,9,4 at four bits, then 1,6,5 at three.
    const stream = "GIF89a\x13\x00\x01\x00\x80\x00\x00" ++ table ++
        origin ++ "\x13\x00\x01\x00\x00\x02\x01\x84\x02\x8f\x91\x02\x14\x17\x00\x3b";
    var image = try gif.decode(t.allocator, stream, .{}, .straight);
    defer image.deinit(t.allocator);
    for (0..19) |x| {
        try t.expectEqual(if (x == 10 or x >= 15) blue else red, image.pixelAt(@intCast(x), 0));
    }
}

fn emit(data: []u8, pos: *usize, code: u16, width: usize) void {
    for (0..width) |i| {
        if (code & (@as(u16, 1) << @intCast(i)) != 0) data[pos.* / 8] |= @as(u8, 1) << @intCast(pos.* % 8);
        pos.* += 1;
    }
}

test "GIF LZW grows through 12 bits, keeps a full dictionary and accepts a deferred clear" {
    var data: [6200]u8 = @splat(0);
    var bits: usize = 0;
    emit(&data, &bits, 4, 3);
    var literal: u16 = 0;
    for ([_]usize{ 3, 8, 16, 32, 64, 128, 256, 512, 1024, 2053 }, 3..) |n, width| {
        for (0..n) |_| {
            emit(&data, &bits, literal, width);
            literal ^= 1;
        }
    }
    emit(&data, &bits, 4095, 12); // the last dictionary entry expands to 1,0
    emit(&data, &bits, 4, 12);
    emit(&data, &bits, 1, 3);
    emit(&data, &bits, 5, 3);

    const prefix = "GIF89a\x03\x10\x01\x00\x80\x00\x00" ++ table ++ origin ++ "\x03\x10\x01\x00\x00\x02";
    var stream: [6400]u8 = undefined;
    @memcpy(stream[0..prefix.len], prefix);
    var pos: usize = prefix.len;
    var raw: []const u8 = data[0 .. (bits + 7) / 8];
    while (raw.len != 0) {
        const n: usize = @min(raw.len, 255);
        stream[pos] = @intCast(n);
        @memcpy(stream[pos + 1 ..][0..n], raw[0..n]);
        raw = raw[n..];
        pos += n + 1;
    }
    stream[pos..][0..2].* = .{ 0, 0x3b };
    var image = try gif.decode(t.allocator, stream[0 .. pos + 2], .{ .max_width = 4099 }, .straight);
    defer image.deinit(t.allocator);
    for (0..4096) |x| try t.expectEqual(if (x % 2 == 0) red else blue, image.pixelAt(@intCast(x), 0));
    try t.expectEqualSlices(u8, &(blue ++ red ++ blue), image.pixels[4096 * 4 ..]);
}

test "GIF enforces input, logical screen, frame rectangle and block limits before allocation" {
    const fail = t.failing_allocator;
    try t.expectError(error.InputTooLarge, gif.decode(fail, gif87, .{ .max_compressed_bytes = gif87.len - 1 }, .straight));
    try t.expectError(error.DimensionsExceedLimit, gif.decode(fail, "GIF89a\xff\xff\xff\xff\x00\x00\x00", .{}, .straight));
    try t.expectError(error.InvalidDimensions, gif.decode(fail, header ++ origin ++ "\x00\x00\x01\x00\x00", .{}, .straight));
    try t.expectError(error.PixelBudgetExceeded, gif.decode(fail, animated, .{ .max_pixels = 11 }, .straight));
    try t.expectError(error.TooManyChunks, gif.decode(fail, animated, .{ .max_chunks = 3 }, .straight));
    try t.expectError(error.DimensionsExceedLimit, gif.decode(fail, header ++ partial, .{ .max_width = 2 }, .straight));
    try t.expectError(error.PixelBudgetExceeded, gif.decode(fail, header ++ partial, .{ .max_pixels = 5 }, .straight));
    try t.expectError(error.OutOfMemory, gif.decode(fail, gif87, .{ .max_compressed_bytes = gif87.len }, .straight));
}

test "GIF rejects malformed control, palette, image and LZW blocks" {
    const payload = header ++ descriptor;
    for ([_]struct { []const u8, gif.DecodeError }{
        .{ "GIF99a", error.InvalidSignature },
        .{ header ++ "\x3b", error.MissingImageData },
        .{ header ++ "\x21\xf9\x03\x01\x00\x00\x00\x00", error.InvalidGif },
        .{ screen ++ gce ++ gce ++ partial ++ "\x3b", error.InvalidGif },
        .{ "GIF89a\x02\x00\x01\x00\x00\x00\x00" ++ descriptor, error.MissingPalette },
        .{ payload ++ "\x02\x02\x84\x0a\x00\x3b", error.PaletteIndexOutOfBounds },
        .{ payload ++ "\x01", error.InvalidLzw },
        .{ payload ++ "\x09", error.InvalidLzw },
        .{ payload ++ "\x02\x00\x3b", error.MissingImageData },
        .{ payload ++ "\x02\x02\x74\x01\x00\x3b", error.InvalidLzw }, // next code without previous
        .{ payload ++ "\x02\x02\xcc\x0b\x00\x3b", error.InvalidLzw }, // forward reference
        .{ payload ++ "\x02\x02\x84\x0b\x00\x3b", error.DecompressionOverflow },
        .{ payload ++ "\x02\x02\x44\x01\x00\x3b", error.TruncatedInput }, // early EOI
        .{ payload ++ "\x02\x01\x44\x00\x3b", error.TruncatedInput }, // missing EOI
        .{ payload ++ "\x02\x03\x44\x0a\x00\x00\x3b", error.InvalidLzw }, // bytes after EOI
    }) |case| {
        try t.expectError(case[1], gif.decode(t.allocator, case[0], .{}, .straight));
    }
}

test "GIF truncation fails only before the first image is complete and byte mutations remain bounded" {
    const limits: surface.Limits = .{ .max_width = 16, .max_height = 16, .max_pixels = 64 };
    for ([_][]const u8{ gif87, animated }, [_]usize{ gif87.len - 1, first.len }) |input, complete| {
        var full = try gif.decode(t.allocator, input, limits, .straight);
        defer full.deinit(t.allocator);
        var bytes: [animated.len]u8 = undefined;
        @memcpy(bytes[0..input.len], input);
        for (0..input.len) |i| {
            if (gif.decode(t.allocator, input[0..i], limits, .straight)) |ok| {
                var image = ok;
                defer image.deinit(t.allocator);
                try t.expect(i >= complete);
                try t.expectEqualSlices(u8, full.pixels, image.pixels);
            } else |_| try t.expect(i < complete);
            for (0..8) |bit| {
                bytes[i] = input[i] ^ (@as(u8, 1) << @intCast(bit));
                var image = gif.decode(t.allocator, bytes[0..input.len], limits, .straight) catch continue;
                defer image.deinit(t.allocator);
                image.assertInvariants();
                try t.expect(image.pixelCount() <= limits.max_pixels);
            }
            bytes[i] = input[i];
        }
    }
}
