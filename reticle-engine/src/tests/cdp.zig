const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;

test "live CDP inspection and tracing via devtoolsDispatch across navigations" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 200,
        .viewport_height = 120,
        .ssrf_mode = .public_web,
    });
    defer engine.deinit();

    const page_html =
        \\<!doctype html>
        \\<html><head><title>CDP Page</title>
        \\<style>body { margin: 0; } #hero { width: 100px; height: 40px; background: #2255aa; color: #fff; }</style>
        \\</head><body>
        \\  <main><button id="hero">Launch</button></main>
        \\  <script nonce="ok1">localStorage.setItem("cdp", "ready");</script>
        \\  <script>console.log("should-be-blocked");</script>
        \\</body></html>
    ;
    try engine.addRouteWithHeaders("https://cdp.test/home", page_html, .{
        .set_cookies = &.{"session=xyz; Path=/; HttpOnly"},
        .content_security_policy = "default-src 'self'; script-src 'nonce-ok1'; style-src 'unsafe-inline'",
    });

    // Enable Page, Runtime, Security, and Tracing domains.
    for ([_][]const u8{
        "{\"id\":1,\"method\":\"Page.enable\"}",
        "{\"id\":2,\"method\":\"Runtime.enable\"}",
        "{\"id\":3,\"method\":\"Security.enable\"}",
        "{\"id\":4,\"method\":\"Tracing.start\"}",
    }) |req| {
        const resp = try engine.devtoolsDispatch(alloc, req);
        defer alloc.free(resp);
        try std.testing.expect(std.mem.indexOf(u8, resp, "\"result\":{}") != null);
    }

    // Navigate via CDP Page.navigate (SSRF-blocked URL must return JSON-RPC error).
    const ssrf_resp = try engine.devtoolsDispatch(alloc, "{\"id\":5,\"method\":\"Page.navigate\",\"params\":{\"url\":\"http://169.254.169.254/latest\"}}");
    defer alloc.free(ssrf_resp);
    try std.testing.expect(std.mem.indexOf(u8, ssrf_resp, "\"error\"") != null);

    // Navigate to registered route via CDP Page.navigate.
    const nav_resp = try engine.devtoolsDispatch(alloc, "{\"id\":6,\"method\":\"Page.navigate\",\"params\":{\"url\":\"https://cdp.test/home\"}}");
    defer alloc.free(nav_resp);
    try std.testing.expect(std.mem.indexOf(u8, nav_resp, "\"frameId\":\"main-frame\"") != null);

    // Page.getFrameTree reflects real origin and URL.
    const ft_resp = try engine.devtoolsDispatch(alloc, "{\"id\":7,\"method\":\"Page.getFrameTree\"}");
    defer alloc.free(ft_resp);
    try std.testing.expect(std.mem.indexOf(u8, ft_resp, "\"securityOrigin\":\"https://cdp.test\"") != null);

    // DOM.querySelector + DOM.getBoxModel + DOM.getOuterHTML.
    const qs_resp = try engine.devtoolsDispatch(alloc, "{\"id\":8,\"method\":\"DOM.querySelector\",\"params\":{\"selector\":\"#hero\"}}");
    defer alloc.free(qs_resp);
    const hero_id = engine.state.devtools.numberOf(engine.dom().getElementById("hero").?);
    const expected_nid = try std.fmt.allocPrint(alloc, "\"nodeId\":{d}", .{hero_id});
    defer alloc.free(expected_nid);
    try std.testing.expect(std.mem.indexOf(u8, qs_resp, expected_nid) != null);

    const box_req = try std.fmt.allocPrint(alloc, "{{\"id\":9,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}", .{hero_id});
    defer alloc.free(box_req);
    const box_resp = try engine.devtoolsDispatch(alloc, box_req);
    defer alloc.free(box_resp);
    try std.testing.expect(std.mem.indexOf(u8, box_resp, "\"width\":100") != null);

    // Runtime.evaluate reads live localStorage value set during page load.
    const eval_resp = try engine.devtoolsDispatch(alloc, "{\"id\":10,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"localStorage.getItem('cdp')\"}}");
    defer alloc.free(eval_resp);
    try std.testing.expect(std.mem.indexOf(u8, eval_resp, "\"value\":\"ready\"") != null);

    // Accessibility.getFullAXTree includes button role + accessible name "Launch".
    const ax_resp = try engine.devtoolsDispatch(alloc, "{\"id\":11,\"method\":\"Accessibility.getFullAXTree\"}");
    defer alloc.free(ax_resp);
    try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"value\":\"button\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, ax_resp, "\"value\":\"Launch\"") != null);

    // Storage.getUsageAndQuota + Network.getCookies + Security.getViolations.
    const st_resp = try engine.devtoolsDispatch(alloc, "{\"id\":12,\"method\":\"Storage.getUsageAndQuota\"}");
    defer alloc.free(st_resp);
    try std.testing.expect(std.mem.indexOf(u8, st_resp, "\"localStorageLength\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, st_resp, "\"cookieCount\":1") != null);

    const ck_resp = try engine.devtoolsDispatch(alloc, "{\"id\":13,\"method\":\"Network.getCookies\"}");
    defer alloc.free(ck_resp);
    try std.testing.expect(std.mem.indexOf(u8, ck_resp, "\"name\":\"session\"") != null);

    const sec_resp = try engine.devtoolsDispatch(alloc, "{\"id\":14,\"method\":\"Security.getViolations\"}");
    defer alloc.free(sec_resp);
    try std.testing.expect(std.mem.indexOf(u8, sec_resp, "\"ssrfBlocks\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, sec_resp, "\"cspBlocks\":1") != null);

    // Page.captureScreenshot returns valid base64-encoded PNG.
    const shot_resp = try engine.devtoolsDispatch(alloc, "{\"id\":15,\"method\":\"Page.captureScreenshot\"}");
    defer alloc.free(shot_resp);
    try std.testing.expect(std.mem.indexOf(u8, shot_resp, "\"data\":\"iVBORw0KGgo") != null);

    // Tracing.end + Tracing.getTrace returns recorded trace events.
    const end_resp = try engine.devtoolsDispatch(alloc, "{\"id\":16,\"method\":\"Tracing.end\"}");
    defer alloc.free(end_resp);
    const trace_resp = try engine.devtoolsDispatch(alloc, "{\"id\":17,\"method\":\"Tracing.getTrace\"}");
    defer alloc.free(trace_resp);
    try std.testing.expect(std.mem.indexOf(u8, trace_resp, "\"category\":\"navigation\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, trace_resp, "\"category\":\"security\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, trace_resp, "\"category\":\"storage\"") != null);

    // Malformed JSON-RPC and unknown method return structured errors without panicking.
    const bad_json = try engine.devtoolsDispatch(alloc, "{not valid json");
    defer alloc.free(bad_json);
    try std.testing.expect(std.mem.indexOf(u8, bad_json, "-32700") != null);

    const unknown_m = try engine.devtoolsDispatch(alloc, "{\"id\":99,\"method\":\"NoSuch.method\"}");
    defer alloc.free(unknown_m);
    try std.testing.expect(std.mem.indexOf(u8, unknown_m, "-32601") != null);

    // Drain queued CDP events and verify key lifecycle events were emitted.
    var saw_load = false;
    var saw_csp = false;
    var saw_trace_done = false;
    while (engine.popDevToolsEvent()) |ev| {
        defer alloc.free(ev);
        if (std.mem.indexOf(u8, ev, "Page.loadEventFired") != null) saw_load = true;
        if (std.mem.indexOf(u8, ev, "Security.cspViolation") != null) saw_csp = true;
        if (std.mem.indexOf(u8, ev, "Tracing.tracingComplete") != null) saw_trace_done = true;
    }
    try std.testing.expect(saw_load);
    try std.testing.expect(saw_csp);
    try std.testing.expect(saw_trace_done);
}

test "CDP DOM methods reject out-of-range nodeId > u32 max" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtml(
        "https://cdp.example/page",
        "<!doctype html><html><body><p id=\"p1\">hello</p></body></html>",
    );

    const q = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":10,\"method\":\"DOM.querySelector\",\"params\":{\"nodeId\":5000000000,\"selector\":\"p\"}}",
    );
    defer alloc.free(q);
    try std.testing.expect(std.mem.indexOf(u8, q, "-32602") != null);

    const s = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":11,\"method\":\"DOM.setAttributeValue\",\"params\":{\"nodeId\":5000000000,\"name\":\"data-x\",\"value\":\"1\"}}",
    );
    defer alloc.free(s);
    try std.testing.expect(std.mem.indexOf(u8, s, "-32602") != null);

    const b = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":12,\"method\":\"DOM.getBoxModel\",\"params\":{\"nodeId\":5000000000}}",
    );
    defer alloc.free(b);
    try std.testing.expect(std.mem.indexOf(u8, b, "-32000") != null);
}

test "CDP Storage.clearDataForOrigin clears target origin and rejects malformed origin" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtml(
        "https://a.example/p",
        "<!doctype html><html><body><script>localStorage.setItem('ka','va');</script></body></html>",
    );
    try engine.navigateHtml(
        "https://b.example/p",
        "<!doctype html><html><body><script>localStorage.setItem('kb','vb');</script></body></html>",
    );

    // Clear only a.example while currently on b.example.
    const clr_a = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":20,\"method\":\"Storage.clearDataForOrigin\",\"params\":{\"origin\":\"https://a.example\"}}",
    );
    defer alloc.free(clr_a);
    try std.testing.expect(std.mem.indexOf(u8, clr_a, "\"error\"") == null);

    // b.example storage remains intact.
    const vb = try engine.evalJs("localStorage.getItem('kb')");
    try std.testing.expect(vb == .string);
    try std.testing.expectEqualStrings("vb", vb.string.bytes);

    // Malformed origin returns -32602.
    const bad = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":21,\"method\":\"Storage.clearDataForOrigin\",\"params\":{\"origin\":\"not-a-valid-origin\"}}",
    );
    defer alloc.free(bad);
    try std.testing.expect(std.mem.indexOf(u8, bad, "-32602") != null);

    // Navigating back to a.example confirms its storage was cleared.
    try engine.navigateHtml("https://a.example/p", "<!doctype html><html><body></body></html>");
    const va = try engine.evalJs("localStorage.getItem('ka')");
    try std.testing.expect(va == .null_val);
}

test "CDP Tracing.end freezes snapshot against post-end activity and Tracing.getTrace calls" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .limits = .{ .max_trace_entries = 4 },
    });
    defer engine.deinit();

    try engine.navigateHtml("https://trace.test/start", "<!doctype html><html><body></body></html>");

    const r_start = try engine.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Tracing.start\"}");
    defer alloc.free(r_start);
    _ = try engine.evalJs("1 + 1");
    const r_end = try engine.devtoolsDispatch(alloc, "{\"id\":2,\"method\":\"Tracing.end\"}");
    defer alloc.free(r_end);

    // Flood the live trace ring with post-end events (exceeding max_trace_entries = 4).
    for (0..8) |_| {
        _ = try engine.evalJs("2 + 2");
    }

    const t1 = try engine.devtoolsDispatch(alloc, "{\"id\":3,\"method\":\"Tracing.getTrace\"}");
    defer alloc.free(t1);
    const t2 = try engine.devtoolsDispatch(alloc, "{\"id\":4,\"method\":\"Tracing.getTrace\"}");
    defer alloc.free(t2);

    // Snapshot contains the pre-end eval and neither post-end activity nor Tracing.getTrace itself.
    try std.testing.expect(std.mem.indexOf(u8, t1, "\"category\":\"script\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, t1, "Tracing.getTrace") == null);
    // Repeated reads return the same frozen event list (ignoring the JSON-RPC id field).
    const ev1 = t1[std.mem.indexOf(u8, t1, "\"events\":").?..];
    const ev2 = t2[std.mem.indexOf(u8, t2, "\"events\":").?..];
    try std.testing.expectEqualStrings(ev1, ev2);
}

test "CDP Storage.getCookies enumerates profile and Network.getCookies filters by params.urls" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtmlWithHeaders(
        "https://alpha.test/app",
        "<!doctype html><html><body></body></html>",
        .{ .set_cookies = &.{"a=1; Path=/app"} },
    );
    try engine.navigateHtmlWithHeaders(
        "https://beta.test/",
        "<!doctype html><html><body></body></html>",
        .{ .set_cookies = &.{"b=2; Path=/; HttpOnly"} },
    );

    // Storage.getCookies enumerates all profile cookies regardless of current URL.
    const all_ck = try engine.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Storage.getCookies\"}");
    defer alloc.free(all_ck);
    try std.testing.expect(std.mem.indexOf(u8, all_ck, "\"name\":\"a\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, all_ck, "\"name\":\"b\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, all_ck, "\"domain\":\"alpha.test\"") != null);

    // Network.getCookies with params.urls filters to matching URLs only.
    const alpha_only = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":2,\"method\":\"Network.getCookies\",\"params\":{\"urls\":[\"https://alpha.test/app\"]}}",
    );
    defer alloc.free(alpha_only);
    try std.testing.expect(std.mem.indexOf(u8, alpha_only, "\"name\":\"a\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, alpha_only, "\"name\":\"b\"") == null);

    // Network.getCookies with empty urls array returns empty list.
    const empty_ck = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":3,\"method\":\"Network.getCookies\",\"params\":{\"urls\":[]}}",
    );
    defer alloc.free(empty_ck);
    try std.testing.expect(std.mem.indexOf(u8, empty_ck, "\"cookies\":[]") != null);

    // Invalid params.urls type returns -32602.
    const bad_urls = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":4,\"method\":\"Network.getCookies\",\"params\":{\"urls\":\"https://alpha.test\"}}",
    );
    defer alloc.free(bad_urls);
    try std.testing.expect(std.mem.indexOf(u8, bad_urls, "-32602") != null);
}

test "CDP Storage.getUsageAndQuota respects params.origin and scopes cookieCount to origin" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtmlWithHeaders(
        "https://alpha.test/",
        "<!doctype html><html><body><script>localStorage.setItem('k1','v1');</script></body></html>",
        .{ .set_cookies = &.{"ca=1; Path=/"} },
    );
    try engine.navigateHtmlWithHeaders(
        "https://beta.test/",
        "<!doctype html><html><body><script>localStorage.setItem('b1','1'); localStorage.setItem('b2','2');</script></body></html>",
        .{ .set_cookies = &.{ "cb1=1; Path=/", "cb2=2; Path=/" } },
    );

    // Query alpha.test while currently on beta.test.
    const alpha_usage = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":1,\"method\":\"Storage.getUsageAndQuota\",\"params\":{\"origin\":\"https://alpha.test\"}}",
    );
    defer alloc.free(alpha_usage);
    try std.testing.expect(std.mem.indexOf(u8, alpha_usage, "\"origin\":\"https://alpha.test\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, alpha_usage, "\"localStorageLength\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, alpha_usage, "\"cookieCount\":1") != null);

    // Query beta.test (default current origin).
    const beta_usage = try engine.devtoolsDispatch(alloc, "{\"id\":2,\"method\":\"Storage.getUsageAndQuota\"}");
    defer alloc.free(beta_usage);
    try std.testing.expect(std.mem.indexOf(u8, beta_usage, "\"localStorageLength\":2") != null);
    try std.testing.expect(std.mem.indexOf(u8, beta_usage, "\"cookieCount\":2") != null);

    // Invalid origin returns -32602.
    const bad_usage = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":3,\"method\":\"Storage.getUsageAndQuota\",\"params\":{\"origin\":\"not-valid\"}}",
    );
    defer alloc.free(bad_usage);
    try std.testing.expect(std.mem.indexOf(u8, bad_usage, "-32602") != null);
}

test "CDP Storage.clearDataForOrigin respects params.storageTypes" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtmlWithHeaders(
        "https://clear.test/",
        "<!doctype html><html><body><script>localStorage.setItem('lk','lv'); sessionStorage.setItem('sk','sv');</script></body></html>",
        .{ .set_cookies = &.{"ck=cv; Path=/"} },
    );

    // Clear only local_storage; session_storage and cookies must remain.
    const r1 = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":1,\"method\":\"Storage.clearDataForOrigin\",\"params\":{\"origin\":\"https://clear.test\",\"storageTypes\":\"local_storage\"}}",
    );
    defer alloc.free(r1);
    try std.testing.expect(std.mem.indexOf(u8, r1, "\"error\"") == null);
    try std.testing.expect((try engine.evalJs("localStorage.getItem('lk')")) == .null_val);
    const sk_val = try engine.evalJs("sessionStorage.getItem('sk')");
    try std.testing.expect(sk_val == .string and std.mem.eql(u8, sk_val.string.bytes, "sv"));
    try std.testing.expectEqual(@as(usize, 1), engine.domSummary().cookie_count);

    // Clear only cookies; session_storage must remain.
    const r2 = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":2,\"method\":\"Storage.clearDataForOrigin\",\"params\":{\"origin\":\"https://clear.test\",\"storageTypes\":\"cookies\"}}",
    );
    defer alloc.free(r2);
    try std.testing.expectEqual(@as(usize, 0), engine.domSummary().cookie_count);
    const sk_val2 = try engine.evalJs("sessionStorage.getItem('sk')");
    try std.testing.expect(sk_val2 == .string and std.mem.eql(u8, sk_val2.string.bytes, "sv"));

    // Unknown storageType returns -32602.
    const r_bad = try engine.devtoolsDispatch(
        alloc,
        "{\"id\":3,\"method\":\"Storage.clearDataForOrigin\",\"params\":{\"origin\":\"https://clear.test\",\"storageTypes\":\"bogus_storage\"}}",
    );
    defer alloc.free(r_bad);
    try std.testing.expect(std.mem.indexOf(u8, r_bad, "-32602") != null);
}

test "CDP Page.loadEventFired is emitted after subresource CSP audit and inline scripts" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    const r1 = try engine.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Page.enable\"}");
    defer alloc.free(r1);
    const r2 = try engine.devtoolsDispatch(alloc, "{\"id\":2,\"method\":\"Security.enable\"}");
    defer alloc.free(r2);

    try engine.navigateHtmlWithHeaders(
        "https://order.test/",
        "<!doctype html><html><body><img src='https://evil.test/x.png'><script>console.log('blocked');</script></body></html>",
        .{ .content_security_policy = "default-src 'self'" },
    );

    var csp_idx: ?usize = null;
    var load_idx: ?usize = null;
    var i: usize = 0;
    while (engine.popDevToolsEvent()) |ev| : (i += 1) {
        defer alloc.free(ev);
        if (std.mem.indexOf(u8, ev, "Security.cspViolation") != null) csp_idx = i;
        if (std.mem.indexOf(u8, ev, "Page.loadEventFired") != null) load_idx = i;
    }
    try std.testing.expect(csp_idx != null);
    try std.testing.expect(load_idx != null);
    try std.testing.expect(csp_idx.? < load_idx.?);
}

test "CDP DOM.getOuterHTML escapes attribute values and text content" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtml("https://escape.test/", "<!doctype html><html><body><div id='x'></div></body></html>");
    const nid = engine.dom().getElementById("x").?;
    try engine.dom().setAttribute(nid, "data-info", "a&b \"quoted\" <tag>");

    const req = try std.fmt.allocPrint(alloc, "{{\"id\":1,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}", .{engine.state.devtools.numberOf(nid)});
    defer alloc.free(req);
    const resp = try engine.devtoolsDispatch(alloc, req);
    defer alloc.free(resp);

    // JSON string encodes quotes as \" so the HTML attribute contains &amp;, &quot;, &lt;, &gt;.
    try std.testing.expect(std.mem.indexOf(u8, resp, "data-info=\\\"a&amp;b &quot;quoted&quot; &lt;tag&gt;\\\"") != null);
}
