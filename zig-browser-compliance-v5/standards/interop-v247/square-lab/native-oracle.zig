//! Test-only fixture embeds, staged with pinned external inputs by native-replay.py.
const std = @import("std");
const png = @import("indexed_png.zig");
const receiver = @import("square_receiver.zig");

fn verifyNativePng(bytes: []const u8, expected: []const u8, width: u32, height: u32) !void {
    const a = std.testing.allocator;
    var at: usize = 8;
    try std.testing.expectEqualSlices(u8, &.{ 137, 80, 78, 71, 13, 10, 26, 10 }, bytes[0..at]);
    for ([_][]const u8{ "IHDR", "IDAT", "IEND" }) |tag| {
        const len = std.mem.readInt(u32, bytes[at..][0..4], .big);
        try std.testing.expectEqualStrings(tag, bytes[at+4..][0..4]);
        const data = bytes[at+8..][0..len];
        try std.testing.expectEqual(std.hash.Crc32.hash(bytes[at+4..][0..len+4]), std.mem.readInt(u32,bytes[at+8+len..][0..4],.big));
        if (std.mem.eql(u8, tag, "IHDR")) {
            try std.testing.expectEqual(width, std.mem.readInt(u32, data[0..4], .big));
            try std.testing.expectEqual(height, std.mem.readInt(u32, data[4..8], .big));
            try std.testing.expectEqualSlices(u8, &.{ 8, 2, 0, 0, 0 }, data[8..]);
        } else if (std.mem.eql(u8, tag, "IDAT")) {
            const stride = width * 3 + 1;
            const rows = try a.alloc(u8, stride * height);
            defer a.free(rows);
            const history = try a.alloc(u8, std.compress.flate.max_window_len);
            defer a.free(history);
            var source: std.Io.Reader = .fixed(data);
            var inflater: std.compress.flate.Decompress = .init(&source, .zlib, history);
            try inflater.reader.readSliceAll(rows);
            var final: [1]u8 = undefined;
            try std.testing.expectEqual(@as(usize, 0), try inflater.reader.readSliceShort(&final));
            for (0..height) |y| {
                try std.testing.expectEqual(@as(u8, 0), rows[y*stride]);
                try std.testing.expectEqualSlices(u8, expected[y*width*3..][0..width*3], rows[y*stride+1..][0..width*3]);
            }
        } else {
            try std.testing.expectEqual(@as(u32, 0), len);
        }
        at += 12 + len;
    }
    try std.testing.expectEqual(bytes.len, at);
}

test "detached square receiver matches complete Chromium tile and encodes exactly that RGB" {
    const a = std.testing.allocator;
    const fixture = [_][]const u8{ @embedFile("meta-gradient.png"), @embedFile("meta-gradient-dark.png") };
    const golden = [_][]const u8{ @embedFile("light.rgb"), @embedFile("dark.rgb") };
    const rect: receiver.Rect = .{ .x = 7, .y = 5, .width = 45, .height = 80 };
    for (fixture, golden) |raw, expected| {
        const im = try png.decodeRgb8(raw, a);
        defer im.free(a);
        const actual = try receiver.paint(a, im, .{ .tile = rect, .clip = rect });
        defer actual.deinit(a);
        try std.testing.expectEqualSlices(u8, expected, std.mem.sliceAsBytes(actual.rgb));
        try verifyNativePng(actual.transport_png, expected, rect.width, rect.height);
    }
}

test "detached square receiver holds nonexact ratio, partial clip, tile caps and alpha" {
    const a = std.testing.allocator;
    var pixels: [16]png.Rgba = @splat(.{ 1, 2, 3, 255 });
    const im: png.Image = .{ .width = 4, .height = 4, .pixels = &pixels };
    const good: receiver.Rect = .{ .x = 7, .y = 5, .width = 2, .height = 2 };
    var wrong = good;
    wrong.width = 3;
    try std.testing.expectError(error.UnprovedSquareOpaqueTile, receiver.paint(a, im, .{ .tile = wrong, .clip = wrong }));
    wrong.width = 1;
    try std.testing.expectError(error.UnprovedSquareOpaqueTile, receiver.paint(a, im, .{ .tile = good, .clip = wrong }));
    wrong.width = 129;
    try std.testing.expectError(error.UnprovedSquareOpaqueTile, receiver.paint(a, im, .{ .tile = wrong, .clip = wrong }));
    pixels[5][3] = 1;
    try std.testing.expectError(error.UnprovedQ4BackgroundSample, receiver.paint(a, im, .{ .tile = good, .clip = good }));
}
