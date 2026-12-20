//! WPT-style Storage, Origin Isolation & Security Boundaries conformance suite.

const std = @import("std");
const s = @import("storage_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn testOriginRfc6454AndSameSite(allocator: std.mem.Allocator) !void {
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
    try expectStr("https://app.example.com", ser1);

    const ser_op = try o_opaque1.serialize(allocator);
    defer allocator.free(ser_op);
    try expectStr("null", ser_op);

    try expect(o1.isSameOrigin(&o2));
    try expect(!o1.isSameOrigin(&o3));
    try expect(o1.isSameSite(&o3));
    try expect(!o3.isSameSite(&o4));

    try expect(o_uk1.isSameSite(&o_uk2));
    try expect(!o_uk1.isSameSite(&o_uk3));

    try expect(!o_opaque1.isSameOrigin(&o_opaque2));
    try expect(!o_opaque1.isSameSite(&o_opaque2));
}

fn testCorsPreflightAndCredentials(allocator: std.mem.Allocator) !void {
    var req_origin = try s.Origin.fromUrl(allocator, "https://app.example.com");
    defer req_origin.deinit(allocator);
    var target_origin = try s.Origin.fromUrl(allocator, "https://api.other.test");
    defer target_origin.deinit(allocator);

    const simple_req = s.CorsRequest{
        .request_origin = &req_origin,
        .target_origin = &target_origin,
        .method = "GET",
        .credentials = false,
    };
    try expect(!s.policy.needsPreflight(simple_req));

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
    try expect(s.policy.needsPreflight(cred_req));

    // Fail-closed: wildcard '*' with credentials must be rejected on both preflight and actual response.
    const d_wild_preflight = try s.policy.validatePreflightResponse(allocator, cred_req, .{
        .allow_origin = "*",
        .allow_credentials = "true",
        .allow_methods = "PUT",
        .allow_headers = "X-Token",
    });
    try expect(!d_wild_preflight.allowed);
    try expectEq(s.policy.CorsRejectReason, .wildcard_with_credentials, d_wild_preflight.reason);

    const d_wild_actual = try s.policy.validateActualResponse(allocator, cred_req, .{
        .allow_origin = "*",
        .allow_credentials = "true",
    });
    try expect(!d_wild_actual.allowed);
    try expectEq(s.policy.CorsRejectReason, .wildcard_with_credentials, d_wild_actual.reason);

    // Exact origin + credentials + methods + headers succeeds with clamped max-age.
    const d_ok = try s.policy.validatePreflightResponse(allocator, cred_req, .{
        .allow_origin = "https://app.example.com",
        .allow_credentials = "true",
        .allow_methods = "GET, PUT, DELETE",
        .allow_headers = "content-type, x-token",
        .max_age = "999999",
    });
    try expect(d_ok.allowed);
    try expectEq(u32, s.policy.max_preflight_cache_seconds, d_ok.max_age_seconds);

    // Missing allowed header fails closed.
    const d_bad_hdr = try s.policy.validatePreflightResponse(allocator, cred_req, .{
        .allow_origin = "https://app.example.com",
        .allow_credentials = "true",
        .allow_methods = "PUT",
        .allow_headers = "Content-Type",
    });
    try expect(!d_bad_hdr.allowed);
    try expectEq(s.policy.CorsRejectReason, .header_not_allowed, d_bad_hdr.reason);
}

fn testCspEnforcementAndViolations(allocator: std.mem.Allocator) !void {
    var doc_origin = try s.Origin.fromUrl(allocator, "https://app.example.com/index.html");
    defer doc_origin.deinit(allocator);

    var csp = try s.CspPolicy.parse(
        allocator,
        "default-src 'self'; script-src 'nonce-xyz123' https://cdn.example.com; img-src 'self' data: *.images.test; style-src 'unsafe-inline' 'self'; frame-ancestors 'none'",
    );
    defer csp.deinit();

    try expect(csp.allows(.script_src, &doc_origin, null, "xyz123"));
    try expect(!csp.allows(.script_src, &doc_origin, null, "wrong"));
    try expect(!csp.allows(.script_src, &doc_origin, null, null));
    try expect(csp.allows(.script_src, &doc_origin, "https://cdn.example.com/app.js", null));
    try expect(!try csp.enforce(.script_src, &doc_origin, "https://evil.test/xss.js", null));

    try expect(csp.allows(.style_src, &doc_origin, null, null));
    try expect(csp.allows(.img_src, &doc_origin, "data:image/png;base64,AA==", null));
    try expect(csp.allows(.img_src, &doc_origin, "https://s1.images.test/a.png", null));
    try expect(!csp.allows(.img_src, &doc_origin, "https://images.test/a.png", null));

    // connect-src falls back to default-src 'self'.
    try expect(csp.allows(.connect_src, &doc_origin, "https://app.example.com/api", null));
    try expect(!try csp.enforce(.connect_src, &doc_origin, "https://other.test/api", null));

    // frame-ancestors 'none' blocks even same-origin framing.
    try expect(!try csp.enforce(.frame_ancestors, &doc_origin, "https://app.example.com/", null));

    try expectEq(usize, 3, csp.violations.items.len);
    try expectEq(s.CspDirective, .script_src, csp.violations.items[0].directive);
    try expectStr("https://evil.test/xss.js", csp.violations.items[0].blocked_uri);
}

fn testCookiesPrefixesHttpOnlySameSite(allocator: std.mem.Allocator) !void {
    var jar = s.CookieJar.init(allocator, .{ .max_cookies_global = 16, .max_cookies_per_host = 4 });
    defer jar.deinit();

    const t0: i64 = 1_760_000_000;

    // __Host- prefix invariants: no Domain, Path=/, Secure scheme.
    try expectEq(
        s.cookie.CookieSetResult,
        .rejected_prefix_invariant,
        try jar.setCookie("https://app.example.com/", "__Host-sid=1; Secure; Path=/; Domain=example.com", t0, true),
    );
    try expectEq(
        s.cookie.CookieSetResult,
        .rejected_prefix_invariant,
        try jar.setCookie("http://app.example.com/", "__Host-sid=1; Secure; Path=/", t0, true),
    );
    try expectEq(
        s.cookie.CookieSetResult,
        .stored,
        try jar.setCookie("https://app.example.com/", "__Host-sid=secret; Secure; HttpOnly; Path=/; Max-Age=60; SameSite=Strict", t0, true),
    );

    // Public suffix domain rejected.
    try expectEq(
        s.cookie.CookieSetResult,
        .rejected_domain,
        try jar.setCookie("https://shop.co.uk/", "x=1; Domain=co.uk", t0, true),
    );

    // Script cannot overwrite an existing HttpOnly cookie.
    try expectEq(
        s.cookie.CookieSetResult,
        .rejected_httponly_from_script,
        try jar.setCookie("https://app.example.com/", "__Host-sid=hijacked; Secure; Path=/", t0, false),
    );

    try expectEq(
        s.cookie.CookieSetResult,
        .stored,
        try jar.setCookie("https://app.example.com/", "theme=dark; Path=/; Max-Age=300", t0, false),
    );

    // document.cookie hides HttpOnly cookie.
    const js_hdr = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 10, .{
        .is_http_api = false,
        .is_same_site = true,
    });
    defer allocator.free(js_hdr);
    try expectStr("theme=dark", js_hdr);

    // Cross-site subresource omits SameSite=Strict and SameSite=Lax cookies.
    const xsite_hdr = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 10, .{
        .is_http_api = true,
        .is_same_site = false,
        .is_top_level_navigation = false,
    });
    defer allocator.free(xsite_hdr);
    try expectStr("", xsite_hdr);

    // Virtual-clock expiration removes __Host-sid after Max-Age=60.
    const after_exp = try jar.cookieHeaderAlloc(allocator, "https://app.example.com/dash", t0 + 61, .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer allocator.free(after_exp);
    try expectStr("theme=dark", after_exp);
}

fn testWebStorageIsolationAndSnapshot(allocator: std.mem.Allocator) !void {
    var prof = s.ProfileSnapshot.init(allocator, .{}, .{ .max_bytes_per_origin = 32 });
    defer prof.deinit();

    var o1 = try s.Origin.fromUrl(allocator, "https://a.example.com");
    defer o1.deinit(allocator);
    var o2 = try s.Origin.fromUrl(allocator, "https://b.example.com");
    defer o2.deinit(allocator);
    var opaque_o = try s.Origin.fromUrl(allocator, "about:blank");
    defer opaque_o.deinit(allocator);

    // Opaque origin fails closed with SecurityError.
    if (prof.storage.setItem(.local, &opaque_o, "k", "v")) |_| {
        return error.ExpectedSecurityError;
    } else |err| {
        try expectEq(anyerror, error.SecurityError, err);
    }

    // Origin & area isolation + quota enforcement without mutating existing state.
    try prof.storage.setItem(.local, &o1, "token", "tok_42");
    try prof.storage.setItem(.session, &o1, "ephemeral", "gone");
    try expect((try prof.storage.getItem(.local, &o2, "token")) == null);
    try expect((try prof.storage.getItem(.session, &o1, "token")) == null);

    if (prof.storage.setItem(.local, &o1, "big", "012345678901234567890123456789")) |_| {
        return error.ExpectedQuotaExceeded;
    } else |err| {
        try expectEq(anyerror, error.QuotaExceededError, err);
    }
    try expectEq(usize, 1, try prof.storage.length(.local, &o1));

    // Deterministic ProfileSnapshot round-trip excludes sessionStorage and rejects corruption.
    const t0: i64 = 1_760_000_000;
    _ = try prof.cookies.setCookie("https://a.example.com/", "persist=yes; Secure; Path=/; Max-Age=3600", t0, true);
    _ = try prof.cookies.setCookie("https://a.example.com/", "temp=ephemeral; Path=/", t0, true);
    try prof.setPermission("https://a.example.com", "notifications", .granted);

    const blob1 = try prof.serialize(allocator);
    defer allocator.free(blob1);
    const blob2 = try prof.serialize(allocator);
    defer allocator.free(blob2);
    try expect(std.mem.eql(u8, blob1, blob2));

    var restored = try s.ProfileSnapshot.deserialize(allocator, blob1, .{}, .{ .max_bytes_per_origin = 32 });
    defer restored.deinit();
    try expectEq(usize, 1, restored.cookies.count());
    try expectStr("tok_42", (try restored.storage.getItem(.local, &o1, "token")).?);
    try expect((try restored.storage.getItem(.session, &o1, "ephemeral")) == null);
    try expectEq(s.PermissionState, .granted, restored.getPermission("https://a.example.com", "notifications"));

    // Bit-flip corruption must fail closed with ChecksumMismatch.
    const flipped = try allocator.dupe(u8, blob1);
    defer allocator.free(flipped);
    flipped[flipped.len - 1] ^= 0x01;
    if (s.ProfileSnapshot.deserialize(allocator, flipped, .{}, .{ .max_bytes_per_origin = 32 })) |bad| {
        var tmp = bad;
        tmp.deinit();
        return error.ExpectedChecksumMismatch;
    } else |err| {
        try expectEq(anyerror, error.ChecksumMismatch, err);
    }
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .storage_security,
        .id = "storage/origin-rfc6454-and-same-site",
        .upstream_path = "wpt/html/browsers/origin/relaxing-the-same-origin-restriction/document_domain_setter.html",
        .source_suite = .wpt,
        .name = "RFC 6454 origin normalization, schemeful same-site, public suffixes, and opaque origins",
        .run_fn = testOriginRfc6454AndSameSite,
    },
    .{
        .subsystem = .storage_security,
        .id = "storage/cors-preflight-and-credentials",
        .upstream_path = "wpt/fetch/api/cors/cors-preflight-status.any.js",
        .source_suite = .wpt,
        .name = "CORS preflight rules, wildcard+credentials fail-closed rejection, and max-age clamp",
        .run_fn = testCorsPreflightAndCredentials,
    },
    .{
        .subsystem = .storage_security,
        .id = "storage/csp-enforcement-and-violations",
        .upstream_path = "wpt/content-security-policy/script-src/script-src-blocked.html",
        .source_suite = .wpt,
        .name = "CSP nonce/self/wildcard/none enforcement, default-src fallback, and violation log",
        .run_fn = testCspEnforcementAndViolations,
    },
    .{
        .subsystem = .storage_security,
        .id = "storage/cookies-prefixes-httponly-samesite",
        .upstream_path = "wpt/cookies/prefix/__secure.header.https.html",
        .source_suite = .wpt,
        .name = "RFC 6265 __Host- prefix, HttpOnly script isolation, SameSite, and virtual-clock expiry",
        .run_fn = testCookiesPrefixesHttpOnlySameSite,
    },
    .{
        .subsystem = .storage_security,
        .id = "storage/webstorage-isolation-and-snapshot",
        .upstream_path = "wpt/webstorage/storage_local_setitem_quotaexceedederr.window.js",
        .source_suite = .wpt,
        .name = "Origin-partitioned web storage quotas, opaque SecurityError, and snapshot integrity",
        .run_fn = testWebStorageIsolationAndSnapshot,
    },
};
