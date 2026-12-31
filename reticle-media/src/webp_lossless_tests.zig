//! VP8L bitstreams, starting immediately after the width and height fields.
const std = @import("std");
const t = std.testing;
const decode = @import("webp_lossless.zig").decode;

const Stream = struct {
    data: [128]u8 = @splat(0),
    pos: usize = 0,

    fn write(s: *Stream, n: usize, value: usize) void {
        for (0..n) |i| {
            const bit: u8 = @intCast((value >> @intCast(i)) & 1);
            s.data[s.pos / 8] |= bit << @intCast(s.pos % 8);
            s.pos += 1;
        }
    }

    fn bytes(s: *const Stream) []const u8 {
        return s.data[0 .. (s.pos + 7) / 8];
    }

    fn single(s: *Stream, value: u8) void {
        s.write(3, 0b101);
        s.write(8, value);
    }

    fn pair(s: *Stream, a: u8, b: u8) void {
        s.write(3, 0b111);
        s.write(8, a);
        s.write(8, b);
    }

    fn group(s: *Stream, rgba: [4]u8) void {
        s.single(rgba[1]);
        s.single(rgba[0]);
        s.single(rgba[2]);
        s.single(rgba[3]);
        s.single(0);
    }

    // One-bit codes for green = 0 and a second symbol beyond the range
    // of a simple code. Meta symbols 1 and 18 encode the two leaves and
    // runs of absent symbols between them.
    fn greenAnd(s: *Stream, second: usize) void {
        s.write(5, 0); // normal code, four meta lengths
        for ([_]u8{ 0, 1, 0, 1 }) |n| s.write(3, n);
        s.write(1, 1); // explicit token count
        s.write(3, 0);
        s.write(2, if (second == 259) 2 else 3);
        s.write(1, 0);
        var zeros = second - 1;
        while (zeros != 0) {
            const run = if (zeros > 138) 130 else zeros;
            s.write(1, 1);
            s.write(7, run - 11);
            zeros -= run;
        }
        s.write(1, 0);
    }
};

test "VP8L predictor modes, top and left borders and top-right wrap" {
    const expected = [_][2]u8{
        .{ 20, 20 }, .{ 60, 80 }, .{ 60, 80 }, .{ 80, 60 }, .{ 40, 60 }, .{ 65, 76 },  .{ 50, 65 },
        .{ 60, 80 }, .{ 50, 70 }, .{ 70, 70 }, .{ 60, 70 }, .{ 60, 80 }, .{ 80, 120 }, .{ 70, 97 },
    };
    for (expected, 0..) |last, mode| {
        var s = Stream{};
        s.write(7, 1); // predictor, 4x4 tile, no cache in the auxiliary image
        s.group(.{ 0, @intCast(mode), 0, 255 });
        s.write(3, 0); // end transforms, no cache, no meta image
        s.group(.{ 20, 0, 0, 0 });
        var rgba: [24]u8 = undefined;
        try decode(t.allocator, s.bytes(), 3, 2, &rgba);
        for ([_]u8{ 20, 40, 60, 40, last[0], last[1] }, 0..) |red, i| {
            try t.expectEqualSlices(u8, &.{ red, 0, 0, 255 }, rgba[i * 4 ..][0..4]);
        }
    }
}

test "VP8L signed color coefficients, wrapped red and reverse transform order" {
    var s = Stream{};
    s.write(3, 0b101); // subtract green
    s.write(7, 0b011); // color transform, 4x4 tile, no cache
    s.group(.{ 16, 252, 240, 255 });
    s.write(3, 0);
    s.group(.{ 254, 192, 7, 140 });
    var rgba: [4]u8 = undefined;
    try decode(t.allocator, s.bytes(), 1, 1, &rgba);
    try t.expectEqualSlices(u8, &.{ 222, 192, 222, 140 }, &rgba);
}

test "VP8L cumulative palette entries, packed indices and short rows" {
    const expected = [_][9]u8{
        .{ 1, 1, 2, 1, 1, 2, 2, 2, 1 },
        .{ 1, 2, 3, 0, 1, 2, 3, 0, 1 }, // out-of-table index gives transparent black
        .{ 5, 15, 5, 15, 5, 15, 5, 15, 5 },
        @splat(229),
    };
    for ([_]usize{ 2, 3, 16, 256 }, expected) |n, row| {
        var s = Stream{};
        s.write(3, 0b111);
        s.write(8, n - 1);
        s.write(1, 0);
        s.group(.{ 1, 2, 3, 4 });
        s.write(3, 0);
        s.group(.{ 0, 0xe4, 0, 255 });
        var rgba: [72]u8 = undefined;
        try decode(t.allocator, s.bytes(), 9, 2, &rgba);
        for (0..18) |i| {
            const x = row[i % 9];
            try t.expectEqualSlices(u8, &.{ x, x *% 2, x *% 3, x *% 4 }, rgba[i * 4 ..][0..4]);
        }
    }
}

test "VP8L entropy image chooses different code groups per tile" {
    var s = Stream{};
    s.write(7, 0b100); // no transforms/cache, meta image, 4x4 tiles, no cache
    s.pair(0, 1);
    for (0..4) |_| s.single(0);
    s.write(2, 0b01); // group 1, then group 0
    s.group(.{ 2, 0, 0, 255 });
    s.group(.{ 7, 0, 0, 255 });
    var rgba: [20]u8 = undefined;
    try decode(t.allocator, s.bytes(), 5, 1, &rgba);
    for ([_]u8{ 7, 7, 7, 7, 2 }, 0..) |red, i| try t.expectEqual(red, rgba[i * 4]);
}

test "VP8L overlapping spatial LZ77 copy and source/destination bounds" {
    var s = Stream{};
    s.write(3, 0);
    s.greenAnd(259); // copy four pixels
    s.pair(3, 1);
    s.single(0);
    s.single(255);
    s.single(0); // distance code 1, one row up
    const start = s.pos;
    s.write(5, 0b10010); // red = 3, red = 1, copy
    var rgba: [24]u8 = undefined;
    try decode(t.allocator, s.bytes(), 2, 3, &rgba);
    for (0..3) |i| try t.expectEqualSlices(u8, &.{ 3, 0, 0, 255, 1, 0, 0, 255 }, rgba[i * 8 ..][0..8]);
    try t.expectError(error.InvalidWebp, decode(t.allocator, s.bytes(), 2, 2, rgba[0..16]));
    s.pos = start;
    s.write(1, 1); // copy before any literal
    try t.expectError(error.InvalidWebp, decode(t.allocator, s.bytes(), 2, 3, &rgba));
}

test "VP8L color cache hashes ARGB and retains a previous literal" {
    var s = Stream{};
    s.write(7, 0b110); // two cache entries
    s.greenAnd(280); // cache slot 0
    s.pair(1, 3);
    s.single(0);
    s.single(255);
    s.single(0);
    s.write(5, 0b10010); // red = 3, red = 1, cache
    var rgba: [12]u8 = undefined;
    try decode(t.allocator, s.bytes(), 3, 1, &rgba);
    try t.expectEqualSlices(u8, &.{ 3, 0, 0, 255, 1, 0, 0, 255, 3, 0, 0, 255 }, &rgba);
}

test "VP8L rejects repeated transforms and invalid cache sizes" {
    var rgba: [4]u8 = undefined;
    try t.expectError(error.InvalidWebp, decode(t.allocator, &.{0b00101101}, 1, 1, &rgba));
    try t.expectError(error.InvalidWebp, decode(t.allocator, &.{0b00000010}, 1, 1, &rgba));
    try t.expectError(error.InvalidWebp, decode(t.allocator, &.{0b00110010}, 1, 1, &rgba));
}

test "VP8L rejects incomplete and oversubscribed prefix trees and illegal symbols" {
    var rgba: [4]u8 = undefined;
    for ([_][4]u8{ .{ 2, 2, 0, 0 }, .{ 1, 1, 1, 0 }, .{ 0, 0, 0, 0 } }) |lengths| {
        var s = Stream{};
        s.write(8, 0);
        for (lengths) |n| s.write(3, n);
        try t.expectError(error.InvalidWebp, decode(t.allocator, s.bytes(), 1, 1, &rgba));
    }
    var s = Stream{};
    s.write(3, 0);
    for (0..4) |_| s.single(1);
    s.single(40); // only distance symbols 0..39 are allowed
    try t.expectError(error.InvalidWebp, decode(t.allocator, s.bytes(), 1, 1, &rgba));
}

// An 18x18 gradient encoded with WebP lossless. No RIFF or VP8L header.
const gradient = [_]u8{
    0x4d, 0x00, 0x04, 0x31, 0xe0, 0xff, 0xd8, 0x43, 0x44, 0xff, 0xd3, 0x8b,
    0x18, 0x88, 0x81, 0xee, 0x7f, 0x28, 0x41, 0x00, 0xa3, 0x6d, 0xdb, 0xc4,
    0xff, 0x1f, 0x5e, 0xb4, 0x61, 0x01, 0x41, 0xa1, 0xff, 0xa3, 0xcd, 0x7f,
    0x4c, 0x40, 0xc1, 0x6a, 0xc6, 0x12, 0x33, 0xe3, 0x12, 0x7b, 0x19,
};

fn decodeGradient(allocator: std.mem.Allocator) !void {
    var rgba: [18 * 18 * 4]u8 = undefined;
    try decode(allocator, &gradient, 18, 18, &rgba);
    for (0..18 * 18) |i| {
        const x: u8 = @intCast(i % 18);
        const y: u8 = @intCast(i / 18);
        try t.expectEqualSlices(u8, &.{ x *% y, x + y, x, 255 }, rgba[i * 4 ..][0..4]);
    }
}

test "VP8L gradient reproduces every pixel and cleans up on allocation failures" {
    try t.checkAllAllocationFailures(t.allocator, decodeGradient, .{});
}

test "VP8L all gradient truncations fail and bit mutations stay in bounds" {
    var rgba: [18 * 18 * 4]u8 = undefined;
    for (0..gradient.len) |pos| {
        try t.expectError(error.TruncatedInput, decode(t.allocator, gradient[0..pos], 18, 18, &rgba));
        for (0..8) |bit| {
            var modified = gradient;
            modified[pos] ^= @as(u8, 1) << @intCast(bit);
            decode(t.allocator, &modified, 18, 18, &rgba) catch |err| switch (err) {
                error.InvalidWebp, error.TruncatedInput => {},
                error.OutOfMemory => return err,
            };
        }
    }
}
