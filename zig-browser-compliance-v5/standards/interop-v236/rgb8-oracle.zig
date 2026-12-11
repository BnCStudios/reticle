const std = @import("std");
const png = @import("indexed_png.zig");
fn check(bytes: []const u8, comptime expected_hex: []const u8) !void {
    const a = std.testing.allocator;
    try std.testing.expectError(error.UnsupportedPng, png.decode(bytes, a));
    const image = try png.decodeRgb8(bytes, a);
    defer image.free(a);
    try std.testing.expectEqual(@as(u16, 90), image.width);
    try std.testing.expectEqual(@as(u16, 160), image.height);
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for (image.pixels) |pixel| {
        try std.testing.expectEqual(@as(u8, 255), pixel[3]);
        hash.update(pixel[0..3]);
    }
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, expected_hex);
    try std.testing.expectEqual(expected, hash.finalResult());
}
test "official React repository source light and dark decoded oracles" {
    try check(@embedFile("meta-gradient.png"), "06aa31d97813158b121ba87e643cc99a9429b0d83e467408747a8496c2601f35");
    try check(@embedFile("meta-gradient-dark.png"), "b6791edecb4cbc8460cb9955ff2f264d388892dd681f140980e550639480b61d");
}
