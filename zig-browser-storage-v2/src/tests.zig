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

test "CORS preflight and actual response validation including wildcard+credentials rejection" {
    const allocator = std.testing.allocator;

    var req_origin = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer req_origin.deinit(allocator);
    var target_origin = try s.Origin.fromUrl(allocator, "https://api.other.test");
    defer target_origin.deinit(allocator);

    // Simple GET without custom headers does not need preflight.
    const simple_req = s.CorsRequest{
        .request_origin = &req_origin,
        .target_origin = &target_origin,
        .method = "GET",
        .credentials = false,
    };
    try std.testing.expect(!s.policy.needsPreflight(simple_req));

    // PUT with X-Token needs preflight.
    const custom_headers = [_]s.policy.HeaderPair{
        .{ .name = "X-Token", .value = "abc" },
    };
    const cred_req = s.CorsRequest{
        .request_origin = &req_origin,
        .target_origin = &target_origin,
        .method = "PUT",
        .credentials = true,
        .headers = &custom_headers,
    };
    try std.testing.expect(s.policy.needsPreflight(cred_req));

    // Fail-closed: wildcard '*' with credentials MUST be rejected.
    const d_wild_cred = try s.policy.validatePreflightResponse(allocator, cred_req, .{
        .allow_origin = "*",
        .allow_credentials = "true",
        .allow_methods = "PUT",
        .allow_headers = "X-Token",
    });
    try std.testing.expect(!d_wild_cred.allowed);
    try std.testing.expectEqual(s.policy.CorsRejectReason.wildcard_with_credentials, d_wild_cred.reason);

    const d_actual_wild = try s.policy.validateActualResponse(allocator, cred_req, .{
        .allow_origin = "*",
        .allow_credentials = "true",
    });
    try std.testing.expect(!d_actual_wild.allowed);
    try std.testing.expectEqual(s.policy.CorsRejectReason.wildcard_with_credentials, d_actual_wild.reason);

    // Exact origin + credentials + methods + headers succeeds with clamped max-age.
    const d_ok = try s.policy.validatePreflightResponse(allocator, cred_req, .{
        .allow_origin = "https://app.example.com",
        .allow_credentials = "true",
        .allow_methods = "GET, PUT, DELETE",
        .allow_headers = "content-type, x-token",
        .max_age = "999999",
    });
    try std.testing.expect(d_ok.allowed);
    try std.testing.expectEqual(s.policy.max_preflight_cache_seconds, d_ok.max_age_seconds);

    // Missing allowed header fails closed.
    const d_bad_hdr = try s.policy.validatePreflightResponse(allocator, cred_req, .{
        .allow_origin = "https://app.example.com",
        .allow_credentials = "true",
        .allow_methods = "PUT",
        .allow_headers = "Content-Type",
    });
    try std.testing.expect(!d_bad_hdr.allowed);
    try std.testing.expectEqual(s.policy.CorsRejectReason.header_not_allowed, d_bad_hdr.reason);
}

test "CSP parsing, 'none'/'self'/nonce enforcement, fallback, and violation reports" {
    const allocator = std.testing.allocator;

    var doc_origin = try s.Origin.fromUrl(allocator, "https://app.example.com/index.html");
    defer doc_origin.deinit(allocator);

    var csp = try s.CspPolicy.parse(
        allocator,
        "default-src 'self'; script-src 'nonce-xyz123' https://cdn.example.com; img-src 'self' data: *.images.test; style-src 'unsafe-inline' 'self'; frame-ancestors 'none'",
    );
    defer csp.deinit();

    // script-src: nonce allowed, inline without nonce blocked, external CDN allowed, evil blocked.
    try std.testing.expect(csp.allows(.script_src, &doc_origin, null, "xyz123"));
    try std.testing.expect(!csp.allows(.script_src, &doc_origin, null, "wrong"));
    try std.testing.expect(!csp.allows(.script_src, &doc_origin, null, null));
    try std.testing.expect(csp.allows(.script_src, &doc_origin, "https://cdn.example.com/app.js", null));
    try std.testing.expect(!try csp.enforce(.script_src, &doc_origin, "https://evil.test/xss.js", null));

    // style-src: unsafe-inline allowed when no nonce is present.
    try std.testing.expect(csp.allows(.style_src, &doc_origin, null, null));

    // img-src: data:, self, wildcard subdomain allowed; apex domain rejected.
    try std.testing.expect(csp.allows(.img_src, &doc_origin, "data:image/png;base64,AA==", null));
    try std.testing.expect(csp.allows(.img_src, &doc_origin, "https://s1.images.test/a.png", null));
    try std.testing.expect(!csp.allows(.img_src, &doc_origin, "https://images.test/a.png", null));

    // connect-src falls back to default-src 'self'.
    try std.testing.expect(csp.allows(.connect_src, &doc_origin, "https://app.example.com/api", null));
    try std.testing.expect(!try csp.enforce(.connect_src, &doc_origin, "https://other.test/api", null));

    // frame-ancestors 'none' blocks even same-origin.
    try std.testing.expect(!try csp.enforce(.frame_ancestors, &doc_origin, "https://app.example.com/", null));

    try std.testing.expectEqual(@as(usize, 3), csp.violations.items.len);
    try std.testing.expectEqual(s.CspDirective.script_src, csp.violations.items[0].directive);
    try std.testing.expectEqualStrings("https://evil.test/xss.js", csp.violations.items[0].blocked_uri);
}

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

test "Origin-partitioned localStorage/sessionStorage quotas and event log" {
    const allocator = std.testing.allocator;
    var mgr = s.StorageManager.init(allocator, .{ .max_bytes_per_origin = 32 });
    defer mgr.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://a.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://b.example.com");
    defer o2.deinit(allocator);
    var opaque_o = try s.Origin.fromUrl(allocator, "about:blank");
    defer opaque_o.deinit(allocator);

    // Opaque origin rejected with SecurityError.
    try std.testing.expectError(error.SecurityError, mgr.setItem(.local, &opaque_o, "k", "v"));

    // Set items within quota (16 bytes used).
    try mgr.setItem(.local, &o1, "user", "alice1234567");
    try std.testing.expectEqual(@as(usize, 1), try mgr.length(.local, &o1));
    try std.testing.expectEqualStrings("alice1234567", (try mgr.getItem(.local, &o1, "user")).?);
    try std.testing.expectEqualStrings("user", (try mgr.key(.local, &o1, 0)).?);

    // Origin isolation & area isolation.
    try std.testing.expect((try mgr.getItem(.local, &o2, "user")) == null);
    try std.testing.expect((try mgr.getItem(.session, &o1, "user")) == null);

    // Exceeding quota fails cleanly without mutating existing data.
    try std.testing.expectError(error.QuotaExceededError, mgr.setItem(.local, &o1, "big", "01234567890123456789"));
    try std.testing.expectEqual(@as(usize, 1), try mgr.length(.local, &o1));

    // Remove & clear generate events.
    try mgr.removeItem(.local, &o1, "user");
    try std.testing.expectEqual(@as(usize, 0), try mgr.length(.local, &o1));
    try std.testing.expectEqual(@as(usize, 0), try mgr.usedBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 2), mgr.eventCount());

    var ev1 = mgr.popEvent().?;
    defer ev1.deinit(allocator);
    try std.testing.expectEqualStrings("alice1234567", ev1.new_value.?);
    var ev2 = mgr.popEvent().?;
    defer ev2.deinit(allocator);
    try std.testing.expect(ev2.new_value == null);
    try std.testing.expectEqualStrings("alice1234567", ev2.old_value.?);
}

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

test "FailingAllocator OOM sweep produces zero leaks" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var prof = s.ProfileSnapshot.init(allocator, .{}, .{ .max_bytes_per_origin = 1024 });
            defer prof.deinit();

            var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
            defer o1.deinit(allocator);

            var csp = try s.CspPolicy.parse(allocator, "default-src 'self'; script-src 'nonce-abc'");
            defer csp.deinit();
            _ = try csp.enforce(.script_src, &o1, "https://evil.test/x.js", null);

            _ = try prof.cookies.setCookie("https://app.example.com/", "a=1; Secure; Path=/; Max-Age=100", 1_760_000_000, true);
            const hdr = try prof.cookies.cookieHeaderAlloc(allocator, "https://app.example.com/", 1_760_000_010, .{});
            allocator.free(hdr);

            try prof.storage.setItem(.local, &o1, "k", "v");
            try prof.setPermission("https://app.example.com", "camera", .denied);

            const blob = try prof.serialize(allocator);
            defer allocator.free(blob);
            var restored = try s.ProfileSnapshot.deserialize(allocator, blob, .{}, .{ .max_bytes_per_origin = 1024 });
            restored.deinit();
        }
    }.run, .{});
}
