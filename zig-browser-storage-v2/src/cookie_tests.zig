const std = @import("std");
const s = @import("storage_v2");

test "RFC 6265 CookieJar: prefixes, HttpOnly script isolation, SameSite, virtual clock, and eviction" {
    const allocator = std.testing.allocator;
    var jar = s.CookieJar.init(allocator, .{ .max_cookies_global = 16, .max_cookies_per_host = 4 });
    defer jar.deinit();

    const t0: i64 = 1_760_000_000;

    // __Host- rejects if Domain is set, Path != '/', or insecure scheme.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_prefix_invariant,
        try jar.setCookie("https://app.example.com/", "__Host-sid=1; Secure; Path=/; Domain=example.com", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_prefix_invariant,
        try jar.setCookie("https://app.example.com/", "__Host-sid=1; Secure; Path=/admin", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_prefix_invariant,
        try jar.setCookie("http://app.example.com/", "__Host-sid=1; Secure; Path=/", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.stored,
        try jar.setCookie("https://app.example.com/", "__Host-sid=secret; Secure; HttpOnly; Path=/; Max-Age=60; SameSite=Strict", t0, true),
    );

    // Public suffix domain rejected.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_domain,
        try jar.setCookie("https://shop.co.uk/", "x=1; Domain=co.uk", t0, true),
    );

    // Script cannot overwrite an existing HttpOnly cookie.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_httponly_from_script,
        try jar.setCookie("https://app.example.com/", "__Host-sid=hijacked; Secure; Path=/", t0, false),
    );

    // Non-HttpOnly cookie visible to both HTTP and document.cookie.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.stored,
        try jar.setCookie("https://app.example.com/", "theme=dark; Path=/; Max-Age=300", t0, false),
    );

    // HTTP request gets both __Host-sid and theme.
    const http_hdr = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 10, .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer allocator.free(http_hdr);
    try std.testing.expect(std.mem.indexOf(u8, http_hdr, "__Host-sid=secret") != null);
    try std.testing.expect(std.mem.indexOf(u8, http_hdr, "theme=dark") != null);

    // document.cookie hides HttpOnly cookie!
    const js_hdr = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 10, .{
        .is_http_api = false,
        .is_same_site = true,
    });
    defer allocator.free(js_hdr);
    try std.testing.expectEqualStrings("theme=dark", js_hdr);

    // Cross-site subresource omits SameSite=Strict and SameSite=Lax cookies.
    const xsite_hdr = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 10, .{
        .is_http_api = true,
        .is_same_site = false,
        .is_top_level_navigation = false,
    });
    defer allocator.free(xsite_hdr);
    try std.testing.expectEqualStrings("", xsite_hdr);

    // Virtual-clock expiration removes __Host-sid after t0 + 60.
    const after_exp = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 61, .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer allocator.free(after_exp);
    try std.testing.expectEqualStrings("theme=dark", after_exp);

    // Per-host eviction bound (max_cookies_per_host = 4).
    for (0..6) |i| {
        const hdr = try std.fmt.allocPrint(allocator, "k{d}=v{d}; Path=/", .{ i, i });
        defer allocator.free(hdr);
        _ = try jar.setCookie("https://evict.test/", hdr, t0, true);
    }
    var evict_host_count: usize = 0;
    for (jar.cookies.items) |c| {
        if (std.mem.eql(u8, c.domain, "evict.test")) evict_host_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 4), evict_host_count);
}

test "RFC 6265bis CookieJar hardening: case-insensitive prefixes, CTL rejection, Secure protection, 400d cap, and deterministic serialization" {
    const allocator = std.testing.allocator;
    var jar = s.CookieJar.init(allocator, .{
        .max_cookies_global = 16,
        .max_cookies_per_host = 3,
    });
    defer jar.deinit();

    const t0: i64 = 1_760_000_000;

    // 1. Case-insensitive __Host- and __Secure- prefix invariants.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_prefix_invariant,
        try jar.setCookie("https://app.example.com/", "__host-tok=1; Secure; Path=/sub", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_prefix_invariant,
        try jar.setCookie("http://app.example.com/", "__SECURE-tok=1; Secure; Path=/", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.stored,
        try jar.setCookie("https://app.example.com/", "__HOST-tok=ok; Secure; Path=/; Max-Age=999999999", t0, true),
    );

    // 2. 400-day Max-Age lifetime cap enforced.
    try std.testing.expectEqual(
        t0 + s.cookie.rfc6265bis_max_lifetime_seconds,
        jar.cookies.items[0].expires_epoch_s.?,
    );

    // 3. CTL / CRLF / NUL and RFC 6265bis name separator rejection.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_invalid,
        try jar.setCookie("https://app.example.com/", "a=1\r\nSet-Cookie: evil=2", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_invalid,
        try jar.setCookie("https://app.example.com/", "bad(name)=1; Path=/", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_invalid,
        try jar.setCookie("https://app.example.com/", "ok=val\x00bad; Path=/", t0, true),
    );

    // 4. "Leave Secure Cookies Alone": insecure HTTP origin cannot set or overwrite Secure cookies.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_secure_from_insecure,
        try jar.setCookie("http://app.example.com/", "sec=1; Secure; Path=/", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.stored,
        try jar.setCookie("https://app.example.com/", "auth=real; Secure; Path=/; Max-Age=600", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_secure_from_insecure,
        try jar.setCookie("http://app.example.com/", "auth=spoofed; Path=/", t0, true),
    );
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.rejected_secure_from_insecure,
        try jar.setCookie("http://app.example.com/", "auth=gone; Path=/; Max-Age=0", t0, true),
    );

    // 5. Invalid calendar dates rejected by parseHttpDate; valid leap year accepted.
    try std.testing.expect(s.cookie.parseHttpDate("Sat, 29 Feb 2025 00:00:00 GMT") == null);
    try std.testing.expect(s.cookie.parseHttpDate("Thu, 31 Apr 2026 00:00:00 GMT") == null);
    try std.testing.expect(s.cookie.parseHttpDate("Thu, 29 Feb 2024 00:00:00 GMT") != null);

    // 6. Strict Max-Age parsing: malformed "+60" ignored so valid Expires applies.
    try std.testing.expectEqual(
        s.cookie.CookieSetResult.stored,
        try jar.setCookie("https://dates.test/", "d=1; Max-Age=+60; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/", t0, true),
    );
    const d_cookie = jar.cookies.items[jar.cookies.items.len - 1];
    try std.testing.expect(d_cookie.expires_epoch_s != null);

    // 7. Secure-aware per-host eviction: non-Secure cookie evicted before Secure cookies.
    _ = try jar.setCookie("https://evict.test/", "s1=1; Secure; Path=/", t0, true);
    _ = try jar.setCookie("https://evict.test/", "plain=2; Path=/", t0, true);
    _ = try jar.setCookie("https://evict.test/", "s2=3; Secure; Path=/", t0, true);
    // 4th cookie on evict.test (cap=3) must evict "plain" before "s1" or "s2".
    _ = try jar.setCookie("https://evict.test/", "s3=4; Secure; Path=/", t0, true);
    const evict_hdr = try jar.cookieHeaderAlloc(allocator, "https://evict.test/", t0, .{});
    defer allocator.free(evict_hdr);
    try std.testing.expect(std.mem.indexOf(u8, evict_hdr, "plain=2") == null);
    try std.testing.expect(std.mem.indexOf(u8, evict_hdr, "s1=1") != null);
    try std.testing.expect(std.mem.indexOf(u8, evict_hdr, "s2=3") != null);
    try std.testing.expect(std.mem.indexOf(u8, evict_hdr, "s3=4") != null);

    // 8. Deterministic canonical serialization is reproducible.
    const ser1 = try jar.serializeDeterministicAlloc(allocator, t0);
    defer allocator.free(ser1);
    const ser2 = try jar.serializeDeterministicAlloc(allocator, t0);
    defer allocator.free(ser2);
    try std.testing.expectEqualStrings(ser1, ser2);
    try std.testing.expect(std.mem.indexOf(u8, ser1, "__HOST-tok=ok") != null);
}
