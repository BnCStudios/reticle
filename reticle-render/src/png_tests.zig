const std = @import("std");
const render = @import("render");

const testing = std.testing;

fn take(rest: *[]const u8, n: usize) []const u8 {
    defer rest.* = rest.*[n..];
    return rest.*[0..n];
}

/// The data of the next chunk, whose checksum is worked out byte by byte.
fn chunk(rest: *[]const u8, name: []const u8) ![]const u8 {
    const len = std.mem.readInt(u32, take(rest, 4)[0..4], .big);
    const covered = take(rest, 4 + len);
    try testing.expectEqualStrings(name, covered[0..4]);
    try testing.expectEqual(std.hash.Crc32.hash(covered), std.mem.readInt(u32, take(rest, 4)[0..4], .big));
    return covered[4..];
}

fn expectPicture(width: u32, height: u32) !void {
    const gpa = testing.allocator;
    const pixels = try gpa.alloc(u8, @as(usize, width) * height * 4);
    defer gpa.free(pixels);
    var random: std.Random.DefaultPrng = .init(width);
    random.random().bytes(pixels);
    // Checksums overflow first where every byte is large.
    if (width % 2 == 0) @memset(pixels, 0xff);
    const file = try render.encodePng(gpa, width, height, pixels);
    defer gpa.free(file);

    var rest: []const u8 = file;
    try testing.expectEqualStrings("\x89PNG\r\n\x1a\n", take(&rest, 8));
    const header = try chunk(&rest, "IHDR");
    try testing.expectEqual(width, std.mem.readInt(u32, header[0..4], .big));
    try testing.expectEqual(height, std.mem.readInt(u32, header[4..8], .big));
    try testing.expectEqualSlices(u8, &.{ 8, 6, 0, 0, 0 }, header[8..]);

    var zlib = try chunk(&rest, "IDAT");
    try testing.expectEqualSlices(u8, &.{ 0x78, 0x01 }, take(&zlib, 2));
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(gpa);
    while (true) {
        const final = take(&zlib, 1)[0];
        const len = std.mem.readInt(u16, take(&zlib, 2)[0..2], .little);
        try testing.expectEqual(~len, std.mem.readInt(u16, take(&zlib, 2)[0..2], .little));
        try raw.appendSlice(gpa, take(&zlib, len));
        if (final == 1) break;
        // Only the last block may be short.
        try testing.expectEqual(65535, len);
    }
    var s1: u32 = 1;
    var s2: u32 = 0;
    for (raw.items) |byte| {
        s1 = (s1 + byte) % 65521;
        s2 = (s2 + s1) % 65521;
    }
    try testing.expectEqual(s2 << 16 | s1, std.mem.readInt(u32, take(&zlib, 4)[0..4], .big));
    try testing.expectEqual(0, zlib.len);

    const row = @as(usize, width) * 4;
    try testing.expectEqual((row + 1) * height, raw.items.len);
    for (0..height) |y| {
        const line = raw.items[y * (row + 1) ..][0 .. row + 1];
        try testing.expectEqual(0, line[0]);
        try testing.expectEqualSlices(u8, pixels[y * row ..][0..row], line[1..]);
    }
    try testing.expectEqual(0, (try chunk(&rest, "IEND")).len);
    try testing.expectEqual(0, rest.len);
}

test "a PNG holds every pixel, its blocks and its checksums" {
    try expectPicture(1, 1);
    try expectPicture(3, 5);
    // One block exactly full, then one row more.
    try expectPicture(321, 51);
    try expectPicture(321, 52);
    try expectPicture(320, 240);
    // A row that is longer than a block.
    try expectPicture(4096, 9);
}

test "a PNG that cannot be made leaves nothing behind" {
    const pixels: [16]u8 = @splat(7);
    try testing.expectError(error.InvalidDimensions, render.encodePng(testing.allocator, 0, 1, &pixels));
    try testing.expectError(error.InvalidDimensions, render.encodePng(testing.allocator, 16385, 1, &pixels));
    try testing.expectError(error.BufferTooSmall, render.encodePng(testing.allocator, 5, 1, &pixels));
    try testing.expectError(error.OutOfMemory, render.encodePng(testing.failing_allocator, 2, 2, &pixels));
}
