//! The JPEG decoder.

const std = @import("std");
const media = @import("root.zig");
const support = @import("test_support.zig");
const fixtures = @import("jpeg_fixtures.zig");

const t = std.testing;

/// Grayscale, with zero DC difference and EOB in every block.
fn flatJpeg(allocator: std.mem.Allocator, width: u16, height: u16) ![]u8 {
    const blocks_x = (@as(usize, width) + 7) / 8;
    const blocks_y = (@as(usize, height) + 7) / 8;
    const blocks = try allocator.alloc(support.JpegBlock, blocks_x * blocks_y);
    defer allocator.free(blocks);
    @memset(blocks, .{});
    return support.buildJpeg(allocator, .{
        .width = width,
        .height = height,
        .components = &.{.{ .id = 1 }},
        .blocks = blocks,
    });
}

fn expectFlatSurface(surface: @import("surface.zig").RgbaSurface, width: u32, height: u32) !void {
    surface.assertInvariants();
    try t.expectEqual(width, surface.width);
    try t.expectEqual(height, surface.height);
    try t.expectEqual(@as(usize, width) * height * 4, surface.pixels.len);
    for ([_]u32{ 0, 7, 8, width / 2, width - 1 }) |x| {
        for ([_]u32{ 0, 7, 8, height / 2, height - 1 }) |y| {
            try t.expectEqual([4]u8{ 128, 128, 128, 255 }, surface.pixelAt(x, y));
        }
    }
}

test "jpeg default limits probe and decode a 6000x4000 photo at full size and one eighth" {
    const file = try flatJpeg(t.allocator, 6000, 4000);
    defer t.allocator.free(file);
    const header = try media.probeHeader(file);
    try t.expectEqual(media.Format.jpeg, header.format);
    try t.expectEqual(@as(u32, 6000), header.width);
    try t.expectEqual(@as(u32, 4000), header.height);

    // Release the 96 MB full surface before allocating the reduced surface.
    {
        var full = try media.decodeJpeg(t.allocator, file, .{}, .straight);
        defer full.deinit(t.allocator);
        try expectFlatSurface(full, 6000, 4000);
    }
    var reduced = try media.decodeJpegScaled(t.allocator, file, .{}, .straight, .eighth);
    defer reduced.deinit(t.allocator);
    try expectFlatSurface(reduced, 750, 500);
    // Exercise the caller-owned path without retaining a second output buffer.
    @memset(reduced.pixels, 0);
    const placed = try media.decodeJpegScaledInto(file, .{}, .straight, .eighth, reduced.pixels);
    try expectFlatSurface(placed, 750, 500);
}

test "jpeg default limits probe and decode a 1200x20000 tall infographic" {
    const file = try flatJpeg(t.allocator, 1200, 20000);
    defer t.allocator.free(file);
    const header = try media.probeHeader(file);
    try t.expectEqual(media.Format.jpeg, header.format);
    try t.expectEqual(@as(u32, 1200), header.width);
    try t.expectEqual(@as(u32, 20000), header.height);
    var full = try media.decodeJpeg(t.allocator, file, .{}, .straight);
    defer full.deinit(t.allocator);
    try expectFlatSurface(full, 1200, 20000);
}

pub fn expectRgbaClose(actual: []const u8, expected: []const u8, max_diff: u8) !void {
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
    const Case = struct { fx: fixtures.Fixture, tol: u8 };
    const cases = [_]Case{
        .{ .fx = fixtures.jpeg_444_13x9, .tol = 3 },
        .{ .fx = fixtures.jpeg_422_16x8, .tol = 12 },
        .{ .fx = fixtures.jpeg_420_17x13, .tol = 16 },
        .{ .fx = fixtures.jpeg_gray_9x7, .tol = 3 },
        .{ .fx = fixtures.jpeg_dri_16x16, .tol = 3 },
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
    const fx = fixtures.jpeg_420_17x13;
    var out_buf: [17 * 13 * 4]u8 = undefined;
    const surf = try media.decodeJpegInto(fx.jpeg, .{}, .straight, &out_buf);
    surf.assertInvariants();
    try t.expectEqual(fx.width, surf.width);
    try t.expectEqual(fx.height, surf.height);
    try expectRgbaClose(surf.pixels, fx.ref_rgba, 16);

    var tiny_buf: [16]u8 = undefined;
    try t.expectError(error.OutputBufferTooSmall, media.decodeJpegInto(fx.jpeg, .{}, .straight, &tiny_buf));
}

test "jpeg full IDCT rounds after each of the two passes" {
    const blocks = [_]support.JpegBlock{ .{ .dc = -4 }, .{ .dc = -12 }, .{ .dc = 20 }, .{ .dc = 44 } };
    const file = try support.buildJpeg(t.allocator, .{
        .width = 32,
        .height = 8,
        .components = &.{.{ .id = 1 }},
        .blocks = &blocks,
    });
    defer t.allocator.free(file);
    var full = try media.decodeJpeg(t.allocator, file, .{}, .straight);
    defer full.deinit(t.allocator);
    for (blocks, [_]u8{ 127, 126, 130, 133 }, 0..) |block, want, i| {
        var coefficients: [64]i32 = @splat(0);
        coefficients[0] = block.dc;
        var samples: [64]u8 = undefined;
        @import("jpeg.zig").idct8x8(&coefficients, &samples);
        for (samples) |sample| try t.expectEqual(want, sample);
        try t.expectEqual(want, full.pixelAt(@intCast(i * 8), 0)[0]);
    }
}

const reduced_scales = [_]media.JpegScale{ .half, .quarter, .eighth };
const divisors = [_]u32{ 2, 4, 8 };

test "jpeg scaled output rounds up partial MCUs and fits exactly in its buffer" {
    const cases = [_]fixtures.Fixture{
        fixtures.jpeg_444_13x9,
        fixtures.jpeg_422_16x8,
        fixtures.jpeg_420_17x13,
        fixtures.jpeg_gray_9x7,
        fixtures.jpeg_dri_16x16,
    };
    for (cases) |fx| {
        for (reduced_scales, divisors) |scale, d| {
            var got = try media.decodeJpegScaled(t.allocator, fx.jpeg, .{}, .premultiplied, scale);
            defer got.deinit(t.allocator);
            try t.expectEqual((fx.width + d - 1) / d, got.width);
            try t.expectEqual((fx.height + d - 1) / d, got.height);
            try t.expectEqual(media.AlphaMode.premultiplied, got.alpha_mode);
            try t.expectEqual(got.byteLen(), got.pixels.len);

            var buf: [9 * 8 * 4 + 2]u8 = @splat(0xa5);
            const len = got.pixels.len;
            try t.expectError(error.OutputBufferTooSmall, media.decodeJpegScaledInto(fx.jpeg, .{}, .straight, scale, buf[1..len]));
            for (buf) |byte| try t.expectEqual(0xa5, byte);
            const placed = try media.decodeJpegScaledInto(fx.jpeg, .{}, .straight, scale, buf[1..]);
            try t.expectEqualSlices(u8, got.pixels, placed.pixels);
            try t.expectEqual(0xa5, buf[0]);
            for (buf[1 + len ..]) |byte| try t.expectEqual(0xa5, byte);
        }
    }
}

test "jpeg scaled IDCT matches box averages of full resolution luma and chroma" {
    // Unit quantization and moderate amplitudes keep RGB in range. Include
    // horizontal and vertical variation and a high frequency (u = 5).
    const ac = [_]support.JpegAc{
        .{ .rs = 0x07, .value = 96 },
        .{ .rs = 0x06, .value = -55 },
        .{ .rs = 0x35, .value = 28 },
        .{ .rs = 0x86, .value = -52 },
        .{ .rs = 0 },
    };
    const file = try support.buildJpeg(t.allocator, .{
        .width = 16,
        .height = 16,
        .components = &.{ .{ .id = 1, .sampling = 0x22 }, .{ .id = 2 }, .{ .id = 3 } },
        .blocks = &.{
            .{ .dc = -128, .ac = &ac },
            .{ .dc = -64, .ac = &ac },
            .{ .dc = 64, .ac = &ac },
            .{ .dc = 128, .ac = &ac },
            .{ .ac = &ac },
            .{ .ac = &ac },
        },
    });
    defer t.allocator.free(file);
    var full = try media.decodeJpeg(t.allocator, file, .{}, .straight);
    defer full.deinit(t.allocator);
    for (reduced_scales, divisors) |scale, d| {
        var got = try media.decodeJpegScaled(t.allocator, file, .{}, .straight, scale);
        defer got.deinit(t.allocator);
        var squared_error: usize = 0;
        for (0..got.height) |y| {
            for (0..got.width) |x| {
                var sums: [3]u32 = @splat(0);
                for (0..d) |dy| {
                    for (0..d) |dx| {
                        const p = full.pixelAt(@intCast(x * d + dx), @intCast(y * d + dy));
                        for (&sums, p[0..3]) |*sum, c| sum.* += c;
                    }
                }
                const pixel = got.pixelAt(@intCast(x), @intCast(y));
                try t.expectEqual(255, pixel[3]);
                for (sums, pixel[0..3]) |sum, c| {
                    const mean: i32 = @intCast((sum + d * d / 2) / (d * d));
                    const diff = @abs(mean - c);
                    squared_error += diff * diff;
                }
            }
        }
        try t.expect(squared_error <= 2 * 2 * 3 * got.pixelCount());
    }
}

test "jpeg scaling charges the rounded output but still limits both source axes" {
    const file = fixtures.jpeg_420_17x13.jpeg;
    // 17x13 rounds up to 3x2 at one eighth.
    const exact: media.Limits = .{ .max_width = 17, .max_height = 13, .max_pixels = 6 };
    try t.expect(media.canScaleJpeg(file, exact));
    try t.expectError(error.PixelBudgetExceeded, media.decodeJpeg(t.failing_allocator, file, exact, .straight));
    var reduced = try media.decodeJpegScaled(t.allocator, file, exact, .straight, .eighth);
    defer reduced.deinit(t.allocator);
    var out: [3 * 2 * 4]u8 = undefined;
    const placed = try media.decodeJpegScaledInto(file, exact, .straight, .eighth, &out);
    try t.expectEqualSlices(u8, reduced.pixels, placed.pixels);

    @memset(&out, 0xa5);
    for ([_]media.Limits{ .{ .max_width = 16 }, .{ .max_height = 12 } }) |limits| {
        try t.expect(!media.canScaleJpeg(file, limits));
        try t.expectError(error.DimensionsExceedLimit, media.decodeJpegScaled(t.failing_allocator, file, limits, .straight, .eighth));
        try t.expectError(error.DimensionsExceedLimit, media.decodeJpegScaledInto(file, limits, .straight, .eighth, &out));
    }
    const short: media.Limits = .{ .max_pixels = 5 };
    try t.expectError(error.PixelBudgetExceeded, media.decodeJpegScaled(t.failing_allocator, file, short, .straight, .eighth));
    try t.expectError(error.PixelBudgetExceeded, media.decodeJpegScaledInto(file, short, .straight, .eighth, &out));
    for (out) |byte| try t.expectEqual(0xa5, byte);
}

test "jpeg above the default pixel budget can decode at a quarter size" {
    const file = try flatJpeg(t.allocator, 8193, 8192);
    defer t.allocator.free(file);
    try t.expectError(error.PixelBudgetExceeded, media.decodeJpeg(t.failing_allocator, file, .{}, .straight));
    try t.expect(media.canScaleJpeg(file, .{}));
    var reduced = try media.decodeJpegScaled(t.allocator, file, .{}, .straight, .quarter);
    defer reduced.deinit(t.allocator);
    try expectFlatSurface(reduced, 2049, 2048);
}

test "jpeg scaling rejects overlap and charges full size for non-baseline frames" {
    const file = try t.allocator.dupe(u8, fixtures.jpeg_420_17x13.jpeg);
    defer t.allocator.free(file);
    try t.expectError(error.BuffersOverlap, media.decodeJpegScaledInto(file, .{}, .straight, .eighth, file));
    file[std.mem.find(u8, file, "\xff\xc0").? + 1] = 0xc1; // SOF1, extended sequential.
    for ([_][]const u8{ file, @import("jpeg_progressive_fixtures.zig").pairs[0].progressive }) |bytes| {
        var full = try media.decodeJpeg(t.allocator, bytes, .{}, .straight);
        defer full.deinit(t.allocator);
        const short: media.Limits = .{ .max_pixels = full.pixelCount() - 1 };
        try t.expectError(error.PixelBudgetExceeded, media.decodeJpegScaled(t.failing_allocator, bytes, short, .straight, .eighth));
        var got = try media.decodeJpegScaled(t.allocator, bytes, .{}, .straight, .eighth);
        defer got.deinit(t.allocator);
        try t.expectEqual(full.width, got.width);
        try t.expectEqual(full.height, got.height);
        try t.expectEqualSlices(u8, full.pixels, got.pixels);
    }
}

test "jpeg rejects invalid tables, limits, corrupt restart markers, and marker floods" {
    // Dimension and pixel limits enforced.
    try t.expectError(error.DimensionsExceedLimit, media.decodeJpeg(t.allocator, fixtures.jpeg_420_17x13.jpeg, .{ .max_width = 16 }, .straight));
    try t.expectError(error.PixelBudgetExceeded, media.decodeJpeg(t.allocator, fixtures.jpeg_420_17x13.jpeg, .{ .max_pixels = 100 }, .straight));
    try t.expectError(error.InputTooLarge, media.decodeJpeg(t.allocator, fixtures.jpeg_420_17x13.jpeg, .{ .max_compressed_bytes = 100 }, .straight));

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
    const dri_copy = try t.allocator.dupe(u8, fixtures.jpeg_dri_16x16.jpeg);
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
    for (reduced_scales) |scale| try t.expectError(error.InvalidRestartMarker, media.decodeJpegScaled(t.allocator, dri_copy, .{}, .straight, scale));
}

test "jpeg truncation sweep and deterministic mutation fuzz never panic or leak" {
    const targets = [_][]const u8{
        fixtures.jpeg_420_17x13.jpeg,
        fixtures.jpeg_dri_16x16.jpeg,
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
    const work = try t.allocator.dupe(u8, fixtures.jpeg_444_13x9.jpeg);
    defer t.allocator.free(work);

    for (0..256) |_| {
        @memcpy(work, fixtures.jpeg_444_13x9.jpeg);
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

test "jpeg one component ignores its sampling factors" {
    const fx = fixtures.jpeg_gray_9x7;
    var want = try media.decodeJpeg(t.allocator, fx.jpeg, .{}, .straight);
    defer want.deinit(t.allocator);

    const file = try t.allocator.dupe(u8, fx.jpeg);
    defer t.allocator.free(file);
    // SOF0: marker, length, precision, height, width, count, id, sampling.
    const sof = std.mem.find(u8, file, &.{ 0xff, 0xc0 }).?;
    try t.expectEqual(1, file[sof + 9]);
    try t.expectEqual(0x11, file[sof + 11]);

    for ([_]u8{ 0x12, 0x21, 0x22, 0x13, 0x31, 0x33, 0x14, 0x41, 0x44 }) |sampling| {
        file[sof + 11] = sampling;
        var got = try media.decodeJpeg(t.allocator, file, .{}, .straight);
        defer got.deinit(t.allocator);
        try t.expectEqualSlices(u8, want.pixels, got.pixels);
    }
    // Factors outside 1 to 4 are refused.
    for ([_]u8{ 0x00, 0x01, 0x10, 0x15, 0x51, 0xff }) |sampling| {
        file[sof + 11] = sampling;
        try t.expectError(error.UnsupportedFormat, media.decodeJpeg(t.allocator, file, .{}, .straight));
    }
}

test "jpeg decoded pixels of every fixture match their hashes" {
    const cases = [_]struct { jpeg: []const u8, hash: *const [64]u8 }{
        .{ .jpeg = fixtures.jpeg_444_13x9.jpeg, .hash = "1755a344d7e0aca812b09559aadba3ee8e77c83b9ee360c779768fdffc5bb83c" },
        .{ .jpeg = fixtures.jpeg_422_16x8.jpeg, .hash = "2ba71b962171d7acc6f21ea0fd5c0b5b5070914746aa55eed408b758289656fa" },
        .{ .jpeg = fixtures.jpeg_420_17x13.jpeg, .hash = "466797bf53a69ab2bda150b8630d1e7fb5f41c5ec99198ebd666729761f9a1eb" },
        .{ .jpeg = fixtures.jpeg_gray_9x7.jpeg, .hash = "a6a4e61275258e904c13d2a6beba158ddfe94f227f2f65f509b97671b4837d5a" },
        .{ .jpeg = fixtures.jpeg_dri_16x16.jpeg, .hash = "c31e8370a2264b91278a204e0dcf45469889eea68a8f2d74eaa4120133b04f51" },
    };
    for (cases) |case| {
        var surf = try media.decodeJpeg(t.allocator, case.jpeg, .{}, .straight);
        defer surf.deinit(t.allocator);
        try support.expectPixelHash(surf.pixels, case.hash);
    }
}

const Sampling = support.Sampling;

/// Decodes a `sampledJpeg` and checks every pixel against the block that covers
/// it: sample `x / (max_h / h)` of its component, and likewise down.
fn expectLayout(width: u16, height: u16, layout: [3]Sampling) !void {
    const file = try support.sampledJpeg(t.allocator, width, height, layout);
    defer t.allocator.free(file);
    var surf = try media.decodeJpeg(t.allocator, file, .{}, .straight);
    defer surf.deinit(t.allocator);

    var max_h: usize = 1;
    var max_v: usize = 1;
    for (layout) |s| {
        max_h = @max(max_h, s.h);
        max_v = @max(max_v, s.v);
    }
    for (0..height) |y| {
        for (0..width) |x| {
            var want: [4]u8 = .{ 0, 0, 0, 255 };
            for (layout, 0..) |s, ci| {
                want[ci] = support.blockSample(ci, x / (max_h / s.h) / 8, y / (max_v / s.v) / 8);
            }
            try t.expectEqual(want, surf.pixelAt(@intCast(x), @intCast(y)));
        }
    }
    // Each block is constant. Every aligned box has exactly the same
    // value as its first pixel, including boxes at the two partial edges.
    const scalable = for (layout) |s| {
        if (max_h / s.h > 2 or max_v / s.v > 2) break false;
    } else true;
    try t.expectEqual(scalable, media.canScaleJpeg(file, .{}));
    for (reduced_scales, divisors) |scale, divisor| {
        var got = try media.decodeJpegScaled(t.allocator, file, .{}, .straight, scale);
        defer got.deinit(t.allocator);
        const step = if (scalable) divisor else 1;
        try t.expectEqual((width + step - 1) / step, got.width);
        try t.expectEqual((height + step - 1) / step, got.height);
        for (0..got.height) |y| {
            for (0..got.width) |x| {
                try t.expectEqual(surf.pixelAt(@intCast(x * step), @intCast(y * step)), got.pixelAt(@intCast(x), @intCast(y)));
            }
        }
    }
}

test "jpeg decodes sampling factors up to four" {
    const one: Sampling = .{ .h = 1, .v = 1 };
    const layouts = [_][3]Sampling{
        .{ .{ .h = 4, .v = 1 }, one, one }, // 4:1:1
        .{ .{ .h = 1, .v = 4 }, one, one },
        .{ .{ .h = 4, .v = 2 }, one, one }, // 4:1:0, ten blocks
        .{ .{ .h = 2, .v = 4 }, one, one },
        .{ .{ .h = 3, .v = 1 }, one, one },
        .{ .{ .h = 1, .v = 3 }, one, one },
        .{ .{ .h = 4, .v = 1 }, .{ .h = 2, .v = 1 }, .{ .h = 2, .v = 1 } },
        .{ .{ .h = 2, .v = 2 }, .{ .h = 2, .v = 1 }, .{ .h = 1, .v = 2 } },
        // The largest component need not be the first.
        .{ one, .{ .h = 4, .v = 2 }, one },
        .{ one, .{ .h = 4, .v = 1 }, .{ .h = 4, .v = 1 } },
        .{ one, one, .{ .h = 2, .v = 4 } },
    };
    for (layouts) |layout| {
        // Sizes that end inside an MCU and inside a block.
        try expectLayout(67, 41, layout);
        try expectLayout(1, 1, layout);
    }
}

fn expectRefused(want: anyerror, layout: [3]Sampling) !void {
    const file = try support.sampledJpeg(t.allocator, 16, 16, layout);
    defer t.allocator.free(file);
    try t.expectError(want, media.decodeJpeg(t.failing_allocator, file, .{}, .straight));
    var out: [16 * 16 * 4]u8 = @splat(0xa5);
    try t.expectError(want, media.decodeJpegInto(file, .{}, .straight, &out));
    for (out) |byte| try t.expectEqual(0xa5, byte);
}

test "jpeg refuses an interleaved MCU of more than ten blocks" {
    const one: Sampling = .{ .h = 1, .v = 1 };
    try expectRefused(error.UnsupportedFormat, .{ .{ .h = 3, .v = 3 }, one, one });
    try expectRefused(error.UnsupportedFormat, .{ .{ .h = 4, .v = 4 }, one, one });
    try expectRefused(error.UnsupportedFormat, .{ .{ .h = 4, .v = 2 }, .{ .h = 2, .v = 1 }, one });
    const two: Sampling = .{ .h = 2, .v = 2 };
    try expectRefused(error.UnsupportedFormat, .{ two, two, two });
}

test "jpeg refuses sampling factors that do not divide the largest" {
    const one: Sampling = .{ .h = 1, .v = 1 };
    try expectRefused(error.UnsupportedSampling, .{ .{ .h = 3, .v = 1 }, .{ .h = 2, .v = 1 }, one });
    try expectRefused(error.UnsupportedSampling, .{ .{ .h = 4, .v = 1 }, .{ .h = 3, .v = 1 }, one });
    try expectRefused(error.UnsupportedSampling, .{ one, .{ .h = 1, .v = 3 }, .{ .h = 1, .v = 2 } });
    try expectRefused(error.UnsupportedSampling, .{ .{ .h = 2, .v = 1 }, .{ .h = 3, .v = 1 }, one });
}

test "jpeg one component with large factors keeps its blocks in rows" {
    var blocks: [9]support.JpegBlock = undefined;
    for (&blocks, 0..) |*block, i| block.* = .flat(support.blockSample(0, i % 3, i / 3));
    for ([_]u8{ 0x11, 0x41, 0x44 }) |sampling| {
        const file = try support.buildJpeg(t.allocator, .{
            .width = 20,
            .height = 18,
            .components = &.{.{ .id = 1, .sampling = sampling }},
            .blocks = &blocks,
        });
        defer t.allocator.free(file);
        var surf = try media.decodeJpeg(t.allocator, file, .{}, .straight);
        defer surf.deinit(t.allocator);
        for (0..18) |y| {
            for (0..20) |x| {
                const v = support.blockSample(0, x / 8, y / 8);
                try t.expectEqual([4]u8{ v, v, v, 255 }, surf.pixelAt(@intCast(x), @intCast(y)));
            }
        }
    }
}

test "jpeg ZRL may end a block exactly at its last coefficient" {
    // Two runs of 16 zeros, then 14 zeros and a coefficient at index 47. The
    // next symbol starts at 48, so one ZRL reaches 64.
    const zrl: support.JpegAc = .{ .rs = 0xf0 };
    const to_47 = [_]support.JpegAc{ zrl, zrl, .{ .rs = 0xe6, .value = 40 } };
    const with_zrl = to_47 ++ [_]support.JpegAc{zrl};
    const with_eob = to_47 ++ support.end_of_block;
    var files: [2][]u8 = undefined;
    for (&files, [_][]const support.JpegAc{ &with_zrl, &with_eob }) |*file, ac| {
        file.* = try support.buildJpeg(t.allocator, .{
            .width = 16,
            .height = 8,
            .components = &.{.{ .id = 1 }},
            // A second block shows that the reader stopped in the right place.
            .blocks = &.{ .{ .dc = 80, .ac = ac }, .flat(33) },
        });
    }
    defer for (files) |file| t.allocator.free(file);

    var got = try media.decodeJpeg(t.allocator, files[0], .{}, .straight);
    defer got.deinit(t.allocator);
    var want = try media.decodeJpeg(t.allocator, files[1], .{}, .straight);
    defer want.deinit(t.allocator);
    try t.expectEqualSlices(u8, want.pixels, got.pixels);
    try t.expectEqual([4]u8{ 33, 33, 33, 255 }, got.pixelAt(15, 7));
}

test "jpeg rejects a ZRL that passes the end of a block" {
    const zrl: support.JpegAc = .{ .rs = 0xf0 };
    // The coefficient is at index 48, so a ZRL would reach 65.
    const ac = [_]support.JpegAc{ zrl, zrl, .{ .rs = 0xf6, .value = 40 }, zrl };
    const file = try support.buildJpeg(t.allocator, .{
        .width = 8,
        .height = 8,
        .components = &.{.{ .id = 1 }},
        .blocks = &.{.{ .ac = &ac }},
    });
    defer t.allocator.free(file);
    try t.expectError(error.InvalidEntropyData, media.decodeJpeg(t.allocator, file, .{}, .straight));
}

const jfif_payload = "JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00";

fn adobePayload(comptime transform: u8) []const u8 {
    return "Adobe\x00\x64\x00\x00\x00\x00" ++ [_]u8{transform};
}

/// One flat 4:4:4 block of samples 100, 90 and 200.
fn expectColor(want: [3]u8, ids: *const [3]u8, segments: []const support.JpegSegment) !void {
    const file = try support.buildJpeg(t.allocator, .{
        .width = 8,
        .height = 8,
        .components = &.{ .{ .id = ids[0] }, .{ .id = ids[1] }, .{ .id = ids[2] } },
        .segments = segments,
        .blocks = &.{ .flat(100), .flat(90), .flat(200) },
    });
    defer t.allocator.free(file);
    var surf = try media.decodeJpeg(t.allocator, file, .{}, .straight);
    defer surf.deinit(t.allocator);
    for (0..64) |i| {
        try t.expectEqualSlices(u8, &.{ want[0], want[1], want[2], 255 }, surf.pixels[i * 4 ..][0..4]);
    }
}

const as_rgb = [3]u8{ 100, 90, 200 };
const as_ycbcr = [3]u8{ 201, 62, 33 };

test "jpeg reads three components as RGB when an Adobe marker says so" {
    const rgb_marker: support.JpegSegment = .{ .marker = 0xee, .payload = adobePayload(0) };
    try expectColor(as_rgb, "\x01\x02\x03", &.{rgb_marker});
    try expectColor(as_rgb, "RGB", &.{rgb_marker});
    for ([_][]const u8{ adobePayload(1), adobePayload(2) }) |payload| {
        try expectColor(as_ycbcr, "\x01\x02\x03", &.{.{ .marker = 0xee, .payload = payload }});
        // The marker outranks the component ids.
        try expectColor(as_ycbcr, "RGB", &.{.{ .marker = 0xee, .payload = payload }});
    }
    // Too short, another name and another marker are all ignored.
    for ([_]support.JpegSegment{
        .{ .marker = 0xee, .payload = adobePayload(0)[0..11] },
        .{ .marker = 0xee, .payload = "Adode\x00\x64\x00\x00\x00\x00\x00" },
        .{ .marker = 0xed, .payload = adobePayload(0) },
    }) |segment| {
        try expectColor(as_ycbcr, "\x01\x02\x03", &.{segment});
    }
}

test "jpeg reads component ids R, G and B as RGB without a JFIF marker" {
    try expectColor(as_ycbcr, "\x01\x02\x03", &.{});
    try expectColor(as_rgb, "RGB", &.{});
    try expectColor(as_ycbcr, "BGR", &.{});
    try expectColor(as_ycbcr, "\x00\x01\x02", &.{});

    // A JFIF marker means YCbCr, whatever else the file says.
    const jfif: support.JpegSegment = .{ .marker = 0xe0, .payload = jfif_payload };
    const rgb_marker: support.JpegSegment = .{ .marker = 0xee, .payload = adobePayload(0) };
    try expectColor(as_ycbcr, "RGB", &.{jfif});
    try expectColor(as_ycbcr, "\x01\x02\x03", &.{ jfif, rgb_marker });
    try expectColor(as_ycbcr, "\x01\x02\x03", &.{ rgb_marker, jfif });
    // A short or different APP0 is not one.
    try expectColor(as_rgb, "RGB", &.{.{ .marker = 0xe0, .payload = jfif_payload[0..13] }});
    try expectColor(as_rgb, "RGB", &.{.{ .marker = 0xe0, .payload = "JFXX\x00\x10\x00\x00\x00\x00\x00\x00\x00\x00" }});
}

test "jpeg with components in separate scans needs memory" {
    for ([_]u8{ 1, 2 }) |scan_components| {
        const file = try support.buildJpeg(t.allocator, .{
            .width = 8,
            .height = 8,
            .components = &.{ .{ .id = 1 }, .{ .id = 2 }, .{ .id = 3 } },
            .scan_components = scan_components,
            .blocks = &.{ .flat(100), .flat(90), .flat(200) },
        });
        defer t.allocator.free(file);
        try t.expectError(error.OutOfMemory, media.decodeJpeg(t.failing_allocator, file, .{}, .straight));
        var out: [8 * 8 * 4]u8 = @splat(0xa5);
        try t.expectError(error.UnsupportedFormat, media.decodeJpegInto(file, .{}, .straight, &out));
        for (out) |byte| try t.expectEqual(0xa5, byte);
    }
}
test "jpeg refuses hierarchical files before writing a pixel" {
    // DHP looks like a frame header and has the size of the whole picture; EXP says how to enlarge.
    const dhp: support.JpegSegment = .{ .marker = 0xde, .payload = &.{ 8, 0, 16, 0, 16, 1, 1, 0x11, 0 } };
    const exp: support.JpegSegment = .{ .marker = 0xdf, .payload = &.{0x11} };
    for ([_][]const support.JpegSegment{ &.{dhp}, &.{exp}, &.{ dhp, exp } }) |segments| {
        const file = try support.buildJpeg(t.allocator, .{
            .width = 8,
            .height = 8,
            .components = &.{.{ .id = 1 }},
            .segments = segments,
            .blocks = &.{.flat(100)},
        });
        defer t.allocator.free(file);
        try t.expectError(error.UnsupportedFormat, media.decodeJpeg(t.failing_allocator, file, .{}, .straight));
        var out: [8 * 8 * 4]u8 = @splat(0xa5);
        try t.expectError(error.UnsupportedFormat, media.decodeJpegInto(file, .{}, .straight, &out));
        for (out) |byte| try t.expectEqual(0xa5, byte);
    }
}

/// What a file with only this Huffman table, for DC and for AC, is refused for.
fn expectTable(want: anyerror, counts: [16]u8) !void {
    errdefer std.debug.print("{any}\n", .{counts});
    var total: usize = 0;
    for (counts) |c| total += c;
    for ([_]u8{ 0x00, 0x10 }) |class| {
        var file: [2 + 4 + 17 + 256 + 2]u8 = @splat(0);
        file[0..4].* = .{ 0xff, 0xd8, 0xff, 0xc4 };
        std.mem.writeInt(u16, file[4..6], @intCast(2 + 17 + total), .big);
        file[6] = class;
        file[7..23].* = counts;
        file[23 + total ..][0..2].* = .{ 0xff, 0xd9 };
        try t.expectError(want, media.decodeJpeg(t.failing_allocator, file[0 .. 25 + total], .{}, .straight));
    }
}

test "jpeg refuses a Huffman table with a code of ones only, and no other" {
    // A table that is read leads on to the end of the file, which has no image.
    const read = error.MissingImageData;
    const refused = error.InvalidHuffmanTable;
    // T.81, tables K.3 to K.6: DC and AC, for luminance and for chrominance.
    try expectTable(read, .{ 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0 });
    try expectTable(read, .{ 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0 });
    try expectTable(read, .{ 0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d });
    try expectTable(read, .{ 0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77 });

    try expectTable(read, @splat(0));
    // For each length, the most codes that fit and one more.
    for (0..16) |last| {
        var counts: [16]u8 = @splat(0);
        for (counts[0 .. last + 1]) |*c| c.* = 1;
        try expectTable(read, counts);
        counts[last] = 2;
        try expectTable(refused, counts);
    }
    try expectTable(read, .{ 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
    try expectTable(refused, .{ 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
    try expectTable(read, .{ 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0 });
    try expectTable(refused, .{ 0, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
    // Ones only may start a longer code.
    try expectTable(read, .{ 0, 0, 0, 0, 0, 0, 0, 255, 1, 0, 0, 0, 0, 0, 0, 0 });
}

test "jpeg reads a code of sixteen bits" {
    const ones: [16]u8 = @splat(1);
    const none: [15]u8 = @splat(0);
    const file = [_]u8{ 0xff, 0xd8, 0xff, 0xdb, 0, 67, 0 } ++ @as([64]u8, @splat(8)) ++
        [_]u8{ 0xff, 0xc0, 0, 11, 8, 0, 8, 0, 8, 1, 1, 0x11, 0 } ++
        // DC: one code of each length, the last one for three more bits.
        [_]u8{ 0xff, 0xc4, 0, 35, 0x00 } ++ ones ++ none ++ [_]u8{3} ++
        // AC: only the end of a block, as 0.
        [_]u8{ 0xff, 0xc4, 0, 20, 0x10, 1 } ++ none ++ [_]u8{0} ++
        [_]u8{ 0xff, 0xda, 0, 8, 1, 1, 0x00, 0, 63, 0 } ++
        // 1111111111111110, then 101 for five, 0, and ones to the end.
        [_]u8{ 0xff, 0x00, 0xfe, 0xaf, 0xff, 0xd9 };
    var surf = try media.decodeJpeg(t.allocator, &file, .{}, .straight);
    defer surf.deinit(t.allocator);
    // Five times eight is an eighth of it more than the middle, 128.
    for (0..64) |i| try t.expectEqualSlices(u8, &.{ 133, 133, 133, 255 }, surf.pixels[i * 4 ..][0..4]);
}
