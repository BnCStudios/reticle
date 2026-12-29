//! The pixels of whole documents, bit for bit. They hold in every optimization
//! mode and on every target: the arithmetic is IEEE and no libm is involved.

const std = @import("std");
const root = @import("root.zig");
const fixtures = @import("fixtures.zig");

const gpa = std.testing.allocator;

fn expectHashes(list: []const fixtures.Fixture) !void {
    var failed = false;
    for (list) |fixture| {
        var image = try root.renderSvg(gpa, fixture.source, null, null, .{});
        defer image.deinit();
        const actual = fixtures.digest(image.width, image.height, image.pixels);
        if (!std.mem.eql(u8, fixture.sha256, &actual)) {
            std.debug.print("{s}: {s}\n", .{ fixture.name, actual });
            failed = true;
        }
    }
    try std.testing.expect(!failed);
}

test "pixel hashes shared with the ported package" {
    try expectHashes(&fixtures.unchanged);
}

test "colors in the fixture of clips and reuse" {
    const source = for (fixtures.fixed) |fixture| {
        if (std.mem.eql(u8, fixture.name, "clips-and-reuse")) break fixture.source;
    } else unreachable;
    var image = try root.renderSvg(gpa, source, null, null, .{});
    defer image.deinit();
    // Two pixels to a unit. The tiles are crimson, and #0008 lies over a part.
    const Case = struct { u32, u32, [3]u8 };
    for ([_]Case{
        .{ 8, 10, .{ 220, 20, 60 } },
        .{ 32, 16, .{ 220, 20, 60 } },
        .{ 15, 17, .{ 103, 9, 28 } },
        // Half of the blue tile over #eee, and half of it below half of black.
        .{ 36, 35, .{ 119, 119, 247 } },
        .{ 41, 36, .{ 119, 119, 179 } },
    }) |case| {
        const c = image.getPixel(case[0], case[1]);
        errdefer std.debug.print("({d}, {d}) is {any}\n", .{ case[0], case[1], c });
        try std.testing.expectEqual(@as(u8, 255), c.a);
        for ([_]u8{ c.r, c.g, c.b }, case[2]) |got, want| try std.testing.expect(@max(got, want) - @min(got, want) <= 1);
    }
}

test "pixel hashes of fixed behaviour" {
    try expectHashes(&fixtures.fixed);
}
