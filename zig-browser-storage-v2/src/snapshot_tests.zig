const std = @import("std");
const s = @import("storage_v2");

test "ProfileSnapshot deterministic round-trip and fail-closed corruption rejection" {
    const allocator = std.testing.allocator;
    var prof = s.ProfileSnapshot.init(allocator, .{}, .{});
    defer prof.deinit();

    const t0: i64 = 1_760_000_000;
    _ = try prof.cookies.setCookie("https://app.example.com/", "persist=yes; Secure; Path=/; Max-Age=3600", t0, true);
    _ = try prof.cookies.setCookie("https://app.example.com/", "temp=ephemeral; Path=/", t0, true);

    var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer o1.deinit(allocator);
    try prof.storage.setItem(.local, &o1, "token", "tok_42");
    try prof.storage.setItem(.session, &o1, "ephemeral", "gone");
    try prof.setPermission("https://app.example.com", "notifications", .granted);

    const blob1 = try prof.serialize(allocator);
    defer allocator.free(blob1);
    const blob2 = try prof.serialize(allocator);
    defer allocator.free(blob2);
    try std.testing.expectEqualSlices(u8, blob1, blob2);

    // Restore and verify persistent state (session cookie & sessionStorage excluded).
    var restored = try s.ProfileSnapshot.deserialize(allocator, blob1, .{}, .{});
    defer restored.deinit();
    try std.testing.expectEqual(@as(usize, 1), restored.cookies.count());
    try std.testing.expectEqualStrings("tok_42", (try restored.storage.getItem(.local, &o1, "token")).?);
    try std.testing.expect((try restored.storage.getItem(.session, &o1, "ephemeral")) == null);
    try std.testing.expectEqual(s.PermissionState.granted, restored.getPermission("https://app.example.com", "notifications"));

    // Corruption-safe fail-closed checks:
    // 1. Truncated
    try std.testing.expectError(error.TruncatedSnapshot, s.ProfileSnapshot.deserialize(allocator, blob1[0..6], .{}, .{}));
    // 2. Bad magic
    const bad_magic = try allocator.dupe(u8, blob1);
    defer allocator.free(bad_magic);
    bad_magic[0] = 'X';
    try std.testing.expectError(error.InvalidMagic, s.ProfileSnapshot.deserialize(allocator, bad_magic, .{}, .{}));
    // 3. Flipped payload bit -> ChecksumMismatch
    const flipped = try allocator.dupe(u8, blob1);
    defer allocator.free(flipped);
    flipped[flipped.len - 1] ^= 0x01;
    try std.testing.expectError(error.ChecksumMismatch, s.ProfileSnapshot.deserialize(allocator, flipped, .{}, .{}));
    // 4. Unsupported version
    const bad_ver = try allocator.dupe(u8, blob1);
    defer allocator.free(bad_ver);
    std.mem.writeInt(u16, bad_ver[4..6], 99, .little);
    try std.testing.expectError(error.UnsupportedVersion, s.ProfileSnapshot.deserialize(allocator, bad_ver, .{}, .{}));
}
