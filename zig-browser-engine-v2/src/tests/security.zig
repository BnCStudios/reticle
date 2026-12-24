const std = @import("std");
const render_v2 = @import("render_v2");
const engine_mod = @import("engine_v2");
const storage_v2 = @import("storage_v2");

const BrowserEngine = engine_mod.BrowserEngine;

test "CSP enforcement (nonce, inline/external scripts, subresources), SSRF blocking, and CORS validation" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 240,
        .viewport_height = 160,
        .ssrf_mode = .public_web,
    });
    defer engine.deinit();

    // 1. SSRF public_web policy blocks loopback, RFC1918, cloud metadata, IPv6 loopback/ULA/mapped, hex, and file:.
    const blocked_urls = [_][]const u8{
        "http://127.0.0.1/admin",
        "http://localhost:8080/internal",
        "http://169.254.169.254/latest/meta-data/",
        "http://10.0.0.1/secret",
        "http://192.168.1.1/router",
        "http://[::1]/secret",
        "http://[::ffff:169.254.169.254]/meta",
        "http://0x7f000001/hex",
        "file:///etc/passwd",
    };
    for (blocked_urls) |u| {
        try std.testing.expectError(error.SsrfBlocked, engine.navigateHtml(u, "<html><body>blocked</body></html>"));
    }
    try std.testing.expectEqualStrings("about:blank", engine.currentUrl());

    // 2. Public hostname succeeds and enforces CSP header on inline scripts and subresources.
    const csp_html =
        \\<!doctype html>
        \\<html><head><title>CSP Test</title></head>
        \\<body>
        \\  <img src="/logo.png">
        \\  <img src="https://tracker.test/pixel.png">
        \\  <script>console.log("blocked-no-nonce");</script>
        \\  <script nonce="wrong">console.log("blocked-wrong-nonce");</script>
        \\  <script src="https://evil.test/pwn.js"></script>
        \\  <script nonce="abc123">console.log("allowed-nonce");</script>
        \\</body></html>
    ;
    try engine.navigateHtmlWithHeaders("https://secure.test/app", csp_html, .{
        .content_security_policy = "default-src 'self'; script-src 'nonce-abc123' https://cdn.secure.test; img-src 'self'",
    });

    // Only the nonce-matched script should have logged "allowed-nonce".
    var saw_allowed = false;
    var i: usize = 0;
    while (i < engine.consoleRing().len()) : (i += 1) {
        const msg = engine.consoleRing().get(i).?.message;
        try std.testing.expect(!std.mem.eql(u8, msg, "blocked-no-nonce"));
        try std.testing.expect(!std.mem.eql(u8, msg, "blocked-wrong-nonce"));
        if (std.mem.eql(u8, msg, "allowed-nonce")) saw_allowed = true;
    }
    try std.testing.expect(saw_allowed);

    // Expect 4 CSP violations: tracker img, 2 blocked inline scripts, 1 external evil script.
    const viols = engine.cspViolations();
    try std.testing.expectEqual(@as(usize, 4), viols.len);

    // 3. CORS checks from https://secure.test to https://api.other.test.
    const bad_wild = try engine.checkCorsActual(alloc, "https://api.other.test/v1", "GET", true, .{
        .allow_origin = "*",
        .allow_credentials = "true",
    });
    try std.testing.expect(!bad_wild.allowed);
    try std.testing.expectEqual(storage_v2.policy.CorsRejectReason.wildcard_with_credentials, bad_wild.reason);

    const good_cred = try engine.checkCorsActual(alloc, "https://api.other.test/v1", "GET", true, .{
        .allow_origin = "https://secure.test",
        .allow_credentials = "true",
    });
    try std.testing.expect(good_cred.allowed);

    const bad_preflight = try engine.checkCorsPreflight(
        alloc,
        "https://api.other.test/v1",
        "PUT",
        false,
        &.{.{ .name = "X-Token", .value = "1" }},
        .{
            .allow_origin = "https://secure.test",
            .allow_methods = "GET, POST",
            .allow_headers = "X-Token",
        },
    );
    try std.testing.expect(!bad_preflight.allowed);
    try std.testing.expectEqual(storage_v2.policy.CorsRejectReason.method_not_allowed, bad_preflight.reason);
}

test "security.resolveUrlAlloc handles query-embedded schemes and uppercase schemes" {
    const alloc = std.testing.allocator;

    const rel_with_query_scheme = try engine_mod.security.resolveUrlAlloc(
        alloc,
        "https://app.example/dir/index.html",
        "/proxy?url=https://other.test/a",
    );
    defer alloc.free(rel_with_query_scheme);
    try std.testing.expectEqualStrings("https://app.example/proxy?url=https://other.test/a", rel_with_query_scheme);

    const upper_data = try engine_mod.security.resolveUrlAlloc(
        alloc,
        "https://app.example/dir/index.html",
        "DATA:text/plain,hi",
    );
    defer alloc.free(upper_data);
    try std.testing.expectEqualStrings("DATA:text/plain,hi", upper_data);
}

test "CSP img-src blocks disallowed image resources in ensureLayout including after DOM mutations" {
    const alloc = std.testing.allocator;
    const tiny_svg = "<svg xmlns='http://www.w3.org/2000/svg' width='8' height='8'><rect width='8' height='8' fill='#ff0000'/></svg>";
    const resources = [_]render_v2.ResourceEntry{
        .{ .url = "https://site.test/ok.svg", .bytes = tiny_svg },
        .{ .url = "https://evil.test/bad.svg", .bytes = tiny_svg },
    };

    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 200,
        .viewport_height = 120,
        .resources = &resources,
    });
    defer engine.deinit();

    const html =
        \\<!doctype html><html><body>
        \\  <img id="good" src="https://site.test/ok.svg" width="8" height="8">
        \\  <img id="bad" src="https://evil.test/bad.svg" width="8" height="8">
        \\</body></html>
    ;
    try engine.navigateHtmlWithHeaders("https://site.test/index.html", html, .{
        .content_security_policy = "default-src 'self'; img-src 'self'",
    });

    const page1 = try engine.ensureLayout();
    try std.testing.expectEqual(@as(usize, 1), page1.images.items.len);
    try std.testing.expectEqual(@as(usize, 1), engine.cspViolations().len);

    // Mutate DOM to point the good image at a disallowed origin; ensureLayout must block it too.
    _ = try engine.evalJs("document.getElementById('good').setAttribute('src', 'https://evil.test/bad.svg');");
    const page2 = try engine.ensureLayout();
    try std.testing.expectEqual(@as(usize, 0), page2.images.items.len);
    try std.testing.expect(engine.cspViolations().len >= 2);
}
