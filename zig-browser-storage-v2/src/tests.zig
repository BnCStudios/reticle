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

// ============================================================================
// Web Storage Hardening: Strict Quotas, No Zombie Buckets, Cross-Context Events
// ============================================================================

test "Web Storage cross-context StorageEvent notifications and strict byte quota atomicity" {
    const allocator = std.testing.allocator;
    var mgr = s.StorageManager.init(allocator, .{
        .max_bytes_per_origin = 20,
        .max_origins = 2,
        .max_subscribers = 8,
        .max_events_per_subscriber = 4,
    });
    defer mgr.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://other.example.com");
    defer o2.deinit(allocator);

    // Subscribe 3 contexts: ctx 10 & 20 on (local, o1), ctx 30 on (session, o1), ctx 40 on (local, o2).
    try mgr.subscribeContext(10, .local, &o1);
    try mgr.subscribeContext(20, .local, &o1);
    try mgr.subscribeContext(30, .session, &o1);
    try mgr.subscribeContext(40, .local, &o2);

    // Oversized initial write to a brand-new origin fails with QuotaExceededError without
    // creating a zombie empty bucket (so max_origins=2 still allows 2 real origins later).
    try std.testing.expectError(
        error.QuotaExceededError,
        mgr.setItemInContext(.local, &o1, "huge", "01234567890123456789", 10, "https://app.example.com/a"),
    );
    try std.testing.expectEqual(@as(usize, 0), try mgr.usedBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 20), try mgr.remainingBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(20));

    // Context 10 writes "k"="v1" (3 bytes). Context 20 receives event; 10, 30, 40 do NOT.
    try mgr.setItemInContext(.local, &o1, "k", "v1", 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 17), try mgr.remainingBytes(.local, &o1));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(10));
    try std.testing.expectEqual(@as(usize, 1), mgr.pendingEventsForContext(20));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(30));
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(40));

    // No-op write (identical value) emits zero events.
    try mgr.setItemInContext(.local, &o1, "k", "v1", 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 1), mgr.pendingEventsForContext(20));

    // Update from ctx 10 -> ctx 20 receives old_value="v1", new_value="v2", url preserved.
    try mgr.setItemInContext(.local, &o1, "k", "v2", 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 2), mgr.pendingEventsForContext(20));

    var ev1 = mgr.popEventForContext(20).?;
    defer ev1.deinit(allocator);
    try std.testing.expectEqualStrings("k", ev1.key.?);
    try std.testing.expect(ev1.old_value == null);
    try std.testing.expectEqualStrings("v1", ev1.new_value.?);
    try std.testing.expectEqualStrings("https://app.example.com/tab1", ev1.url.?);
    try std.testing.expectEqual(@as(u64, 10), ev1.source_context_id);

    var ev2 = mgr.popEventForContext(20).?;
    defer ev2.deinit(allocator);
    try std.testing.expectEqualStrings("v1", ev2.old_value.?);
    try std.testing.expectEqualStrings("v2", ev2.new_value.?);

    // Unsubscribe ctx 20 -> no further notifications delivered.
    mgr.unsubscribeContext(20);
    try mgr.clearInContext(.local, &o1, 10, "https://app.example.com/tab1");
    try std.testing.expectEqual(@as(usize, 0), mgr.pendingEventsForContext(20));
    try std.testing.expectEqual(@as(usize, 0), try mgr.usedBytes(.local, &o1));
}

// ============================================================================
// RFC 6265bis CookieJar Hardening
// ============================================================================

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

// ============================================================================
// Bounded CacheStorage
// ============================================================================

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

// ============================================================================
// Bounded Transactional IndexedDB-lite
// ============================================================================

test "IndexedDB-lite: versionchange, keyPath, autoIncrement, secondary indexes, IDBKeyRange, cursors, and atomic rollback" {
    const allocator = std.testing.allocator;
    var idb = s.IdbFactory.init(allocator, .{ .max_bytes_per_origin = 8192 });
    defer idb.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://other.example.com");
    defer o2.deinit(allocator);
    var opaque_o = try s.Origin.fromUrl(allocator, "about:blank");
    defer opaque_o.deinit(allocator);

    const NoopUpgrade = struct {
        fn run(_: @This(), _: *s.IdbTransaction, _: u64, _: u64) s.indexeddb.IdbError!void {}
    };

    // Opaque origin & invalid version 0 rejected.
    try std.testing.expectError(error.SecurityError, idb.open(&opaque_o, "db", 1, NoopUpgrade{}, NoopUpgrade.run));
    try std.testing.expectError(error.InvalidVersion, idb.open(&o1, "db", 0, NoopUpgrade{}, NoopUpgrade.run));

    // 1. Open v1 with versionchange creating stores + secondary indexes.
    const V1Upgrade = struct {
        fn run(_: @This(), tx: *s.IdbTransaction, old_v: u64, new_v: u64) s.indexeddb.IdbError!void {
            std.debug.assert(old_v == 0 and new_v == 1);
            try tx.createObjectStore("users", .{ .key_path = "id", .auto_increment = true });
            try tx.createIndex("users", "by_email", "profile.email", .{ .unique = true });
            try tx.createIndex("users", "by_tag", "tags", .{ .multi_entry = true });
        }
    };
    const ver1 = try idb.open(&o1, "appdb", 1, V1Upgrade{}, V1Upgrade.run);
    try std.testing.expectEqual(@as(u64, 1), ver1);

    // Downgrade fails with VersionError.
    // Open v2 with an intentional abort rolls back completely (stays v1).
    const AbortingUpgrade = struct {
        fn run(_: @This(), tx: *s.IdbTransaction, _: u64, _: u64) s.indexeddb.IdbError!void {
            try tx.createObjectStore("temp_store", .{});
            tx.abort();
        }
    };
    try std.testing.expectError(error.AbortError, idb.open(&o1, "appdb", 2, AbortingUpgrade{}, AbortingUpgrade.run));
    const dbs_after_abort = try idb.databases(allocator, &o1);
    defer {
        for (dbs_after_abort) |*d| d.deinit(allocator);
        allocator.free(dbs_after_abort);
    }
    try std.testing.expectEqual(@as(usize, 1), dbs_after_abort.len);
    try std.testing.expectEqual(@as(u64, 1), dbs_after_abort[0].version);

    // 2. Readwrite transaction: add with keyPath + autoIncrement + unique/multiEntry indexes.
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readwrite);
        defer tx.deinit();

        // Explicit keyPath value (id=10) advances autoIncrement to 11.
        var k1 = try tx.add(allocator, "users", "{\"id\":10,\"profile\":{\"email\":\"alice@test\"},\"tags\":[\"eng\",\"zig\"]}", null);
        defer k1.deinit(allocator);
        try std.testing.expectEqual(@as(f64, 10.0), k1.number);

        // Missing id -> autoIncrement assigns 11.
        var k2 = try tx.add(allocator, "users", "{\"profile\":{\"email\":\"bob@test\"},\"tags\":[\"zig\",\"ops\"]}", null);
        defer k2.deinit(allocator);
        try std.testing.expectEqual(@as(f64, 11.0), k2.number);

        // Explicit id=5 (smaller than 11) stays 5.
        var k3 = try tx.add(allocator, "users", "{\"id\":5,\"profile\":{\"email\":\"carol@test\"},\"tags\":[\"design\"]}", null);
        defer k3.deinit(allocator);
        try std.testing.expectEqual(@as(f64, 5.0), k3.number);

        // Duplicate primary key fails with ConstraintError.
        try std.testing.expectError(
            error.ConstraintError,
            tx.add(allocator, "users", "{\"id\":10,\"profile\":{\"email\":\"dup@test\"}}", null),
        );
        // Duplicate unique index fails with ConstraintError.
        try std.testing.expectError(
            error.ConstraintError,
            tx.add(allocator, "users", "{\"id\":20,\"profile\":{\"email\":\"alice@test\"}}", null),
        );

        try tx.commit();
        // Post-commit operations fail with TransactionInactiveError.
        try std.testing.expectError(error.TransactionInactiveError, tx.count("users", null));
    }

    // 3. Readonly transaction: range queries, secondary indexes, cursors, and write rejection.
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readonly);
        defer tx.deinit();

        try std.testing.expectEqual(@as(usize, 3), try tx.count("users", null));
        try std.testing.expectError(error.ReadOnlyError, tx.clear("users"));

        // IDBKeyRange.bound(5, 11, true, false) -> (5, 11] => keys 10 and 11.
        const rng = try s.IdbKeyRange.bound(.{ .number = 5 }, .{ .number = 11 }, true, false);
        const ranged = try tx.getAll(allocator, "users", rng, null);
        defer {
            for (ranged) |*r| r.deinit(allocator);
            allocator.free(ranged);
        }
        try std.testing.expectEqual(@as(usize, 2), ranged.len);
        try std.testing.expectEqual(@as(f64, 10.0), ranged[0].key.number);
        try std.testing.expectEqual(@as(f64, 11.0), ranged[1].key.number);

        // Invalid range (lower > upper, or equal with open=true) rejected with DataError.
        try std.testing.expectError(error.DataError, s.IdbKeyRange.bound(.{ .number = 10 }, .{ .number = 5 }, false, false));
        try std.testing.expectError(error.DataError, s.IdbKeyRange.bound(.{ .number = 5 }, .{ .number = 5 }, true, false));

        // Unique secondary index lookup.
        const alice_json = (try tx.indexGet(allocator, "users", "by_email", try s.IdbKeyRange.only(.{ .string = "alice@test" }))).?;
        defer allocator.free(alice_json);
        try std.testing.expect(std.mem.indexOf(u8, alice_json, "\"id\":10") != null);

        // multiEntry secondary index lookup for tag "zig" -> matches 10 and 11.
        const zig_users = try tx.indexGetAll(allocator, "users", "by_tag", try s.IdbKeyRange.only(.{ .string = "zig" }), null);
        defer {
            for (zig_users) |*r| r.deinit(allocator);
            allocator.free(zig_users);
        }
        try std.testing.expectEqual(@as(usize, 2), zig_users.len);

        // Reverse cursor (.prev) yields keys 11, 10, 5.
        const rev = try tx.openCursor(allocator, "users", null, .prev);
        defer {
            for (rev) |*r| r.deinit(allocator);
            allocator.free(rev);
        }
        try std.testing.expectEqual(@as(usize, 3), rev.len);
        try std.testing.expectEqual(@as(f64, 11.0), rev[0].key.number);
        try std.testing.expectEqual(@as(f64, 10.0), rev[1].key.number);
        try std.testing.expectEqual(@as(f64, 5.0), rev[2].key.number);
    }

    // 4. Atomic rollback on aborted readwrite transaction: mutations disappear completely.
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readwrite);
        defer tx.deinit();

        var k_tmp = try tx.add(allocator, "users", "{\"id\":99,\"profile\":{\"email\":\"ghost@test\"}}", null);
        k_tmp.deinit(allocator);
        _ = try tx.deleteKey("users", .{ .number = 5 });
        try std.testing.expectEqual(@as(usize, 3), try tx.count("users", null));
        // Explicitly abort (also happens automatically on deinit without commit).
        tx.abort();
    }
    {
        var tx = try idb.beginTransaction(&o1, "appdb", &.{"users"}, .readonly);
        defer tx.deinit();
        try std.testing.expect((try tx.getByKey(allocator, "users", .{ .number = 99 })) == null);
        const carol = (try tx.getByKey(allocator, "users", .{ .number = 5 })).?;
        defer allocator.free(carol);
        try std.testing.expect(std.mem.indexOf(u8, carol, "carol@test") != null);
    }

    // 5. Origin isolation: o2 cannot see o1's database.
    try std.testing.expectError(error.NotFoundError, idb.beginTransaction(&o2, "appdb", &.{"users"}, .readonly));
    try std.testing.expect(try idb.deleteDatabase(&o1, "appdb"));
    try std.testing.expectEqual(@as(usize, 0), try idb.usedBytes(&o1));
}

// ============================================================================
// FailingAllocator OOM Sweeps Across All New & Hardened Subsystems
// ============================================================================

test "FailingAllocator OOM sweep: cross-context Web Storage, RFC 6265bis CookieJar, CacheStorage, and transactional IndexedDB" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: std.mem.Allocator) !void {
            var o1 = try s.Origin.fromUrl(allocator, "https://oom.example.com");
            defer o1.deinit(allocator);

            // 1. Cross-context Web Storage
            var sm = s.StorageManager.init(allocator, .{ .max_bytes_per_origin = 256 });
            defer sm.deinit();
            try sm.subscribeContext(1, .local, &o1);
            try sm.subscribeContext(2, .local, &o1);
            try sm.setItemInContext(.local, &o1, "k1", "val1", 1, "https://oom.example.com/");
            try sm.setItemInContext(.local, &o1, "k1", "val2", 1, "https://oom.example.com/");
            while (sm.popEventForContext(2)) |ev_val| {
                var ev = ev_val;
                ev.deinit(allocator);
            }

            // 2. Hardened CookieJar
            var jar = s.CookieJar.init(allocator, .{ .max_cookies_per_host = 2 });
            defer jar.deinit();
            _ = try jar.setCookie("https://oom.example.com/", "__Host-a=1; Secure; Path=/; Max-Age=120", 1_760_000_000, true);
            _ = try jar.setCookie("https://oom.example.com/", "b=2; Path=/", 1_760_000_000, true);
            const ser = try jar.serializeDeterministicAlloc(allocator, 1_760_000_010);
            allocator.free(ser);

            // 3. CacheStorage
            var cs = s.CacheStorage.init(allocator, .{ .max_bytes_per_origin = 1024 });
            defer cs.deinit();
            const ch = try cs.open(&o1, "v1");
            try ch.put(
                .{ .url = "https://oom.example.com/a", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} },
                .{ .body = "hello", .headers = &.{.{ .name = "Vary", .value = "Accept-Encoding" }} },
            );
            if (try ch.match(allocator, .{ .url = "https://oom.example.com/a", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} }, .{})) |m_val| {
                var m = m_val;
                m.deinit(allocator);
            }
            _ = try ch.delete(.{ .url = "https://oom.example.com/a", .headers = &.{.{ .name = "Accept-Encoding", .value = "gzip" }} }, .{});

            // 4. Transactional IndexedDB-lite (upgrade + commit + rollback)
            var idb = s.IdbFactory.init(allocator, .{ .max_bytes_per_origin = 4096 });
            defer idb.deinit();
            const Up = struct {
                fn f(_: @This(), tx: *s.IdbTransaction, _: u64, _: u64) s.indexeddb.IdbError!void {
                    try tx.createObjectStore("items", .{ .key_path = "id", .auto_increment = true });
                    try tx.createIndex("items", "by_name", "name", .{ .unique = true });
                }
            };
            _ = try idb.open(&o1, "db", 1, Up{}, Up.f);
            {
                var tx = try idb.beginTransaction(&o1, "db", &.{"items"}, .readwrite);
                defer tx.deinit();
                var k = try tx.add(allocator, "items", "{\"id\":1,\"name\":\"one\"}", null);
                k.deinit(allocator);
                try tx.commit();
            }
            {
                var tx = try idb.beginTransaction(&o1, "db", &.{"items"}, .readwrite);
                defer tx.deinit();
                var k = try tx.add(allocator, "items", "{\"id\":2,\"name\":\"two\"}", null);
                k.deinit(allocator);
                tx.abort();
            }
        }
    }.run, .{});
}

test "CSP lists: all policies have to allow a request, and each that does not reports it" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    var list = s.policy.CspList.init(allocator);
    defer list.deinit();

    try list.addHeader("img-src 'self' https://cdn.test, script-src 'none', , unknown-directive x");
    try std.testing.expectEqual(@as(usize, 2), list.entries.items.len);
    try list.addMeta("frame-ancestors 'none'; img-src https://cdn.test , script-src 'none'", 10, false);
    try std.testing.expectEqual(@as(usize, 3), list.entries.items.len);

    // The policy of a <meta> covers what follows it.
    const own = "https://app.example.com/a.png";
    for ([_]u32{ 0, 10 }) |before| {
        list.position = before;
        try std.testing.expect(list.allows(.img_src, &origin, own, null));
    }
    list.position = 11;
    try std.testing.expect(!try list.enforce(.img_src, &origin, own, null, null));
    try std.testing.expect(try list.enforce(.img_src, &origin, "https://cdn.test/a.png", null, null));
    try std.testing.expectEqual(@as(usize, 1), list.violations.items.len);
    try std.testing.expect(!try list.enforce(.img_src, &origin, "https://evil.test/a.png", null, null));
    try std.testing.expectEqual(@as(usize, 3), list.violations.items.len);

    try std.testing.expect(!list.allows(.script_src, &origin, null, null));
    // A <meta> cannot restrict framing, but a header can.
    try std.testing.expect(list.allows(.frame_ancestors, &origin, own, null));
    try list.addHeader("frame-ancestors 'none'");
    try std.testing.expect(!list.allows(.frame_ancestors, &origin, own, null));

    const Build = struct {
        fn run(alloc: std.mem.Allocator) !void {
            var built = s.policy.CspList.init(alloc);
            defer built.deinit();
            try built.addHeader("img-src https://cdn.test:8443/a, script-src 'nonce-abc'");
            try built.addMeta("frame-ancestors data:; img-src https://cdn.test", 1, true);
        }
    };
    try std.testing.checkAllAllocationFailures(allocator, Build.run, .{});
}

test "CSP 'self' covers WebSockets of the same host, and a scheme covers its secure version" {
    const allocator = std.testing.allocator;
    const cases = [_]struct { []const u8, []const u8, []const u8, bool }{
        .{ "'self'", "https://app.test/", "wss://app.test/ws", true },
        .{ "'self'", "https://app.test/", "ws://app.test/ws", false },
        .{ "'self'", "https://app.test/", "http://app.test/x", false },
        .{ "'self'", "https://app.test/", "wss://app.test:8443/ws", false },
        .{ "'self'", "https://app.test/", "wss://sub.app.test/ws", false },
        .{ "'self'", "http://app.test/", "ws://app.test/ws", true },
        .{ "'self'", "http://app.test/", "wss://app.test/ws", true },
        .{ "'self'", "http://app.test:8931/", "ws://app.test:8931/ws", true },
        .{ "'self'", "http://app.test:8931/", "wss://app.test:8931/ws", true },
        .{ "'self'", "http://app.test:8931/", "ws://app.test:9/ws", false },
        .{ "app.test:8931", "http://app.test:8931/", "ws://app.test:8931/ws", false },
        .{ "http://app.test:8931", "http://app.test:8931/", "ws://app.test:8931/ws", false },
        .{ "ws://app.test:8931", "http://app.test:8931/", "wss://app.test:8931/ws", true },
        .{ "ws:", "http://app.test/", "wss://other.test/ws", true },
        .{ "ws:", "http://app.test/", "http://app.test/x", false },
        .{ "wss:", "http://app.test/", "ws://app.test/ws", false },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s} on {s}: {s}\n", .{ case[0], case[1], case[2] });
        var origin = try s.Origin.fromUrl(allocator, case[1]);
        defer origin.deinit(allocator);
        const text = try std.mem.concat(allocator, u8, &.{ "connect-src ", case[0] });
        defer allocator.free(text);
        var csp = try s.CspPolicy.parse(allocator, text);
        defer csp.deinit();
        try std.testing.expectEqual(case[3], csp.allows(.connect_src, &origin, case[2], null));
    }
}

test "CSP directives fall back to the more general one, except form-action" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    const cases = [_]struct { []const u8, s.CspDirective, bool }{
        .{ "default-src 'none'", .script_src_elem, false },
        .{ "default-src 'none'; script-src 'self'", .script_src_elem, true },
        .{ "script-src 'self'; script-src-elem 'none'", .script_src_elem, false },
        .{ "script-src 'self'; script-src-elem 'none'", .script_src, true },
        .{ "script-src 'none'; Script-Src-Elem 'self'", .script_src_elem, true },
        .{ "style-src 'none'; script-src-elem 'self'", .style_src_elem, false },
        .{ "style-src 'none'; style-src-elem 'self'", .style_src_elem, true },
        .{ "default-src 'none'", .form_action, true },
        .{ "form-action 'none'", .form_action, false },
        .{ "form-action 'self'", .form_action, true },
    };
    for (cases) |case| {
        var csp = try s.CspPolicy.parse(allocator, case[0]);
        defer csp.deinit();
        try std.testing.expectEqual(case[2], csp.allows(case[1], &origin, "https://app.example.com/x", null));
    }
}

test "CSP inline sources: nonces, hashes and 'strict-dynamic' turn 'unsafe-inline' off" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    const text = "console.log('ran')";
    const sha256 = "'sha256-qwQmtFAWfhoZmFFtfI5A/ayUGESTJnPhDUYpggSf/dQ='";
    const other = "'sha256-AAAAtFAWfhoZmFFtfI5A/ayUGESTJnPhDUYpggSf/dQ='";
    const cases = [_]struct { []const u8, bool }{
        .{ "script-src 'unsafe-inline'", true },
        .{ "script-src " ++ sha256, true },
        .{ "default-src 'self' " ++ other ++ " " ++ sha256, true },
        // The URL alphabet of base64 means the same.
        .{ "script-src 'SHA256-qwQmtFAWfhoZmFFtfI5A_ayUGESTJnPhDUYpggSf_dQ='", true },
        .{ "script-src 'sha384-fi53qe5gNX7LQ9hxnmsqVOddOtYbyq/XdX7rOqbDqX9JVK/Bx4h1GfHf9/lix5y2'", true },
        .{ "script-src 'sha512-DSfb2CRVkLIvE2rLOUcCdvKBiBcOCG+izdXFBiIUXmUwIGg7xZOxCBgZ2nR1FYeZSdNj0f/5JJgpEAS8jM4GdA=='", true },
        .{ "script-src 'sha512-qwQmtFAWfhoZmFFtfI5A/ayUGESTJnPhDUYpggSf/dQ='", false },
        .{ "script-src 'unsafe-inline' " ++ other, false },
        .{ "script-src 'unsafe-inline' 'sha256-short'", false },
        .{ "script-src 'unsafe-inline' 'nonce-a'", false },
        .{ "script-src 'unsafe-inline' 'strict-dynamic'", false },
        .{ "script-src 'strict-dynamic' " ++ sha256, true },
        // Not a hash source, so it is ignored.
        .{ "script-src 'unsafe-inline' 'sha256-a b' 'sha1-abcd' 'sha256-'", true },
    };
    for (cases) |case| {
        errdefer std.debug.print("policy: {s}\n", .{case[0]});
        var csp = try s.CspPolicy.parse(allocator, case[0]);
        defer csp.deinit();
        try std.testing.expectEqual(case[1], csp.allowsInline(.script_src_elem, null, text));
        try std.testing.expect(!csp.allowsInline(.script_src_elem, null, "other") or std.mem.indexOf(u8, case[0], "sha256-q") == null);
    }

    var style = try s.CspPolicy.parse(allocator, "style-src 'unsafe-inline' 'strict-dynamic'; script-src 'self' 'nonce-a' 'strict-dynamic'");
    defer style.deinit();
    try std.testing.expect(style.allowsInline(.style_src_elem, null, text));
    try std.testing.expect(!style.allows(.script_src_elem, &origin, "https://app.example.com/a.js", null));
    try std.testing.expect(style.allows(.script_src_elem, &origin, "https://app.example.com/a.js", "a"));

    const many = "script-src 'unsafe-inline'" ++ comptime manyHosts();
    try std.testing.expectError(error.PolicyTooLarge, s.CspPolicy.parse(allocator, many ++ " " ++ other));
    const Build = struct {
        fn run(alloc: std.mem.Allocator) !void {
            var built = try s.CspPolicy.parse(alloc, "script-src " ++ sha256 ++ " 'strict-dynamic'");
            built.deinit();
        }
    };
    try std.testing.checkAllAllocationFailures(allocator, Build.run, .{});
}

fn manyHosts() []const u8 {
    var text: []const u8 = "";
    for (0..128) |_| text = text ++ " a.test";
    return text;
}

test "CSP does not take missing memory for a forbidden URL" {
    const allocator = std.testing.allocator;
    var failing = std.testing.FailingAllocator.init(allocator, .{});
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    var csp = try s.CspPolicy.parse(failing.allocator(), "connect-src 'self'");
    defer csp.deinit();
    var list = s.policy.CspList.init(failing.allocator());
    defer list.deinit();
    try list.addHeader("connect-src 'self', connect-src https:");

    failing.fail_index = failing.alloc_index;
    const own = "https://app.example.com/stream";
    try std.testing.expect(csp.allows(.connect_src, &origin, own, null));
    try std.testing.expect(try csp.enforce(.connect_src, &origin, own, null));
    try std.testing.expect(list.allows(.connect_src, &origin, own, null));
    try std.testing.expect(try list.enforce(.connect_src, &origin, own, null, null));
    // What cannot be recorded is an error, and still not allowed.
    const other = "https://other.example.com/stream";
    try std.testing.expect(!csp.allows(.connect_src, &origin, other, null));
    try std.testing.expectError(error.OutOfMemory, csp.enforce(.connect_src, &origin, other, null));
    try std.testing.expectError(error.OutOfMemory, list.enforce(.connect_src, &origin, other, null, null));
    try std.testing.expectEqual(@as(usize, 0), csp.violations.items.len + list.violations.items.len);
}

test "CSP reads the longest URL there can be" {
    const allocator = std.testing.allocator;
    const host: [s.origin.max_host_bytes]u8 = @splat('h');
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    var csp = try s.CspPolicy.parse(allocator, "connect-src 'self' https://" ++ host);
    defer csp.deinit();
    var url: [s.origin.max_url_bytes + 1]u8 = @splat('p');
    const start = "https://" ++ host ++ "/";
    @memcpy(url[0..start.len], start);
    try std.testing.expect(csp.allows(.connect_src, &origin, url[0..s.origin.max_url_bytes], null));
    try std.testing.expect(!csp.allows(.connect_src, &origin, &url, null));
    // The longest scheme, without a host.
    url[s.origin.max_scheme_bytes] = ':';
    try std.testing.expect(!csp.allows(.connect_src, &origin, url[0..s.origin.max_url_bytes], null));
}

test "CSP drops a source that it cannot read and frees it" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    var csp = try s.CspPolicy.parse(allocator, "img-src https://cdn.test:port https://:443 https:// HTTPS://CDN.test:8443/a");
    defer csp.deinit();
    try std.testing.expect(csp.allows(.img_src, &origin, "https://cdn.test:8443/a", null));
    try std.testing.expect(!csp.allows(.img_src, &origin, "https://cdn.test/a", null));
}
