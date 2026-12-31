//! Damaged, truncated and oversized input, limits, and failed allocations.

const std = @import("std");
const media = @import("root.zig");
const image = @import("image.zig");
const support = @import("test_support.zig");
const fixtures = @import("jpeg_fixtures.zig");

const t = std.testing;
const Allocator = std.mem.Allocator;
const Limits = media.Limits;

/// Tight enough that damaged headers cannot make a test slow.
const small: Limits = .{
    .max_width = 64,
    .max_height = 64,
    .max_pixels = 4096,
    .max_compressed_bytes = 4096,
};

/// A 3x3 indexed image with a palette, transparency and every sort of chunk.
fn smallPng(allocator: Allocator) ![]u8 {
    const raw = [_]u8{ 0, 0, 1, 2, 1, 1, 1, 1, 4, 1, 0, 0 };
    return support.buildPng(allocator, .{
        .width = 3,
        .height = 3,
        .bit_depth = 8,
        .color_type = 3,
        .plte = &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
        .trns = &.{ 0, 128 },
        .ancillary = .{ .tag = "tEXt", .data = "k\x00v" },
        .split_idat = true,
    }, &raw);
}

/// Decodes and drops the result. Nothing but a panic or a leak can fail here.
fn drain(bytes: []const u8) void {
    _ = media.probeHeader(bytes) catch {};
    var surf = image.decodeImageWithAlpha(t.allocator, bytes, small, .premultiplied) catch return;
    surf.assertInvariants();
    surf.deinit(t.allocator);
}

test "truncation at every offset of a PNG is an error" {
    const file = try smallPng(t.allocator);
    defer t.allocator.free(file);
    for ([_][]const u8{ file, &support.checker_png }) |whole| {
        var surf = try media.decodeImage(t.allocator, whole, small);
        surf.deinit(t.allocator);
        for (0..whole.len) |cut| {
            // An allocation of exactly `cut` bytes, so a read past it is seen.
            const prefix = try t.allocator.dupe(u8, whole[0..cut]);
            defer t.allocator.free(prefix);
            if (media.decodeImage(t.allocator, prefix, small)) |ok| {
                var owned = ok;
                owned.deinit(t.allocator);
                return error.TruncatedFileDecoded;
            } else |_| {}
        }
    }
}

test "truncation at every offset of a JPEG is an error until the last scan byte" {
    const files = [_][]const u8{
        fixtures.jpeg_gray_9x7.jpeg,
        fixtures.jpeg_420_17x13.jpeg,
        fixtures.jpeg_dri_16x16.jpeg,
    };
    for (files) |whole| {
        var full = try media.decodeImage(t.allocator, whole, small);
        defer full.deinit(t.allocator);
        try t.expectEqualSlices(u8, &.{ 0xff, 0xd9 }, whole[whole.len - 2 ..]);
        for (0..whole.len) |cut| {
            const prefix = try t.allocator.dupe(u8, whole[0..cut]);
            defer t.allocator.free(prefix);
            if (media.decodeImage(t.allocator, prefix, small)) |ok| {
                // Only the end-of-image marker is missing.
                var owned = ok;
                defer owned.deinit(t.allocator);
                try t.expect(cut >= whole.len - 2);
                try t.expectEqualSlices(u8, full.pixels, owned.pixels);
            } else |_| try t.expect(cut < whole.len - 2);
        }
    }
}

test "every one-bit flip of a PNG is caught" {
    const file = try smallPng(t.allocator);
    defer t.allocator.free(file);
    const work = try t.allocator.dupe(u8, file);
    defer t.allocator.free(work);
    for (0..file.len) |i| {
        for (0..8) |bit| {
            work[i] = file[i] ^ (@as(u8, 1) << @intCast(bit));
            if (media.decodePng(t.allocator, work, small, .straight)) |ok| {
                var owned = ok;
                owned.deinit(t.allocator);
                std.debug.print("flip of byte {d} bit {d} decoded\n", .{ i, bit });
                return error.DamagedFileDecoded;
            } else |_| {}
        }
        work[i] = file[i];
    }
}

test "byte flips behind repaired checksums never panic or leak" {
    const file = try smallPng(t.allocator);
    defer t.allocator.free(file);
    for ([_][]const u8{ file, &support.checker_png }) |whole| {
        const work = try t.allocator.dupe(u8, whole);
        defer t.allocator.free(work);
        for (0..whole.len) |i| {
            for (0..256) |value| {
                @memcpy(work, whole);
                work[i] = @intCast(value);
                support.repairCrcs(work);
                drain(work);
            }
        }
        var prng: std.Random.DefaultPrng = .init(0x1d47);
        const random = prng.random();
        for (0..4000) |_| {
            @memcpy(work, whole);
            for (0..random.intRangeAtMost(usize, 2, 8)) |_| {
                work[random.uintLessThan(usize, work.len)] = random.int(u8);
            }
            support.repairCrcs(work);
            drain(work);
        }
    }
}

test "every byte value at every offset of a JPEG never panics or leaks" {
    for ([_][]const u8{ fixtures.jpeg_gray_9x7.jpeg, fixtures.jpeg_dri_16x16.jpeg }) |whole| {
        const work = try t.allocator.dupe(u8, whole);
        defer t.allocator.free(work);
        for (0..whole.len) |i| {
            for (0..256) |value| {
                work[i] = @intCast(value);
                drain(work);
            }
            work[i] = whole[i];
        }
        var prng: std.Random.DefaultPrng = .init(0x1d48);
        const random = prng.random();
        for (0..4000) |_| {
            @memcpy(work, whole);
            for (0..random.intRangeAtMost(usize, 2, 8)) |_| {
                work[random.uintLessThan(usize, work.len)] = random.int(u8);
            }
            drain(work[0..random.uintAtMost(usize, work.len)]);
        }
    }
}

test "random and cut zlib streams never panic or leak" {
    const spec: support.PngSpec = .{ .width = 8, .height = 8, .bit_depth = 8, .color_type = 6 };
    const stream = support.checker_png[41..][0..28];
    for (0..stream.len) |cut| {
        const file = try support.buildPngZlib(t.allocator, spec, stream[0..cut]);
        defer t.allocator.free(file);
        if (media.decodePng(t.allocator, file, small, .straight)) |ok| {
            var owned = ok;
            owned.deinit(t.allocator);
            return error.TruncatedStreamDecoded;
        } else |_| {}
    }

    var prng: std.Random.DefaultPrng = .init(0xdef1a7e);
    const random = prng.random();
    var body: [96]u8 = undefined;
    for (0..20_000) |_| {
        const len = random.uintAtMost(usize, body.len - 2);
        body[0] = 0x78;
        body[1] = 0x9c;
        random.bytes(body[2..]);
        // Half of the streams start with a dynamic block, the deepest path.
        if (random.boolean()) body[2] = (body[2] & 0xf8) | 0x05;
        const file = try support.buildPngZlib(t.allocator, spec, body[0 .. len + 2]);
        defer t.allocator.free(file);
        drain(file);
    }
}

test "an oversized header is refused before anything is allocated" {
    // `failing_allocator` turns any allocation into OutOfMemory.
    const no_memory = t.failing_allocator;
    const max = std.math.maxInt(u32);
    for ([_][2]u32{ .{ small.max_width + 1, 1 }, .{ 1, small.max_height + 1 }, .{ max, max }, .{ max, 1 } }) |size| {
        const file = try support.buildPng(t.allocator, .{ .width = size[0], .height = size[1], .bit_depth = 8, .color_type = 6 }, &.{0});
        defer t.allocator.free(file);
        try t.expectError(error.DimensionsExceedLimit, media.decodePng(no_memory, file, small, .straight));
        try t.expectError(error.DimensionsExceedLimit, media.decodeImage(no_memory, file, small));
    }

    // With the limits wide open the sizes overflow, which is also an error.
    const open: Limits = .{ .max_width = max, .max_height = max, .max_pixels = std.math.maxInt(u64) };
    const huge = try support.buildPng(t.allocator, .{ .width = max, .height = max, .bit_depth = 8, .color_type = 6 }, &.{0});
    defer t.allocator.free(huge);
    try t.expectError(error.PixelBudgetExceeded, media.decodePng(no_memory, huge, open, .straight));
    const gray = try support.buildPng(t.allocator, .{ .width = max, .height = max, .bit_depth = 1, .color_type = 0 }, &.{0});
    defer t.allocator.free(gray);
    try t.expectError(error.PixelBudgetExceeded, media.decodePng(no_memory, gray, open, .straight));

    const zero = try support.buildPng(t.allocator, .{ .width = 0, .height = 1, .bit_depth = 8, .color_type = 6 }, &.{0});
    defer t.allocator.free(zero);
    try t.expectError(error.InvalidDimensions, media.decodePng(no_memory, zero, .{}, .straight));

    const jpg = try t.allocator.dupe(u8, fixtures.jpeg_gray_9x7.jpeg);
    defer t.allocator.free(jpg);
    const sof = std.mem.find(u8, jpg, &.{ 0xff, 0xc0 }).?;
    @memset(jpg[sof + 5 ..][0..4], 0xff);
    try t.expectError(error.DimensionsExceedLimit, media.decodeJpeg(no_memory, jpg, .{}, .straight));
    @memset(jpg[sof + 5 ..][0..4], 0);
    try t.expectError(error.InvalidDimensions, media.decodeJpeg(no_memory, jpg, .{}, .straight));
    try t.expectError(error.InvalidDimensions, media.decodeJpegScaled(no_memory, jpg, .{}, .straight, .eighth));
    try t.expectError(error.InvalidDimensions, media.decodeJpegScaledInto(jpg, .{}, .straight, .eighth, &.{}));
}

test "each limit admits its own value and refuses one more" {
    const png = &support.checker_png; // 8x8, IHDR, IDAT, IEND
    const jpg = fixtures.jpeg_444_13x9.jpeg;
    const Case = struct { file: []const u8, width: u32, height: u32 };
    for ([_]Case{ .{ .file = png, .width = 8, .height = 8 }, .{ .file = jpg, .width = 13, .height = 9 } }) |case| {
        const exact: Limits = .{
            .max_width = case.width,
            .max_height = case.height,
            .max_pixels = @as(u64, case.width) * case.height,
            .max_compressed_bytes = case.file.len,
        };
        var surf = try media.decodeImage(t.allocator, case.file, exact);
        surf.deinit(t.allocator);

        var less = exact;
        less.max_width -= 1;
        try t.expectError(error.DimensionsExceedLimit, media.decodeImage(t.failing_allocator, case.file, less));
        less = exact;
        less.max_height -= 1;
        try t.expectError(error.DimensionsExceedLimit, media.decodeImage(t.failing_allocator, case.file, less));
        less = exact;
        less.max_pixels -= 1;
        try t.expectError(error.PixelBudgetExceeded, media.decodeImage(t.failing_allocator, case.file, less));
        less = exact;
        less.max_compressed_bytes -= 1;
        try t.expectError(error.InputTooLarge, media.decodeImage(t.failing_allocator, case.file, less));
    }

    var surf = try media.decodePng(t.allocator, png, .{ .max_chunks = 3 }, .straight);
    surf.deinit(t.allocator);
    try t.expectError(error.TooManyChunks, media.decodePng(t.failing_allocator, png, .{ .max_chunks = 2 }, .straight));

    // Count the marker segments up to and including the start of scan.
    var markers: usize = 0;
    var pos: usize = 2;
    while (true) {
        const marker = jpg[pos + 1];
        markers += 1;
        if (marker == 0xda) break;
        pos += 2 + @as(usize, std.mem.readInt(u16, jpg[pos + 2 ..][0..2], .big));
    }
    var decoded = try media.decodeJpeg(t.allocator, jpg, .{ .max_chunks = markers }, .straight);
    decoded.deinit(t.allocator);
    try t.expectError(error.TooManyMarkers, media.decodeJpeg(t.failing_allocator, jpg, .{ .max_chunks = markers - 1 }, .straight));
}

test "caller buffers of the exact sizes decode and one byte less is refused" {
    const png = &support.checker_png;
    const info = try media.png.inspect(png, .{});
    try t.expectEqual(info.raw_len + 1, info.scratch_raw_len);
    var rgba: [8 * 8 * 4]u8 = undefined;
    var idat: [28]u8 = undefined;
    var raw: [8 * 33 + 1]u8 = undefined;
    try t.expectEqual(rgba.len, info.rgba_len);
    try t.expectEqual(idat.len, info.idat_len);
    try t.expectEqual(raw.len, info.scratch_raw_len);

    const surf = try media.decodePngInto(png, .{}, .straight, &rgba, &idat, &raw);
    try support.expectPixelHash(surf.pixels, support.checker_hash);
    try t.expectError(error.OutputBufferTooSmall, media.decodePngInto(png, .{}, .straight, rgba[1..], &idat, &raw));
    try t.expectError(error.ScratchBufferTooSmall, media.decodePngInto(png, .{}, .straight, &rgba, idat[1..], &raw));
    try t.expectError(error.ScratchBufferTooSmall, media.decodePngInto(png, .{}, .straight, &rgba, &idat, raw[1..]));

    var out: [13 * 9 * 4]u8 = undefined;
    _ = try media.decodeJpegInto(fixtures.jpeg_444_13x9.jpeg, .{}, .straight, &out);
    try t.expectError(error.OutputBufferTooSmall, media.decodeJpegInto(fixtures.jpeg_444_13x9.jpeg, .{}, .straight, out[1..]));
}

fn decodeOnce(allocator: Allocator, bytes: []const u8) !void {
    var surf = try image.decodeImageWithAlpha(allocator, bytes, .{}, .premultiplied);
    surf.deinit(allocator);
}

fn decodeUriOnce(allocator: Allocator, uri: []const u8) !void {
    var surf = try media.decodeDataUri(allocator, uri, .{});
    surf.deinit(allocator);
}

test "every failed allocation is reported and frees what came before it" {
    const png = try smallPng(t.allocator);
    defer t.allocator.free(png);
    const jpg = fixtures.jpeg_420_17x13.jpeg;
    try t.checkAllAllocationFailures(t.allocator, decodeOnce, .{@as([]const u8, png)});
    try t.checkAllAllocationFailures(t.allocator, decodeOnce, .{jpg});

    for ([_]struct { []const u8, []const u8 }{ .{ "image/png", png }, .{ "image/jpeg", jpg } }) |case| {
        const b64 = try t.allocator.alloc(u8, std.base64.standard.Encoder.calcSize(case[1].len));
        defer t.allocator.free(b64);
        const uri = try std.fmt.allocPrint(t.allocator, "data:{s};base64,{s}", .{ case[0], std.base64.standard.Encoder.encode(b64, case[1]) });
        defer t.allocator.free(uri);
        try t.checkAllAllocationFailures(t.allocator, decodeUriOnce, .{@as([]const u8, uri)});
    }
}

/// The compressed checkerboard's buffer lengths for `decodePngInto`.
const png_rgba_len = 8 * 8 * 4;
const png_idat_len = 28;
const png_raw_len = 8 * 33 + 1;

test "decodePngInto refuses any two buffers that overlap" {
    const file_len = support.checker_png.len;
    var memory: [2048]u8 = @splat(0x5a);
    @memcpy(memory[0..file_len], &support.checker_png);
    const before = memory;

    // Where each range starts when nothing overlaps.
    const lens = [4]usize{ file_len, png_rgba_len, png_idat_len, png_raw_len };
    const apart = [4]usize{ 0, 200, 600, 700 };
    // Move one of the three output ranges onto the last and the first byte of
    // each other range.
    for (1..4) |moved| {
        for (0..4) |still| {
            if (moved == still) continue;
            for ([_]usize{ apart[still] + lens[still] - 1, (apart[still] + 1) -| lens[moved] }) |at| {
                var starts = apart;
                starts[moved] = at;
                // Keep the input where it is; it starts the memory.
                const result = media.decodePngInto(
                    memory[0..file_len],
                    .{},
                    .straight,
                    memory[starts[1]..][0..png_rgba_len],
                    memory[starts[2]..][0..png_idat_len],
                    memory[starts[3]..][0..png_raw_len],
                );
                try t.expectError(error.BuffersOverlap, result);
                try t.expectEqualSlices(u8, &before, &memory);
            }
        }
    }

    // Ranges that only touch decode, and so do buffers whose unused tails
    // reach into other ranges.
    const rgba = file_len;
    const idat = rgba + png_rgba_len;
    const raw = idat + png_idat_len;
    const surf = try media.decodePngInto(memory[0..file_len], .{}, .straight, memory[rgba..idat], memory[idat..raw], memory[raw..][0..png_raw_len]);
    try support.expectPixelHash(surf.pixels, support.checker_hash);
    const tails = try media.decodePngInto(memory[0..file_len], .{}, .straight, memory[rgba..], memory[idat..], memory[raw..]);
    try support.expectPixelHash(tails.pixels, support.checker_hash);
}

test "decodeJpegInto refuses an output that overlaps the input" {
    const jpg = fixtures.jpeg_444_13x9.jpeg;
    const rgba_len = 13 * 9 * 4;
    var memory: [4096]u8 = @splat(0x5a);
    const at = 600;
    @memcpy(memory[at..][0..jpg.len], jpg);
    const before = memory;
    const input = memory[at..][0..jpg.len];

    for ([_]usize{ at, at + 1, at + jpg.len - 1, at - rgba_len + 1 }) |out| {
        try t.expectError(error.BuffersOverlap, media.decodeJpegInto(input, .{}, .straight, memory[out..]));
        try t.expectEqualSlices(u8, &before, &memory);
    }
    // Ending where the input starts, or starting where it ends, is fine, and so
    // is an unused tail that reaches the input.
    var want = try media.decodeJpeg(t.allocator, jpg, .{}, .straight);
    defer want.deinit(t.allocator);
    const below = try media.decodeJpegInto(input, .{}, .straight, memory[at - rgba_len ..]);
    try t.expectEqualSlices(u8, want.pixels, below.pixels);
    const above = try media.decodeJpegInto(input, .{}, .straight, memory[at + jpg.len ..]);
    try t.expectEqualSlices(u8, want.pixels, above.pixels);
}

test "every byte value in a sampled JPEG never panics or leaks" {
    const one: support.Sampling = .{ .h = 1, .v = 1 };
    const file = try support.sampledJpeg(t.allocator, 33, 17, .{ .{ .h = 4, .v = 2 }, one, one });
    defer t.allocator.free(file);
    const work = try t.allocator.dupe(u8, file);
    defer t.allocator.free(work);
    // The frame and scan headers, where the sizes of everything come from.
    const sof = std.mem.find(u8, file, &.{ 0xff, 0xc0 }).?;
    for (sof..sof + 19) |i| {
        for (0..256) |value| {
            work[i] = @intCast(value);
            drain(work);
        }
        work[i] = file[i];
    }
    // All three sampling bytes at once.
    var prng: std.Random.DefaultPrng = .init(0x5a3b);
    const random = prng.random();
    for (0..4000) |_| {
        for (0..3) |c| work[sof + 11 + c * 3] = @as(u8, random.intRangeAtMost(u8, 1, 4)) << 4 | random.intRangeAtMost(u8, 1, 4);
        drain(work);
    }
    @memcpy(work, file);
    for (0..4000) |_| {
        @memcpy(work, file);
        for (0..random.intRangeAtMost(usize, 1, 8)) |_| {
            work[random.uintLessThan(usize, work.len)] = random.int(u8);
        }
        drain(work);
    }
}
