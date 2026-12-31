const std = @import("std");
const Frame = @import("webp_pixels.zig").Frame;
const testing = std.testing;
const zero: [25][16]i32 = @splat(@splat(0));
const dc_modes: [16]u8 = @splat(0);

test "VP8 all ten subblock modes with known neighbors" {
    var frame = try Frame.init(testing.allocator, 32, 32);
    defer frame.deinit(testing.allocator);
    @memset(frame.storage, 0);
    const offset = 16 * frame.y.stride + 16;
    const top = offset - frame.y.stride;
    frame.y.samples[top - 1] = 10;
    frame.y.samples[top..][0..8].* = .{ 20, 40, 60, 80, 100, 120, 140, 160 };
    for ([_]u8{ 30, 50, 70, 90 }, 0..) |v, i| frame.y.samples[offset + i * frame.y.stride - 1] = v;

    const expected = [_][16]u8{
        @splat(55),
        .{ 40, 60, 80, 100, 60, 80, 100, 120, 80, 100, 120, 140, 100, 120, 140, 160 },
        .{ 23, 40, 60, 80, 23, 40, 60, 80, 23, 40, 60, 80, 23, 40, 60, 80 },
        .{ 30, 30, 30, 30, 50, 50, 50, 50, 70, 70, 70, 70, 85, 85, 85, 85 },
        .{ 40, 60, 80, 100, 60, 80, 100, 120, 80, 100, 120, 140, 100, 120, 140, 155 },
        .{ 18, 23, 40, 60, 30, 18, 23, 40, 50, 30, 18, 23, 70, 50, 30, 18 },
        .{ 15, 30, 50, 70, 18, 23, 40, 60, 30, 15, 30, 50, 50, 18, 23, 40 },
        .{ 30, 50, 70, 90, 40, 60, 80, 100, 50, 70, 90, 120, 60, 80, 100, 140 },
        .{ 20, 18, 23, 40, 40, 30, 20, 18, 60, 50, 40, 30, 80, 70, 60, 50 },
        .{ 40, 50, 60, 70, 60, 70, 80, 85, 80, 85, 90, 90, 90, 90, 90, 90 },
    };
    for (expected, 0..) |pixels, mode| {
        var modes = dc_modes;
        modes[0] = @intCast(mode);
        frame.reconstruct(1, 1, 4, &modes, 0, &zero);
        for (0..4) |j| {
            try testing.expectEqualSlices(u8, pixels[j * 4 ..][0..4], frame.y.samples[offset + j * frame.y.stride ..][0..4]);
        }
    }
}

test "VP8 above-right prediction follows the macroblock boundary" {
    var frame = try Frame.init(testing.allocator, 32, 32);
    defer frame.deinit(testing.allocator);
    @memset(frame.storage, 0);
    frame.y.samples[15 * 32 + 18] = 80;
    frame.y.samples[15 * 32 + 19] = 100;
    frame.y.samples[15 * 32 + 31] = 69;
    const modes: [16]u8 = @splat(4);
    frame.reconstruct(0, 1, 4, &modes, 0, &zero);
    frame.reconstruct(1, 1, 4, &modes, 0, &zero);
    for ([_]usize{ 19, 23, 27, 31 }) |y| {
        try testing.expectEqual(95, frame.y.samples[y * 32 + 15]);
        try testing.expectEqual(69, frame.y.samples[y * 32 + 31]);
    }
}

test "VP8 whole-block prediction at the top and left edges" {
    var frame = try Frame.init(testing.allocator, 17, 17);
    defer frame.deinit(testing.allocator);
    for ([_]u8{ 128, 127, 129, 129 }, 0..) |expected, mode| {
        frame.reconstruct(0, 0, @intCast(mode), &dc_modes, @intCast(mode), &zero);
        try testing.expectEqual(expected, frame.y.samples[0]);
        try testing.expectEqual(expected, frame.u.samples[7 * frame.u.stride + 7]);
        try testing.expectEqual(expected, frame.v.samples[0]);
    }
    @memset(frame.storage, 45);
    frame.reconstruct(1, 0, 0, &dc_modes, 0, &zero);
    frame.reconstruct(0, 1, 0, &dc_modes, 0, &zero);
    try testing.expectEqual(45, frame.y.samples[16]);
    try testing.expectEqual(45, frame.u.samples[8 * frame.u.stride]);
    try testing.expectEqual(45, frame.v.samples[8]);
}

test "VP8 Y2 Walsh placement, AC residuals and clipping" {
    var frame = try Frame.init(testing.allocator, 16, 16);
    defer frame.deinit(testing.allocator);
    var coeffs = zero;
    coeffs[24][0] = 64;
    coeffs[24][1] = 64;
    coeffs[2][1] = 80;
    coeffs[16][0] = -2000;
    coeffs[23][0] = 2000;
    frame.reconstruct(0, 0, 0, &dc_modes, 0, &coeffs);
    try testing.expectEqualSlices(u8, &.{ 130, 130, 130, 130, 130, 130, 130, 130, 141, 133, 123, 115, 128, 128, 128, 128 }, frame.y.samples[0..16]);
    try testing.expectEqual(130, frame.y.samples[15 * 16 + 7]);
    try testing.expectEqual(128, frame.y.samples[15 * 16 + 8]);
    try testing.expectEqual(0, frame.u.samples[0]);
    try testing.expectEqual(255, frame.v.samples[63]);
    // Extreme dequantized category-six values still have defined arithmetic.
    for (&coeffs, 0..) |*block, i| block.* = @splat(if (i % 2 == 0) @as(i32, 900000) else -900000);
    frame.reconstruct(0, 0, 0, &dc_modes, 0, &coeffs);
}

test "VP8 normal and simple filters use different taps and planes" {
    var frame = try Frame.init(testing.allocator, 32, 16);
    defer frame.deinit(testing.allocator);
    for ([_]bool{ true, false }) |simple| {
        @memset(frame.storage, 100);
        for (0..16) |j| @memset(frame.y.samples[j * 32 + 16 ..][0..16], 108);
        for (0..8) |j| @memset(frame.u.samples[j * 16 + 8 ..][0..8], 108);
        frame.filter(1, 0, simple, 20, 0, false);
        if (simple) {
            try testing.expectEqualSlices(u8, &.{ 100, 100, 102, 106, 108, 108 }, frame.y.samples[13..19]);
            try testing.expectEqual(108, frame.u.samples[8]);
        } else {
            try testing.expectEqualSlices(u8, &.{ 101, 102, 103, 105, 106, 107 }, frame.y.samples[13..19]);
            try testing.expectEqual(105, frame.u.samples[8]);
        }
    }
    @memset(frame.storage, 100);
    @memset(frame.y.samples[4 * 32 .. 8 * 32], 108);
    @memset(frame.y.samples[8 * 32 ..], 255);
    frame.filter(0, 0, false, 20, 7, true);
    for ([_]u8{ 102, 103, 105, 106, 108, 108, 255, 255 }, 2..) |expected, row| {
        try testing.expectEqual(expected, frame.y.samples[row * 32]);
    }
}

test "VP8 odd crop upsamples centered chroma without reading padding" {
    var frame = try Frame.init(testing.allocator, 3, 3);
    defer frame.deinit(testing.allocator);
    @memset(frame.storage, 128);
    frame.u.samples[0..2].* = .{ 80, 144 };
    frame.u.samples[8..10].* = .{ 112, 176 };
    var pixels: [36]u8 = undefined;
    frame.writeRgba(&pixels);
    const expected = [_][4]u8{
        .{ 130, 149, 34, 255 }, .{ 130, 143, 66, 255 },  .{ 130, 130, 130, 255 },
        .{ 130, 146, 50, 255 }, .{ 130, 140, 82, 255 },  .{ 130, 127, 147, 255 },
        .{ 130, 140, 82, 255 }, .{ 130, 134, 114, 255 }, .{ 130, 121, 179, 255 },
    };
    try testing.expectEqualSlices(u8, std.mem.asBytes(&expected), &pixels);
}
