//! JPEG files with more than one scan.

const std = @import("std");
const media = @import("root.zig");
const support = @import("test_support.zig");
const fixtures = @import("jpeg_progressive_fixtures.zig");

const t = std.testing;

test "a progressive picture has the pixels of the sequential one" {
    for (fixtures.pairs) |pair| {
        errdefer std.debug.print("{s}\n", .{pair.name});
        var progressive = try media.decodeJpeg(t.allocator, pair.progressive, .{}, .straight);
        defer progressive.deinit(t.allocator);
        var sequential = try media.decodeJpeg(t.allocator, pair.sequential, .{}, .straight);
        defer sequential.deinit(t.allocator);
        try t.expectEqual(sequential.width, progressive.width);
        try t.expectEqualSlices(u8, sequential.pixels, progressive.pixels);
        // Without memory for the coefficients it is refused.
        var out: [40 * 40 * 4]u8 = undefined;
        try t.expectError(error.UnsupportedFormat, media.decodeJpegInto(pair.progressive, .{}, .straight, &out));
    }
}

test "damaged progressive pictures end in a picture or an error" {
    var prng: std.Random.DefaultPrng = .init(0x5ca45);
    const random = prng.random();
    for (fixtures.pairs) |pair| {
        for (0..pair.progressive.len) |cut| if (media.decodeJpeg(t.allocator, pair.progressive[0..cut], .{}, .straight)) |picture| {
            var owned = picture;
            owned.deinit(t.allocator);
        } else |_| {};
        const work = try t.allocator.dupe(u8, pair.progressive);
        defer t.allocator.free(work);
        for (0..600) |_| {
            @memcpy(work, pair.progressive);
            for (0..random.intRangeAtMost(usize, 1, 4)) |_| work[random.uintLessThan(usize, work.len)] = random.int(u8);
            var picture = media.decodeJpeg(t.allocator, work, .{ .max_width = 64, .max_height = 64 }, .straight) catch continue;
            picture.deinit(t.allocator);
        }
    }
    try t.checkAllAllocationFailures(t.allocator, struct {
        fn run(allocator: std.mem.Allocator, file: []const u8) !void {
            var picture = try media.decodeJpeg(allocator, file, .{}, .straight);
            picture.deinit(allocator);
        }
    }.run, .{fixtures.pairs[3].progressive});
}

const start_of_scan = "\xff\xda";

test "components may come one after the other" {
    // Alone, a component has no blocks that only fill up an MCU: three and two of them, not four.
    const y = [_]support.JpegBlock{ .flat(100), .flat(60), .flat(200), .flat(9) };
    const cb = [_]support.JpegBlock{ .flat(90), .flat(150) };
    const cr = [_]support.JpegBlock{ .flat(200), .flat(40) };
    const components = [_]support.JpegComponent{ .{ .id = 1, .sampling = 0x21 }, .{ .id = 2 }, .{ .id = 3 } };
    const together = try support.buildJpeg(t.allocator, .{
        .width = 17,
        .height = 8,
        .components = &components,
        .blocks = &.{ y[0], y[1], cb[0], cr[0], y[2], y[3], cb[1], cr[1] },
    });
    defer t.allocator.free(together);

    var apart: std.ArrayList(u8) = .empty;
    defer apart.deinit(t.allocator);
    try apart.appendSlice(t.allocator, together[0..std.mem.find(u8, together, start_of_scan).?]);
    for ([_][]const support.JpegBlock{ y[0..3], &cb, &cr }, 1..) |blocks, id| {
        const alone = try support.buildJpeg(t.allocator, .{ .width = 24, .height = 8, .components = &.{.{ .id = @intCast(id) }}, .blocks = blocks });
        defer t.allocator.free(alone);
        try apart.appendSlice(t.allocator, alone[std.mem.find(u8, alone, start_of_scan).? .. alone.len - 2]);
    }
    try apart.appendSlice(t.allocator, "\xff\xd9");

    var want = try media.decodeJpeg(t.allocator, together, .{}, .straight);
    defer want.deinit(t.allocator);
    var got = try media.decodeJpeg(t.allocator, apart.items, .{}, .straight);
    defer got.deinit(t.allocator);
    try t.expectEqualSlices(u8, want.pixels, got.pixels);
}

/// A gray block whose first coefficient is there, followed by scans for one coefficient each: its place
/// and the two numbers of low bits. None of them has anything in it.
fn withScans(scans: []const [2]u8) ![]u8 {
    const sequential = try support.buildJpeg(t.allocator, .{ .width = 8, .height = 8, .components = &.{.{ .id = 1 }}, .blocks = &.{.flat(100)} });
    defer t.allocator.free(sequential);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(t.allocator);
    const scan = std.mem.find(u8, sequential, start_of_scan).?;
    try out.appendSlice(t.allocator, sequential[0..scan]);
    out.items[std.mem.find(u8, out.items, "\xff\xc0").? + 1] = 0xc2;
    try out.appendSlice(t.allocator, "\xff\xda\x00\x08\x01\x01\x00\x00\x00\x00");
    try out.appendSlice(t.allocator, sequential[scan + 10 .. sequential.len - 2]);
    // The code for an empty block is a byte of zeros.
    for (scans) |s| try out.appendSlice(t.allocator, &.{ 0xff, 0xda, 0, 8, 1, 1, 0, s[0], s[0], s[1], 0 });
    try out.appendSlice(t.allocator, "\xff\xd9");
    return out.toOwnedSlice(t.allocator);
}

fn expectScans(want: ?anyerror, scans: []const [2]u8) !void {
    const file = try withScans(scans);
    defer t.allocator.free(file);
    if (want) |err| return t.expectError(err, media.decodeJpeg(t.allocator, file, .{}, .straight));
    var picture = try media.decodeJpeg(t.allocator, file, .{}, .straight);
    defer picture.deinit(t.allocator);
    try t.expectEqual([4]u8{ 100, 100, 100, 255 }, picture.pixels[0..4].*);
}

test "every scan brings new bits, and there are not too many" {
    try expectScans(null, &.{});
    try expectScans(null, &.{ .{ 1, 0x02 }, .{ 1, 0x21 }, .{ 2, 0x00 }, .{ 1, 0x10 } });
    // Again, more precise than what was there, a step of two bits, and before the first scan.
    try expectScans(error.InvalidScan, &.{ .{ 5, 0x00 }, .{ 5, 0x00 } });
    try expectScans(error.InvalidScan, &.{ .{ 5, 0x01 }, .{ 5, 0x10 }, .{ 5, 0x10 } });
    try expectScans(error.InvalidScan, &.{ .{ 5, 0x02 }, .{ 5, 0x20 } });
    try expectScans(error.InvalidScan, &.{.{ 5, 0x10 }});
    try expectScans(error.InvalidScan, &.{.{ 5, 0x0e }});
    try expectScans(error.InvalidScan, &.{.{ 64, 0x00 }});
    try expectScans(error.InvalidScan, &.{.{ 0, 0x00 }});

    var many: [126][2]u8 = undefined;
    for (&many, 0..) |*scan, i| scan.* = .{ @intCast(i % 63 + 1), if (i < 63) 0x01 else 0x10 };
    try expectScans(null, many[0..99]);
    try expectScans(error.TooManyScans, &many);
}
