const std = @import("std");
const s = @import("storage");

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

    // `*` covers any header except Authorization.
    for ([_]struct { []const u8, bool }{ .{ "X-Token", true }, .{ "Authorization", false } }) |case| {
        const headers = [_]s.policy.HeaderPair{.{ .name = case[0], .value = "abc" }};
        const decision = try s.policy.validatePreflightResponse(allocator, .{
            .request_origin = &req_origin,
            .target_origin = &target_origin,
            .method = "GET",
            .credentials = false,
            .headers = &headers,
        }, .{ .allow_origin = "*", .allow_headers = "*" });
        try std.testing.expectEqual(case[1], decision.allowed);
    }

    // Only a lower-case `true` allows credentials.
    const d_upper = try s.policy.validateActualResponse(allocator, cred_req, .{
        .allow_origin = "https://app.example.com",
        .allow_credentials = "TRUE",
    });
    try std.testing.expectEqual(s.policy.CorsRejectReason.missing_allow_credentials, d_upper.reason);
}

test "scripts of other origins read safe and exposed response headers, and never cookies" {
    const isExposed = s.policy.isExposedResponseHeader;
    for ([_]bool{ false, true }) |credentials| {
        try std.testing.expect(isExposed("Content-Type", null, credentials));
        try std.testing.expect(!isExposed("X-Request-Id", null, credentials));
        try std.testing.expect(!isExposed("X-Request-Id", "", credentials));
        try std.testing.expect(!isExposed("X-Request-Id", "X-Request, X-Request-Id-2", credentials));
        try std.testing.expect(isExposed("X-Request-Id", "ETag, x-request-id", credentials));
        for ([_][]const u8{ "*", "Set-Cookie, Set-Cookie2" }) |list| {
            try std.testing.expect(!isExposed("Set-Cookie", list, credentials));
            try std.testing.expect(!isExposed("set-cookie2", list, credentials));
        }
    }
    // With credentials, `*` is the name of a header.
    try std.testing.expect(isExposed("X-Request-Id", "*", false));
    try std.testing.expect(!isExposed("X-Request-Id", "*", true));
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
        .{ "default-src 'none'; script-src 'self'", .script_src_attr, true },
        .{ "script-src 'self'; script-src-attr 'none'", .script_src_attr, false },
        .{ "script-src 'self'; script-src-attr 'none'", .script_src_elem, true },
        .{ "script-src-elem 'none'", .script_src_attr, true },
        .{ "style-src 'none'; script-src-elem 'self'", .style_src_elem, false },
        .{ "style-src 'none'; style-src-elem 'self'", .style_src_elem, true },
        .{ "default-src 'none'", .form_action, true },
        .{ "style-src 'none'; style-src-elem 'self'", .style_src_attr, false },
        .{ "style-src 'none'; style-src-attr 'self'", .style_src_attr, true },
        .{ "default-src 'none'", .style_src_attr, false },
        .{ "style-src-attr 'none'", .style_src_elem, true },
        .{ "form-action 'none'", .form_action, false },
        .{ "form-action 'self'", .form_action, true },
    };
    for (cases) |case| {
        var csp = try s.CspPolicy.parse(allocator, case[0]);
        defer csp.deinit();
        try std.testing.expectEqual(case[2], csp.allows(case[1], &origin, "https://app.example.com/x", null));
    }
}

test "CSP and code from strings" {
    const allocator = std.testing.allocator;
    const cases = [_]struct { []const u8, bool }{
        .{ "img-src 'none'", true },
        .{ "script-src 'unsafe-eval'", true },
        .{ "script-src 'self' 'UNSAFE-EVAL'", true },
        .{ "default-src 'unsafe-eval'", true },
        .{ "default-src 'self'", false },
        .{ "script-src * 'unsafe-inline' 'strict-dynamic' 'nonce-a'", false },
        .{ "script-src 'none'", false },
        .{ "script-src", false },
        .{ "script-src 'wasm-unsafe-eval'", false },
        // Only the directive that applies counts.
        .{ "default-src 'unsafe-eval'; script-src 'self'", false },
        .{ "default-src 'none'; script-src 'unsafe-eval'", true },
        .{ "script-src-elem 'none'", true },
        .{ "script-src 'self'; script-src-elem 'unsafe-eval'", false },
    };
    for (cases) |case| {
        errdefer std.debug.print("policy: {s}\n", .{case[0]});
        var csp = try s.CspPolicy.parse(allocator, case[0]);
        defer csp.deinit();
        try std.testing.expectEqual(case[1], csp.allowsEval());
    }

    var inline_only = try s.CspPolicy.parse(allocator, "script-src 'unsafe-eval'");
    defer inline_only.deinit();
    try std.testing.expect(!inline_only.allowsInline(.script_src_elem, null, "text"));

    var list = s.policy.CspList.init(allocator);
    defer list.deinit();
    try std.testing.expect(try list.enforceEval());
    try list.addHeader("script-src 'unsafe-eval', script-src 'self', default-src 'self'");
    try std.testing.expect(!try list.enforceEval());
    try std.testing.expectEqual(2, list.violations.items.len);
    try std.testing.expectEqualStrings("eval", list.violations.items[0].blocked_uri);
    try std.testing.expectEqual(.script_src, list.violations.items[0].directive);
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

    const attributes = [_]struct { []const u8, bool }{
        .{ "style-src-attr 'unsafe-inline'", true },
        .{ "style-src-attr 'none'; style-src 'unsafe-inline'", false },
        .{ "style-src 'unsafe-inline'", true },
        .{ "default-src 'self'", false },
        .{ "style-src " ++ sha256, false },
        .{ "style-src 'unsafe-hashes' " ++ other, false },
        .{ "style-src 'Unsafe-Hashes' " ++ sha256, true },
        .{ "style-src 'unsafe-inline' " ++ sha256, false },
        .{ "script-src 'none'; img-src 'none'", true },
    };
    for (attributes) |case| {
        errdefer std.debug.print("policy: {s}\n", .{case[0]});
        var csp = try s.CspPolicy.parse(allocator, case[0]);
        defer csp.deinit();
        try std.testing.expectEqual(case[1], csp.allowsInline(.style_src_attr, null, text));
    }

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

test "'strict-dynamic' trusts what scripts insert, whatever the other sources say" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    for ([_]struct { []const u8, bool }{
        .{ "script-src 'nonce-a' 'strict-dynamic'", true },
        .{ "default-src 'strict-dynamic'", true },
        .{ "script-src 'strict-dynamic'; script-src-elem 'nonce-a'", false },
        .{ "script-src 'nonce-a'", false },
    }) |case| {
        var list = s.policy.CspList.init(allocator);
        defer list.deinit();
        try list.addHeader(case[0]);
        for ([_]?[]const u8{ "https://other.example/a.js", null }) |url| {
            for ([_]bool{ true, false }) |is_by_script| {
                const is_allowed = if (url) |file|
                    try list.enforceRequest(&origin, .{ .directive = .script_src_elem, .url = file, .is_by_script = is_by_script })
                else
                    try list.enforceInline(.script_src_elem, null, "x", is_by_script);
                try std.testing.expectEqual(case[1] and is_by_script, is_allowed);
            }
            try std.testing.expect(!try list.enforce(.script_src_elem, &origin, url, null, "x"));
        }
        try std.testing.expect(!try list.enforceInline(.script_src_attr, null, "x", true));
    }
}

test "CSP for attributes: hashes need 'unsafe-hashes', and nonces do not count" {
    const allocator = std.testing.allocator;
    const sha256 = "'sha256-qwQmtFAWfhoZmFFtfI5A/ayUGESTJnPhDUYpggSf/dQ='";
    const cases = [_]struct { []const u8, bool }{
        .{ "img-src 'none'", true },
        .{ "script-src 'unsafe-inline'", true },
        .{ "script-src 'self'", false },
        .{ "script-src 'unsafe-inline'; script-src-attr 'none'", false },
        .{ "script-src 'none'; script-src-attr 'unsafe-inline'", true },
        .{ "script-src-elem 'none'; default-src 'unsafe-inline'", true },
        .{ "script-src " ++ sha256, false },
        .{ "script-src 'unsafe-hashes'", false },
        .{ "script-src 'Unsafe-Hashes' " ++ sha256, true },
        .{ "script-src 'unsafe-inline' " ++ sha256, false },
        .{ "script-src 'unsafe-hashes' 'nonce-a'", false },
        .{ "script-src 'unsafe-inline' 'strict-dynamic'", false },
    };
    for (cases) |case| {
        errdefer std.debug.print("policy: {s}\n", .{case[0]});
        var csp = try s.CspPolicy.parse(allocator, case[0]);
        defer csp.deinit();
        try std.testing.expectEqual(case[1], csp.allowsInline(.script_src_attr, "a", "console.log('ran')"));
    }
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
    const url = try allocator.alloc(u8, s.origin.max_url_bytes + 1);
    defer allocator.free(url);
    @memset(url, 'p');
    const start = "https://" ++ host ++ "/";
    @memcpy(url[0..start.len], start);
    try std.testing.expect(csp.allows(.connect_src, &origin, url[0..s.origin.max_url_bytes], null));
    try std.testing.expect(!csp.allows(.connect_src, &origin, url, null));
    // The longest scheme, without a host.
    url[s.origin.max_scheme_bytes] = ':';
    try std.testing.expect(!csp.allows(.connect_src, &origin, url[0..s.origin.max_url_bytes], null));
}

test "CSP judges a data: URL of any length by its scheme" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    const long = try allocator.alloc(u8, s.origin.max_url_bytes + 1);
    defer allocator.free(long);
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "img-src 'self' data:", "Data:image/png;base64,", true },
        .{ "img-src 'self' data:", " Data:image/png;base64,", true },
        .{ "img-src 'self' data:", "data://Data:image/png;base64,", true },
        .{ "img-src 'self' data:", "blob:Data:image/png;base64,", false },
        .{ "img-src 'self' data:", "https://app.example.com/?Data:image/png;base64,", false },
        .{ "img-src 'self' data:", "https://evil.example/#data:", false },
        .{ "img-src * 'self' https:", "Data:image/png;base64,", false },
        .{ "img-src 'none'", "Data:image/png;base64,", false },
        .{ "default-src blob:", "blob:https://app.example.com/1", true },
        .{ "default-src https:", "blob:https://app.example.com/1", false },
    }) |case| {
        errdefer std.debug.print("{s} for {s}\n", .{ case[0], case[1][0..@min(40, case[1].len)] });
        var policy = try s.CspPolicy.parse(allocator, case[0]);
        defer policy.deinit();
        @memcpy(long[0..case[1].len], case[1]);
        @memset(long[case[1].len..], 'A');
        try std.testing.expectEqual(case[2], policy.allows(.img_src, &origin, long, null));
    }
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

test "CSP knows every directive for files, with what each falls back to" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    const url = "https://cdn.test/x";
    for ([_]struct { s.policy.Directive, []const u8, bool }{
        .{ .font_src, "default-src 'self'; font-src https://cdn.test", true },
        .{ .font_src, "default-src https://cdn.test; font-src 'self'", false },
        .{ .media_src, "default-src 'none'; img-src *", false },
        .{ .frame_src, "default-src 'none'; Child-Src https://cdn.test", true },
        .{ .frame_src, "child-src https://cdn.test; frame-src 'none'", false },
        .{ .worker_src, "default-src 'none'; script-src https://cdn.test", true },
        .{ .worker_src, "child-src 'none'; script-src https://cdn.test", false },
        .{ .worker_src, "worker-src https://cdn.test; child-src 'none'", true },
        .{ .object_src, "manifest-src 'none'", true },
        .{ .manifest_src, "manifest-src 'none'", false },
    }) |case| {
        const directive, const text, const expected = case;
        var csp = try s.CspPolicy.parse(allocator, text);
        defer csp.deinit();
        errdefer std.debug.print("{t}: {s}\n", .{ directive, text });
        try std.testing.expectEqual(expected, csp.allows(directive, &origin, url, null));
    }
    for (std.enums.values(s.policy.Directive)) |directive| try std.testing.expectEqual(directive, s.policy.Directive.parse(directive.name()).?);
    try std.testing.expectEqualStrings("script-src-elem", s.policy.Directive.script_src_elem.name());
}

test "CSP after a redirect: the path no longer counts, and nobody learns where it led" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    var list = s.policy.CspList.init(allocator);
    defer list.deinit();
    try list.addHeader("img-src https://cdn.test/a/; script-src 'nonce-n' 'strict-dynamic'");
    const first = "https://cdn.test/a/1";
    try std.testing.expect(try list.enforceRequest(&origin, .{ .directive = .img_src, .url = first }));
    try std.testing.expect(try list.enforceRequest(&origin, .{ .directive = .img_src, .url = "https://cdn.test/b/1", .first_url = first }));
    try std.testing.expectEqual(0, list.violations.items.len);
    try std.testing.expect(!try list.enforceRequest(&origin, .{ .directive = .img_src, .url = "https://cdn.test/b/1" }));
    try std.testing.expect(!try list.enforceRequest(&origin, .{ .directive = .img_src, .url = "https://evil.test/a/1?secret", .first_url = first }));
    try std.testing.expectEqual(2, list.violations.items.len);
    try std.testing.expectEqualStrings(first, list.violations.items[1].blocked_uri);

    try std.testing.expect(try list.enforceRequest(&origin, .{ .directive = .script_src_elem, .url = "https://evil.test/", .first_url = first, .nonce = "n" }));
    try std.testing.expect(!try list.enforceRequest(&origin, .{ .directive = .script_src_elem, .url = first }));
    try std.testing.expect(try list.enforceRequest(&origin, .{ .directive = .script_src_elem, .url = first, .is_by_script = true }));
}

test "a document made of another has the policies that are in force there" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    var creator = s.policy.CspList.init(allocator);
    defer creator.deinit();
    try creator.addHeader("script-src 'nonce-a', img-src https://cdn.test");
    try creator.addMeta("font-src 'none'", 7, false);
    creator.position = 3;
    for ([_]struct { u32, bool }{ .{ 3, true }, .{ 9, false } }) |case| {
        creator.position = case[0];
        var list = s.policy.CspList.init(allocator);
        defer list.deinit();
        try list.inherit(&creator);
        try std.testing.expect(!try list.enforceRequest(&origin, .{ .directive = .script_src_elem, .url = "https://app.example.com/x" }));
        try std.testing.expect(try list.enforceRequest(&origin, .{ .directive = .script_src_elem, .url = "https://app.example.com/x", .nonce = "a" }));
        try std.testing.expect(!try list.enforceRequest(&origin, .{ .directive = .img_src, .url = "https://app.example.com/x" }));
        // A policy of the markup counts only from there on.
        try std.testing.expectEqual(case[1], try list.enforceRequest(&origin, .{ .directive = .font_src, .url = "https://app.example.com/x" }));
    }
}

test "CSP for resource hints: any directive for files can allow what default-src does not" {
    const allocator = std.testing.allocator;
    var origin = try s.Origin.fromUrl(allocator, "https://app.example.com/");
    defer origin.deinit(allocator);
    const url = "https://cdn.test/x";
    for ([_]struct { []const u8, bool }{
        .{ "default-src 'self'; script-src 'unsafe-inline'", false },
        .{ "default-src 'none'; form-action https://cdn.test; script-src-attr *", false },
        .{ "default-src https://cdn.test", true },
        .{ "default-src 'none'; font-src https://cdn.test", true },
        .{ "default-src 'none'; img-src https://cdn.test/y", false },
        .{ "img-src 'none'", true },
        .{ "img-src https://cdn.test, default-src 'self'", false },
    }) |case| {
        var list = s.policy.CspList.init(allocator);
        defer list.deinit();
        try list.addHeader(case[0]);
        errdefer std.debug.print("{s}\n", .{case[0]});
        try std.testing.expectEqual(case[1], try list.enforceRequest(&origin, .{ .directive = .default_src, .url = url, .is_hint = true }));
        try std.testing.expectEqual(@intFromBool(!case[1]), list.violations.items.len);
    }
}

test "what a policy blocked is reported without what others must not see, and in little memory" {
    const allocator = std.testing.allocator;
    const data_prefix = "data:image/png;base64,";
    const prefix = data_prefix ++ "https://evil.test/";
    const data = try allocator.alloc(u8, prefix.len + s.origin.max_url_bytes + 1);
    defer allocator.free(data);
    @memcpy(data[0..prefix.len], prefix);
    @memset(data[prefix.len..], 'A');
    const long = data[data_prefix.len..];
    for ([_][2][]const u8{
        .{ data, "data" },
        .{ "blob:https://evil.test/1", "blob" },
        .{ "wss://evil.test/x", "wss" },
        .{ "https://evil.test/a?b=c:d@e#f", "https://evil.test/a?b=c:d@e" },
        .{ "HTTPS://me:se@cret@evil.test:81/a@b", "HTTPS://evil.test:81/a@b" },
        .{ "http://me@evil.test", "http://evil.test" },
        .{ "inline", "inline" },
        .{ "", "" },
        .{ long, long[0..s.origin.max_url_bytes] },
    }) |case| {
        const stripped = try s.policy.strippedUrl(allocator, case[0]);
        defer allocator.free(stripped);
        try std.testing.expectEqualStrings(case[1], stripped);
    }
    var list = s.policy.CspList.init(allocator);
    defer list.deinit();
    try list.addHeader("img-src 'none'");
    var origin = try s.Origin.fromUrl(allocator, "https://app.test/");
    defer origin.deinit(allocator);
    try std.testing.expect(!try list.enforceRequest(&origin, .{ .directive = .img_src, .url = data }));
    try std.testing.expect(!try list.enforce(.img_src, &origin, "https://me:secret@evil.test/#f", null, null));
    try std.testing.expectEqualStrings("data", list.violations.items[0].blocked_uri);
    try std.testing.expectEqualStrings("https://evil.test/", list.violations.items[1].blocked_uri);
    var policy = try s.CspPolicy.parse(allocator, "img-src 'none'");
    defer policy.deinit();
    try std.testing.expect(!try policy.enforce(.img_src, &origin, "https://me:secret@evil.test/#f", null));
    try std.testing.expectEqualStrings("https://evil.test/", policy.violations.items[0].blocked_uri);
}
