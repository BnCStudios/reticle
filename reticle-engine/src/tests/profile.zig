const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;

test "origin-isolated localStorage and sessionStorage persistence, opaque rejection, and ProfileSnapshot export/import" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 240,
        .viewport_height = 160,
    });
    defer engine.deinit();

    // 1. Opaque origin (about:blank) must fail closed on Web Storage access.
    try std.testing.expect(engine.currentOrigin().is_opaque);
    try std.testing.expectError(error.JsException, engine.evalJs("localStorage.setItem('a', '1')"));
    try std.testing.expectError(error.SecurityError, engine.setStorageItem(.local, "a", "1"));

    // 2. Navigate to alpha.test/page1 and write to localStorage + sessionStorage.
    try engine.navigateHtml("https://alpha.test/page1",
        \\<!doctype html><html><body><script>
        \\  localStorage.setItem("theme", "dark");
        \\  localStorage.setItem("lang", "en");
        \\  sessionStorage.setItem("step", "1");
        \\  console.log("origin:" + location.origin);
        \\  console.log("len:" + localStorage.length + "," + sessionStorage.length);
        \\</script></body></html>
    );
    try std.testing.expectEqualStrings("origin:https://alpha.test", engine.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("len:2,1", engine.consoleRing().get(1).?.message);

    // 3. Same-origin navigation preserves both localStorage and sessionStorage.
    engine.clearConsole();
    try engine.navigateHtml("https://alpha.test/page2",
        \\<!doctype html><html><body><script>
        \\  console.log(localStorage.getItem("theme") + "|" + sessionStorage.getItem("step"));
        \\  localStorage.removeItem("lang");
        \\  console.log("after_rm:" + localStorage.length + ":" + localStorage.key(0));
        \\</script></body></html>
    );
    try std.testing.expectEqualStrings("dark|1", engine.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("after_rm:1:theme", engine.consoleRing().get(1).?.message);

    // 4. Cross-origin navigation to beta.test is strictly isolated from alpha.test.
    engine.clearConsole();
    try engine.navigateHtml("https://beta.test/page1",
        \\<!doctype html><html><body><script>
        \\  console.log("beta_before:" + localStorage.getItem("theme") + "," + localStorage.length);
        \\  localStorage.setItem("theme", "light");
        \\  console.log("beta_after:" + localStorage.getItem("theme"));
        \\</script></body></html>
    );
    try std.testing.expectEqualStrings("beta_before:null,0", engine.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("beta_after:light", engine.consoleRing().get(1).?.message);

    // 5. Export ProfileSnapshot and restore into a brand-new BrowserEngine instance.
    const snapshot_bytes = try engine.exportProfileSnapshot(alloc);
    defer alloc.free(snapshot_bytes);
    try std.testing.expect(snapshot_bytes.len > 16);

    var engine2 = try BrowserEngine.init(alloc, .{
        .viewport_width = 240,
        .viewport_height = 160,
    });
    defer engine2.deinit();
    try engine2.importProfileSnapshot(snapshot_bytes);

    try engine2.navigateHtml("https://alpha.test/restored",
        \\<!doctype html><html><body><script>
        \\  console.log("restored_alpha:" + localStorage.getItem("theme"));
        \\</script></body></html>
    );
    try std.testing.expectEqualStrings("restored_alpha:dark", engine2.consoleRing().get(0).?.message);

    try engine2.navigateHtml("https://beta.test/restored",
        \\<!doctype html><html><body><script>
        \\  console.log("restored_beta:" + localStorage.getItem("theme"));
        \\</script></body></html>
    );
    try std.testing.expectEqualStrings("restored_beta:light", engine2.consoleRing().get(1).?.message);
}

test "cookie scoping: HttpOnly protection, Path/Domain/SameSite isolation, document.cookie sync, and epoch expiry" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 200,
        .viewport_height = 120,
        .initial_epoch_ms = 1_700_000_000_000,
    });
    defer engine.deinit();

    try engine.navigateHtmlWithHeaders(
        "https://app.example.test/account/profile",
        \\<!doctype html><html><body><script>
        \\  console.log("js_cookie_init:" + document.cookie);
        \\  document.cookie = "sid=tampered; Path=/";
        \\</script></body></html>
    ,
        .{
            .set_cookies = &.{
                "sid=secret123; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=60",
                "prefs=compact; Path=/account",
            },
        },
    );

    // JS must see prefs=compact but NEVER the HttpOnly sid cookie.
    try std.testing.expectEqualStrings("js_cookie_init:prefs=compact", engine.consoleRing().get(0).?.message);

    // Script attempt to overwrite HttpOnly sid must have been rejected.
    const http_hdr = try engine.cookieHeaderAlloc(alloc, "https://app.example.test/account/profile", .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer alloc.free(http_hdr);
    try std.testing.expect(std.mem.indexOf(u8, http_hdr, "sid=secret123") != null);
    try std.testing.expect(std.mem.indexOf(u8, http_hdr, "prefs=compact") != null);

    // Path scoping: /other must not receive prefs (Path=/account), only sid (Path=/).
    const other_path_hdr = try engine.cookieHeaderAlloc(alloc, "https://app.example.test/other", .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer alloc.free(other_path_hdr);
    try std.testing.expect(std.mem.indexOf(u8, other_path_hdr, "sid=secret123") != null);
    try std.testing.expect(std.mem.indexOf(u8, other_path_hdr, "prefs=compact") == null);

    // Cross-site request must not receive SameSite=Strict sid.
    const cross_site_hdr = try engine.cookieHeaderAlloc(alloc, "https://app.example.test/account/profile", .{
        .is_http_api = true,
        .is_same_site = false,
    });
    defer alloc.free(cross_site_hdr);
    try std.testing.expect(std.mem.indexOf(u8, cross_site_hdr, "sid=secret123") == null);

    // Different domain must receive no cookies.
    const other_dom_hdr = try engine.cookieHeaderAlloc(alloc, "https://evil.test/account/profile", .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer alloc.free(other_dom_hdr);
    try std.testing.expectEqualStrings("", other_dom_hdr);

    // JS can set a normal non-HttpOnly cookie and it persists on the same origin.
    _ = try engine.evalJs("document.cookie = 'ui=v2; Path=/';");
    const after_js_set = try engine.cookieHeaderAlloc(alloc, "https://app.example.test/other", .{
        .is_http_api = false,
        .is_same_site = true,
    });
    defer alloc.free(after_js_set);
    try std.testing.expectEqualStrings("ui=v2", after_js_set);

    // Advance virtual clock beyond Max-Age=60 -> sid expires, ui remains.
    engine.advanceEpochSeconds(120);
    const after_expiry = try engine.cookieHeaderAlloc(alloc, "https://app.example.test/other", .{
        .is_http_api = true,
        .is_same_site = true,
    });
    defer alloc.free(after_expiry);
    try std.testing.expect(std.mem.indexOf(u8, after_expiry, "sid=secret123") == null);
    try std.testing.expect(std.mem.indexOf(u8, after_expiry, "ui=v2") != null);
}

fn oomWorkflowScenario(alloc: std.mem.Allocator) !void {
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 120,
        .viewport_height = 80,
        .ssrf_mode = .public_web,
    });
    defer engine.deinit();

    // SSRF check path (must not leak on OOM).
    engine.checkUrlAllowed("http://127.0.0.1/blocked") catch |err| switch (err) {
        error.SsrfBlocked => {},
        else => return err,
    };

    try engine.navigateHtmlWithHeaders(
        "https://oom.test/p",
        "<!doctype html><html><style>p{color:red}</style><body><p id=\"t\">ok</p><script nonce=\"n1\">localStorage.setItem('k','v');document.cookie='c=1; Path=/';</script><script>1+1</script></body></html>",
        .{
            .set_cookies = &.{"h=1; Path=/; HttpOnly"},
            .content_security_policy = "default-src 'self'; script-src 'nonce-n1'",
        },
    );

    const snap = try engine.exportProfileSnapshot(alloc);
    defer alloc.free(snap);

    const r1 = try engine.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Page.getFrameTree\"}");
    defer alloc.free(r1);
    const r2 = try engine.devtoolsDispatch(alloc, "{\"id\":2,\"method\":\"Storage.getUsageAndQuota\"}");
    defer alloc.free(r2);
    const r3 = try engine.devtoolsDispatch(alloc, "{\"id\":3,\"method\":\"Security.getViolations\"}");
    defer alloc.free(r3);
    const r4 = try engine.devtoolsDispatch(alloc, "{\"id\":4,\"method\":\"Tracing.getTrace\"}");
    defer alloc.free(r4);
}

test "OOM resilience across storage, cookies, CSP/SSRF, snapshot export, and CDP inspection" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomWorkflowScenario, .{});
}

test "localStorage.key and sessionStorage.key convert huge finite floats to unsigned long" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtml(
        "https://storage.example/page",
        "<!doctype html><html><body><script>localStorage.setItem('a','1');sessionStorage.setItem('b','2');</script></body></html>",
    );

    const huge_l = try engine.evalJs("localStorage.key(1e30)");
    // As a double, 1e30 is a multiple of 2^32. Both indices wrap to zero.
    try std.testing.expectEqualStrings("a", huge_l.string.bytes);

    const huge_s = try engine.evalJs("sessionStorage.key(1e30)");
    try std.testing.expectEqualStrings("b", huge_s.string.bytes);

    const exact_u32 = try engine.evalJs("localStorage.key(4294967295)");
    try std.testing.expect(exact_u32 == .null_val);

    const valid_k = try engine.evalJs("localStorage.key(0)");
    try std.testing.expect(valid_k == .string);
    try std.testing.expectEqualStrings("a", valid_k.string.bytes);
}

test "advanceEpochSeconds refreshes JS document.cookie cache after cookie expiry" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .initial_epoch_ms = 1_700_000_000_000,
    });
    defer engine.deinit();

    try engine.navigateHtmlWithHeaders(
        "https://cookie.example/page",
        "<!doctype html><html><body></body></html>",
        .{
            .set_cookies = &.{
                "short=1; Max-Age=10; Path=/",
                "long=2; Max-Age=100; Path=/",
            },
        },
    );

    const before = try engine.evalJs("document.cookie");
    try std.testing.expect(before == .string);
    try std.testing.expect(std.mem.indexOf(u8, before.string.bytes, "short=1") != null);
    try std.testing.expect(std.mem.indexOf(u8, before.string.bytes, "long=2") != null);

    engine.advanceEpochSeconds(20);

    const after = try engine.evalJs("document.cookie");
    try std.testing.expect(after == .string);
    try std.testing.expect(std.mem.indexOf(u8, after.string.bytes, "short=1") == null);
    try std.testing.expect(std.mem.indexOf(u8, after.string.bytes, "long=2") != null);
}

fn oomImportProfileScenario(alloc: std.mem.Allocator, snapshot_bytes: []const u8) !void {
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 120,
        .viewport_height = 80,
    });
    defer engine.deinit();

    try engine.navigateHtmlWithHeaders(
        "https://oom-profile.test/app",
        "<!doctype html><html><body><script>localStorage.setItem('old','1');</script></body></html>",
        .{ .set_cookies = &.{"prev=1; Path=/"} },
    );
    try engine.importProfileSnapshot(snapshot_bytes);
}

test "OOM resilience in importProfileSnapshot preserves previous profile without UAF" {
    const alloc = std.testing.allocator;
    var seed = try BrowserEngine.init(alloc, .{});
    defer seed.deinit();
    try seed.navigateHtmlWithHeaders(
        "https://oom-profile.test/app",
        "<!doctype html><html><body><script>localStorage.setItem('newk','newv'); sessionStorage.setItem('sk','sv');</script></body></html>",
        .{ .set_cookies = &.{"next=2; Path=/"} },
    );
    const snap = try seed.exportProfileSnapshot(alloc);
    defer alloc.free(snap);

    try std.testing.checkAllAllocationFailures(alloc, oomImportProfileScenario, .{snap});
}

test "document.cookie getter and setter preserve multiple writes and jar semantics within one script" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtml("https://cookies.test/app", "<!doctype html><html><body></body></html>");

    // Multiple writes + immediate read inside a single evalJs.
    const res = try engine.evalJs(
        \\document.cookie = "a=1; Path=/";
        \\document.cookie = "b=2; Path=/";
        \\document.cookie = "blocked=3; HttpOnly";
        \\const literal = "document.cookie = 'fake=9'";
        \\document.cookie + "|" + literal;
    );
    try std.testing.expect(res == .string);
    try std.testing.expectEqualStrings("a=1; b=2|document.cookie = 'fake=9'", res.string.bytes);

    // Deleting a cookie via Max-Age=0 takes effect immediately on subsequent read.
    const after_del = try engine.evalJs(
        \\document['cookie'] = "a=1; Path=/; Max-Age=0";
        \\document['cookie'];
    );
    try std.testing.expect(after_del == .string);
    try std.testing.expectEqualStrings("b=2", after_del.string.bytes);
}
