const std = @import("std");
const s = @import("storage_v2");

test "Bounded CacheStorage: open/put/add/match/delete/keys, Vary matching, and strict byte budget" {
    const allocator = std.testing.allocator;
    var caches = s.CacheStorage.init(allocator, .{
        .max_bytes_per_origin = 256,
        .max_caches_per_origin = 4,
        .max_entries_per_cache = 8,
    });
    defer caches.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://other.example.com");
    defer o2.deinit(allocator);
    var opaque_o = try s.Origin.fromUrl(allocator, "data:text/html,hi");
    defer opaque_o.deinit(allocator);

    // Opaque origin rejected with SecurityError.
    try std.testing.expectError(error.SecurityError, caches.open(&opaque_o, "v1"));

    const c1 = try caches.open(&o1, "static-v1");
    try std.testing.expect(try caches.has(&o1, "static-v1"));
    try std.testing.expect(!(try caches.has(&o2, "static-v1")));

    // Spec rejections on put: non-GET, non-http(s), 206 partial response, CTL header.
    try std.testing.expectError(error.UnsupportedMethod, c1.put(.{ .url = "https://app.example.com/a", .method = "POST" }, .{}));
    try std.testing.expectError(error.UnsupportedScheme, c1.put(.{ .url = "data:text/plain,hi" }, .{}));
    try std.testing.expectError(error.PartialResponseNotAllowed, c1.put(.{ .url = "https://app.example.com/a" }, .{ .status = 206 }));
    try std.testing.expectError(
        error.InvalidHeader,
        c1.put(.{ .url = "https://app.example.com/a" }, .{ .headers = &.{.{ .name = "X-Bad", .value = "a\r\nb" }} }),
    );

    // Vary: Accept-Encoding stores distinct variants for gzip vs br.
    try c1.put(
        .{ .url = "https://app.example.com/app.js?v=1", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} },
        .{ .body = "GZIP_BODY", .headers = &.{.{ .name = "Vary", .value = "Accept-Encoding" }} },
    );
    try c1.put(
        .{ .url = "https://app.example.com/app.js?v=1", .headers = &.{.{ .name = "Accept-Encoding", .value = "br" }} },
        .{ .body = "BR_BODY", .headers = &.{.{ .name = "Vary", .value = "Accept-Encoding" }} },
    );

    // Matching respects Vary header values.
    var m_gz = (try caches.match(allocator, &o1, .{
        .url = "https://app.example.com/app.js?v=1",
        .headers = &.{.{ .name = "accept-encoding", .value = "gzip" }},
    }, .{})).?;
    defer m_gz.deinit(allocator);
    try std.testing.expectEqualStrings("GZIP_BODY", m_gz.body);

    var m_br = (try c1.match(allocator, .{
        .url = "https://app.example.com/app.js?v=1",
        .headers = &.{.{ .name = "Accept-Encoding", .value = "br" }},
    }, .{})).?;
    defer m_br.deinit(allocator);
    try std.testing.expectEqualStrings("BR_BODY", m_br.body);

    // Missing Vary header does not match gzip/br variants unless ignore_vary=true.
    try std.testing.expect((try c1.match(allocator, .{ .url = "https://app.example.com/app.js?v=1" }, .{})) == null);
    var m_ign_vary = (try c1.match(allocator, .{ .url = "https://app.example.com/app.js?v=1" }, .{ .ignore_vary = true })).?;
    defer m_ign_vary.deinit(allocator);
    try std.testing.expectEqualStrings("GZIP_BODY", m_ign_vary.body);

    // ignore_search matches without query string.
    var m_ign_search = (try c1.match(allocator, .{
        .url = "https://app.example.com/app.js?v=999",
        .headers = &.{.{ .name = "Accept-Encoding", .value = "br" }},
    }, .{ .ignore_search = true })).?;
    defer m_ign_search.deinit(allocator);
    try std.testing.expectEqualStrings("BR_BODY", m_ign_search.body);

    // Vary: * never matches unless ignore_vary=true.
    const c2 = try caches.open(&o1, "dynamic-v1");
    try c2.put(
        .{ .url = "https://app.example.com/secret" },
        .{ .body = "S", .headers = &.{.{ .name = "Vary", .value = "*" }} },
    );
    try std.testing.expect((try c2.match(allocator, .{ .url = "https://app.example.com/secret" }, .{})) == null);
    var m_star = (try c2.match(allocator, .{ .url = "https://app.example.com/secret" }, .{ .ignore_vary = true })).?;
    defer m_star.deinit(allocator);
    try std.testing.expectEqualStrings("S", m_star.body);

    // cache.add uses fetcher callback and rejects non-2xx.
    const Fetcher = struct {
        status: u16,
        fn fetch(self: @This(), _: s.CacheRequest) s.cache.CacheError!s.CacheResponse {
            return .{ .status = self.status, .body = "ADDED" };
        }
    };
    try std.testing.expectError(
        error.NetworkError,
        c2.add(.{ .url = "https://app.example.com/miss" }, Fetcher{ .status = 404 }, Fetcher.fetch),
    );
    try c2.add(.{ .url = "https://app.example.com/hit" }, Fetcher{ .status = 200 }, Fetcher.fetch);

    // Strict byte quota enforcement (256-byte cap): oversized put fails without mutating existing entries.
    const used_before = try caches.usedBytes(&o1);
    const big_body: [300]u8 = @splat('x');
    try std.testing.expectError(
        error.QuotaExceededError,
        c2.put(.{ .url = "https://app.example.com/big" }, .{ .body = &big_body }),
    );
    try std.testing.expectEqual(used_before, try caches.usedBytes(&o1));

    // caches.keys returns open order; deleteEntry & deleteCache reclaim exact bytes.
    const cnames = try caches.keys(allocator, &o1);
    defer {
        for (cnames) |n| allocator.free(n);
        allocator.free(cnames);
    }
    try std.testing.expectEqual(@as(usize, 2), cnames.len);
    try std.testing.expectEqualStrings("static-v1", cnames[0]);
    try std.testing.expectEqualStrings("dynamic-v1", cnames[1]);

    try std.testing.expect(try c1.delete(.{
        .url = "https://app.example.com/app.js?v=1",
        .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }},
    }, .{}));
    try std.testing.expect(try caches.usedBytes(&o1) < used_before);

    try std.testing.expect(try caches.deleteCache(&o1, "static-v1"));
    try std.testing.expect(try caches.deleteCache(&o1, "dynamic-v1"));
    try std.testing.expectEqual(@as(usize, 0), try caches.usedBytes(&o1));
}
