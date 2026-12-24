const std = @import("std");
const s = @import("storage_v2");

test "Origin RFC 6454 parsing, serialization, same-origin, and schemeful same-site" {
    const allocator = std.testing.allocator;

    var o1 = try s.Origin.fromUrl(allocator, "HTTPS://App.Example.COM:443/path?q=1");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://app.example.com/other");
    defer o2.deinit(allocator);
    var o3 = try s.Origin.fromUrl(allocator, "https://api.example.com/");
    defer o3.deinit(allocator);
    var o4 = try s.Origin.fromUrl(allocator, "http://api.example.com/");
    defer o4.deinit(allocator);
    var o_uk1 = try s.Origin.fromUrl(allocator, "https://a.shop.co.uk/");
    defer o_uk1.deinit(allocator);
    var o_uk2 = try s.Origin.fromUrl(allocator, "https://b.shop.co.uk/");
    defer o_uk2.deinit(allocator);
    var o_uk3 = try s.Origin.fromUrl(allocator, "https://evil.co.uk/");
    defer o_uk3.deinit(allocator);
    var o_opaque1 = try s.Origin.fromUrl(allocator, "data:text/html,hi");
    defer o_opaque1.deinit(allocator);
    var o_opaque2 = try s.Origin.fromUrl(allocator, "data:text/html,hi");
    defer o_opaque2.deinit(allocator);

    const ser1 = try o1.serialize(allocator);
    defer allocator.free(ser1);
    try std.testing.expectEqualStrings("https://app.example.com", ser1);

    const ser_op = try o_opaque1.serialize(allocator);
    defer allocator.free(ser_op);
    try std.testing.expectEqualStrings("null", ser_op);

    try std.testing.expect(o1.isSameOrigin(&o2));
    try std.testing.expect(!o1.isSameOrigin(&o3));
    try std.testing.expect(o1.isSameSite(&o3));
    try std.testing.expect(!o3.isSameSite(&o4)); // schemeful same-site

    try std.testing.expect(o_uk1.isSameSite(&o_uk2));
    try std.testing.expect(!o_uk1.isSameSite(&o_uk3));

    // Opaque origins are never same-origin or same-site.
    try std.testing.expect(!o_opaque1.isSameOrigin(&o_opaque2));
    try std.testing.expect(!o_opaque1.isSameSite(&o_opaque2));
}
