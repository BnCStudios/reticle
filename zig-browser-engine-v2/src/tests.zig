const std = @import("std");
const render_v2 = @import("render_v2");
const engine_mod = @import("engine_v2");
const media_v1 = @import("media_v1");
const layout_v2 = @import("layout_v2");
const storage_v2 = @import("storage_v2");

const BrowserEngine = engine_mod.BrowserEngine;
const ConsoleLevel = engine_mod.ConsoleLevel;

fn readPixelRgba(pixels: []const u8, width: u32, x: u32, y: u32) [4]u8 {
    const idx: usize = (@as(usize, y) * @as(usize, width) + @as(usize, x)) * 4;
    return .{ pixels[idx], pixels[idx + 1], pixels[idx + 2], pixels[idx + 3] };
}

test "end-to-end html + css + inline script + click mutation + renderPng pixel verification" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 200,
        .viewport_height = 140,
        .background = layout_v2.Color.white,
    });
    defer engine.deinit();

    const html =
        \\<!doctype html>
        \\<html>
        \\<head>
        \\  <title>Initial Title</title>
        \\  <style>
        \\    body { margin: 0; padding: 0; }
        \\    #btn { width: 120px; height: 60px; background-color: #cc0000; color: #ffffff; }
        \\    #btn.active { background-color: #00aa00; }
        \\  </style>
        \\</head>
        \\<body>
        \\  <div id="btn">Click Me</div>
        \\  <script>
        \\    var btn = document.getElementById("btn");
        \\    console.log("init:" + btn.textContent);
        \\    btn.addEventListener("click", function(ev) {
        \\      btn.classList.add("active");
        \\      btn.textContent = "Clicked!";
        \\      document.title = "Updated Title";
        \\      console.log("clicked:" + ev.type);
        \\    });
        \\  </script>
        \\</body>
        \\</html>
    ;

    try engine.navigateHtml("https://example.test/app", html);
    try std.testing.expectEqualStrings("https://example.test/app", engine.currentUrl());

    const title_before = try engine.titleAlloc(alloc);
    defer alloc.free(title_before);
    try std.testing.expectEqualStrings("Initial Title", title_before);

    // Render before click: #btn should be red (#cc0000) at (30, 30).
    const png_before = try engine.renderPng(alloc);
    defer alloc.free(png_before);
    try std.testing.expect(png_before.len > 32);
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\n", png_before[0..8]);

    var decoded_before = try media_v1.decodePng(alloc, png_before, .{}, .straight);
    defer decoded_before.deinit(alloc);
    try std.testing.expectEqual(@as(u32, 200), decoded_before.width);
    try std.testing.expectEqual(@as(u32, 140), decoded_before.height);
    const px_before = readPixelRgba(decoded_before.pixels, decoded_before.width, 30, 30);
    try std.testing.expect(px_before[0] > 180 and px_before[1] < 40 and px_before[2] < 40);

    // Dirty-flag layout cache check: second render without mutation should not rebuild layout.
    const rebuilds_before = engine.layoutRebuildCount();
    const rgba_cached = try engine.renderRgba(alloc);
    defer alloc.free(rgba_cached);
    try std.testing.expectEqual(rebuilds_before, engine.layoutRebuildCount());

    // Click inside #btn -> triggers JS click listener -> mutates class + text + title.
    const click_res = try engine.click(30, 30);
    try std.testing.expect(click_res.hit);
    try std.testing.expect(!click_res.default_prevented);

    const title_after = try engine.titleAlloc(alloc);
    defer alloc.free(title_after);
    try std.testing.expectEqualStrings("Updated Title", title_after);

    const btn_id = engine.dom().getElementById("btn").?;
    const btn_text = try engine.dom().getTextContent(alloc, btn_id);
    defer alloc.free(btn_text);
    try std.testing.expectEqualStrings("Clicked!", btn_text);
    try std.testing.expect(engine.dom().classListContains(btn_id, "active"));

    // Render after click: layout must rebuild and #btn at (30, 30) must now be green (#00aa00).
    const png_after = try engine.renderPng(alloc);
    defer alloc.free(png_after);
    try std.testing.expect(engine.layoutRebuildCount() > rebuilds_before);

    var decoded_after = try media_v1.decodePng(alloc, png_after, .{}, .straight);
    defer decoded_after.deinit(alloc);
    const px_after = readPixelRgba(decoded_after.pixels, decoded_after.width, 30, 30);
    try std.testing.expect(px_after[1] > 140 and px_after[0] < 40 and px_after[2] < 40);

    // Verify console captured both init and click logs.
    try std.testing.expectEqual(@as(usize, 2), engine.consoleRing().len());
    try std.testing.expectEqualStrings("init:Click Me", engine.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("clicked:click", engine.consoleRing().get(1).?.message);
}

test "live JS DOM API: querySelector, querySelectorAll, createElement, appendChild, removeChild, attributes, classList, innerHTML, dispatchEvent" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 320,
        .viewport_height = 240,
    });
    defer engine.deinit();

    const html =
        \\<!doctype html>
        \\<html><head><title>DOM API</title></head>
        \\<body>
        \\  <div id="root"><p class="item">one</p><p class="item">two</p></div>
        \\</body></html>
    ;
    try engine.navigateHtml("https://example.test/dom", html);

    _ = try engine.evalJs(
        \\var root = document.querySelector("#root");
        \\var items = document.querySelectorAll(".item");
        \\console.log("items:" + items.length);
        \\var el = document.createElement("span");
        \\el.setAttribute("id", "badge");
        \\el.setAttribute("data-role", "tag");
        \\el.textContent = "hello";
        \\el.classList.add("a");
        \\el.classList.add("b");
        \\el.classList.remove("a");
        \\var toggledOn = el.classList.toggle("c");
        \\var hasB = el.classList.contains("b");
        \\var hasA = el.classList.contains("a");
        \\console.log("cls:" + toggledOn + "," + hasB + "," + hasA);
        \\console.log("attr:" + el.getAttribute("data-role"));
        \\el.removeAttribute("data-role");
        \\console.log("attr2:" + el.getAttribute("data-role"));
        \\root.appendChild(el);
        \\var box = document.createElement("div");
        \\box.setAttribute("id", "box");
        \\box.innerHTML = "<em>hi</em>";
        \\document.body.appendChild(box);
        \\var customFired = 0;
        \\box.addEventListener("ping", function(e) { customFired = customFired + 1; });
        \\box.dispatchEvent(new Event("ping"));
        \\console.log("fired:" + customFired);
        \\root.removeChild(items[0]);
        \\console.log("after:" + document.querySelectorAll(".item").length);
    );

    const ring = engine.consoleRing();
    try std.testing.expectEqual(@as(usize, 6), ring.len());
    try std.testing.expectEqualStrings("items:2", ring.get(0).?.message);
    try std.testing.expectEqualStrings("cls:true,true,false", ring.get(1).?.message);
    try std.testing.expectEqualStrings("attr:tag", ring.get(2).?.message);
    try std.testing.expectEqualStrings("attr2:null", ring.get(3).?.message);
    try std.testing.expectEqualStrings("fired:1", ring.get(4).?.message);
    try std.testing.expectEqualStrings("after:1", ring.get(5).?.message);

    const badge_id = engine.dom().getElementById("badge").?;
    try std.testing.expect(engine.dom().classListContains(badge_id, "b"));
    try std.testing.expect(engine.dom().classListContains(badge_id, "c"));
    try std.testing.expect(!engine.dom().classListContains(badge_id, "a"));

    const box_id = engine.dom().getElementById("box").?;
    const box_text = try engine.dom().getTextContent(alloc, box_id);
    defer alloc.free(box_text);
    try std.testing.expectEqualStrings("hi", box_text);
}

test "console ring buffer captures log/warn/error and evicts oldest deterministically" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 160,
        .viewport_height = 120,
        .limits = .{
            .max_console_entries = 3,
            .max_console_message_bytes = 64,
        },
    });
    defer engine.deinit();

    try engine.navigateHtml("https://example.test/console", "<html><body></body></html>");
    _ = try engine.evalJs(
        \\console.log("first");
        \\console.warn("second");
        \\console.error("third");
        \\console.log("fourth");
    );

    const ring = engine.consoleRing();
    try std.testing.expectEqual(@as(usize, 3), ring.len());
    try std.testing.expectEqual(@as(u64, 4), ring.total_pushed);
    try std.testing.expectEqual(ConsoleLevel.warn, ring.get(0).?.level);
    try std.testing.expectEqualStrings("second", ring.get(0).?.message);
    try std.testing.expectEqual(ConsoleLevel.err, ring.get(1).?.level);
    try std.testing.expectEqualStrings("third", ring.get(1).?.message);
    try std.testing.expectEqual(ConsoleLevel.log, ring.get(2).?.level);
    try std.testing.expectEqualStrings("fourth", ring.get(2).?.message);
}

test "deterministic virtual-clock setTimeout and clearTimeout with tickTimers" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 200,
        .viewport_height = 120,
    });
    defer engine.deinit();

    const html =
        \\<html><body><div id="status">waiting</div>
        \\<script>
        \\  var el = document.getElementById("status");
        \\  var cancelledId = setTimeout(function() { console.log("should-not-run"); }, 25);
        \\  setTimeout(function() { console.log("second"); el.textContent = "done"; }, 50);
        \\  setTimeout(function() { console.log("first"); el.textContent = "halfway"; }, 10);
        \\  clearTimeout(cancelledId);
        \\</script></body></html>
    ;

    try engine.navigateHtml("https://example.test/timers", html);
    try std.testing.expectEqual(@as(usize, 0), engine.consoleRing().len());

    const fired_1 = try engine.tickTimers(20);
    try std.testing.expectEqual(@as(usize, 1), fired_1);
    try std.testing.expectEqualStrings("first", engine.consoleRing().get(0).?.message);

    const status_id = engine.dom().getElementById("status").?;
    const txt_mid = try engine.dom().getTextContent(alloc, status_id);
    defer alloc.free(txt_mid);
    try std.testing.expectEqualStrings("halfway", txt_mid);

    const fired_2 = try engine.tickTimers(40);
    try std.testing.expectEqual(@as(usize, 1), fired_2);
    try std.testing.expectEqual(@as(usize, 2), engine.consoleRing().len());
    try std.testing.expectEqualStrings("second", engine.consoleRing().get(1).?.message);

    const txt_end = try engine.dom().getTextContent(alloc, status_id);
    defer alloc.free(txt_end);
    try std.testing.expectEqualStrings("done", txt_end);
}

test "interactive session: click input focus, typeText, submitForm, link navigation, history back/forward/reload, scroll" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 300,
        .viewport_height = 120,
    });
    defer engine.deinit();

    const page1 =
        \\<!doctype html>
        \\<html><head><title>Page One</title>
        \\<style>
        \\  body { margin: 0; padding: 0; }
        \\  #q { display: block; width: 150px; height: 30px; }
        \\  #next { display: block; width: 150px; height: 30px; background: #0044cc; color: #ffffff; }
        \\  #tall { height: 500px; }
        \\</style></head>
        \\<body>
        \\  <form id="search" action="/results" method="get">
        \\    <input id="q" name="q" type="text" value="">
        \\  </form>
        \\  <a id="next" href="/page2">Go Next</a>
        \\  <div id="tall">spacer</div>
        \\</body></html>
    ;
    const page2 =
        \\<!doctype html>
        \\<html><head><title>Page Two</title></head>
        \\<body><h1 id="h">Second Page</h1></body></html>
    ;

    try engine.addRoute("https://example.test/page2", page2);
    try engine.navigateHtml("https://example.test/page1", page1);

    // Click #q to focus it, type text, and submit the form.
    const input_rect = (try engine.elementRectById("q")).?;
    const focus_click = try engine.click(input_rect.x + 5, input_rect.y + 5);
    try std.testing.expect(focus_click.hit);
    try std.testing.expect(focus_click.focused_node != 0);

    try engine.typeText("zig");
    const submitted = try engine.submitForm("#search");
    try std.testing.expect(submitted);
    const sub = engine.lastSubmission().?;
    try std.testing.expectEqualStrings("https://example.test/results?q=zig", sub.url);

    // Scroll down on tall page.
    const scrolled = try engine.scroll(0, 80);
    try std.testing.expect(scrolled);

    // Scroll back to top and click <a id="next"> to navigate to registered route.
    _ = try engine.scroll(0, -80);
    const link_rect = (try engine.elementRectById("next")).?;
    const link_click = try engine.click(link_rect.x + 5, link_rect.y + 5);
    try std.testing.expect(link_click.hit);
    try std.testing.expect(link_click.navigated);
    try std.testing.expectEqualStrings("https://example.test/page2", engine.currentUrl());

    const t2 = try engine.titleAlloc(alloc);
    defer alloc.free(t2);
    try std.testing.expectEqualStrings("Page Two", t2);

    // History navigation: back -> forward -> reload.
    try std.testing.expect(try engine.back());
    try std.testing.expectEqualStrings("https://example.test/page1", engine.currentUrl());
    try std.testing.expect(!(try engine.back()));

    try std.testing.expect(try engine.forward());
    try std.testing.expectEqualStrings("https://example.test/page2", engine.currentUrl());
    try std.testing.expect(!(try engine.forward()));

    try std.testing.expect(try engine.reload());
    try std.testing.expectEqualStrings("https://example.test/page2", engine.currentUrl());
}

test "bounded viewport validation and malformed input resilience" {
    const alloc = std.testing.allocator;
    try std.testing.expectError(error.InvalidViewport, BrowserEngine.init(alloc, .{
        .viewport_width = 0,
        .viewport_height = 100,
    }));
    try std.testing.expectError(error.InvalidViewport, BrowserEngine.init(alloc, .{
        .viewport_width = 99999,
        .viewport_height = 100,
    }));

    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 128,
        .viewport_height = 96,
    });
    defer engine.deinit();

    // Malformed HTML + broken JS must not panic or leak.
    try engine.navigateHtml("https://example.test/bad", "<div><span>unclosed<script>function( { broken</script>");
    try std.testing.expect(engine.consoleRing().len() >= 1);
    try std.testing.expectEqual(ConsoleLevel.err, engine.consoleRing().get(0).?.level);

    const summary = engine.domSummary();
    try std.testing.expect(summary.element_count >= 2);
    try std.testing.expectEqual(@as(usize, 1), summary.script_count);

    const png = try engine.renderPng(alloc);
    defer alloc.free(png);
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\n", png[0..8]);
}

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
        .initial_epoch_s = 1_700_000_000,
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
    const hero_id = engine.dom().getElementById("hero").?;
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

test "followHref on missing relative route returns navigated=false without InvalidUrl" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .ssrf_mode = .public_web,
    });
    defer engine.deinit();

    try engine.addRoute("/registered-rel", "<!doctype html><html><body><p id=\"ok\">matched</p></body></html>");
    try engine.navigateHtml(
        "https://app.example/start",
        "<!doctype html><html><body><a id=\"miss\" href=\"/missing\" style=\"display:block;width:120px;height:30px;\">Miss</a><a id=\"hit\" href=\"/registered-rel\" style=\"display:block;width:120px;height:30px;\">Hit</a></body></html>",
    );

    const miss_rect = (try engine.elementRectById("miss")).?;
    const miss_res = try engine.click(miss_rect.x + 5, miss_rect.y + 5);
    try std.testing.expect(miss_res.hit);
    try std.testing.expect(!miss_res.navigated);
    try std.testing.expectEqualStrings("https://app.example/start", engine.currentUrl());
    try std.testing.expectEqualStrings("https://app.example/missing", engine.lastNavigatedHref().?);

    const hit_rect = (try engine.elementRectById("hit")).?;
    const hit_res = try engine.click(hit_rect.x + 5, hit_rect.y + 5);
    try std.testing.expect(hit_res.hit);
    try std.testing.expect(hit_res.navigated);
    try std.testing.expectEqualStrings("https://app.example/registered-rel", engine.currentUrl());
}

test "localStorage.key and sessionStorage.key reject huge finite floats without panic" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();

    try engine.navigateHtml(
        "https://storage.example/page",
        "<!doctype html><html><body><script>localStorage.setItem('a','1');</script></body></html>",
    );

    const huge_l = try engine.evalJs("localStorage.key(1e30)");
    try std.testing.expect(huge_l == .null_val);

    const huge_s = try engine.evalJs("sessionStorage.key(1e30)");
    try std.testing.expect(huge_s == .null_val);

    const exact_u32 = try engine.evalJs("localStorage.key(4294967295)");
    try std.testing.expect(exact_u32 == .null_val);

    const valid_k = try engine.evalJs("localStorage.key(0)");
    try std.testing.expect(valid_k == .string);
    try std.testing.expectEqualStrings("a", valid_k.string.bytes);
}

test "CDP DOM methods reject out-of-range nodeId > u32 max with -32602" {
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
    try std.testing.expect(std.mem.indexOf(u8, b, "-32602") != null);
}

test "advanceEpochSeconds refreshes JS document.cookie cache after cookie expiry" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .initial_epoch_s = 1_700_000_000,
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

fn oomEnsureLayoutScenario(alloc: std.mem.Allocator) !void {
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 160,
        .viewport_height = 120,
    });
    defer engine.deinit();

    try engine.navigateHtml(
        "https://oom-layout.test/",
        "<!doctype html><html><body><div id='box'>Hello</div></body></html>",
    );
    _ = try engine.ensureLayout();

    // Mutate DOM to force a second layout rebuild + trace allocation while cached_page exists.
    _ = try engine.evalJs("document.getElementById('box').textContent = 'Updated';");
    _ = try engine.ensureLayout();
}

test "OOM resilience in ensureLayout never double-frees cached_page" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomEnsureLayoutScenario, .{});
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

fn oomNavigateHistoryScenario(alloc: std.mem.Allocator) !void {
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 120,
        .viewport_height = 80,
    });
    defer engine.deinit();

    try engine.navigateHtml("https://hist.test/1", "<!doctype html><html><body>1</body></html>");
    try engine.navigateHtml("https://hist.test/2", "<!doctype html><html><body>2</body></html>");
    try engine.navigateHtml("https://hist.test/3", "<!doctype html><html><body>3</body></html>");

    const summary = engine.domSummary();
    try std.testing.expectEqual(@as(usize, 3), summary.history_len);
    try std.testing.expectEqual(@as(?usize, 2), summary.history_index);
    try std.testing.expectEqualStrings("https://hist.test/3", engine.currentUrl());
}

test "OOM resilience in navigateHtmlWithHeaders keeps history_index synced" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomNavigateHistoryScenario, .{});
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

    const req = try std.fmt.allocPrint(alloc, "{{\"id\":1,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}", .{nid});
    defer alloc.free(req);
    const resp = try engine.devtoolsDispatch(alloc, req);
    defer alloc.free(resp);

    // JSON string encodes quotes as \" so the HTML attribute contains &amp;, &quot;, &lt;, &gt;.
    try std.testing.expect(std.mem.indexOf(u8, resp, "data-info=\\\"a&amp;b &quot;quoted&quot; &lt;tag&gt;\\\"") != null);
}

// ============================================================================
// Fetch API, AbortController/Signal, FormData & Forms, History/Location,
// Document Lifecycle, CDP Network.* Events, and OOM Sweep
// ============================================================================

test "header lists that script changes while they are read" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");
    const res = try eng.evalJs(
        \\var pair = [{ toString() { pair.length = 0; list.pop(); return "x-a"; } }, "b"];
        \\var list = [pair, ["x-c", "d"]];
        \\var h = new Headers(list);
        \\h.get("x-a") + h.has("x-c") + pair.length;
    );
    try std.testing.expectEqualStrings("bfalse0", res.string.bytes);
}

test "headers and form data that script changes while they are read" {
    var eng = try BrowserEngine.init(std.testing.allocator, .{});
    defer eng.deinit();
    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");
    const cases = [_]struct { script: []const u8, expected: []const u8 }{
        .{ .expected = "a1,b2,", .script =
        \\var o = { a: { toString() { for (var i = 0; i < 40; i++) o["x" + i] = "9"; return "1"; } }, b: "2" };
        \\new Headers(o).forEach(function(v, k) { out += k + v + ","; });
        },
        .{ .expected = "a1,", .script =
        \\var o = { a: { toString() { delete o.b; return "1"; } }, b: "2" };
        \\new Headers(o).forEach(function(v, k) { out += k + v + ","; });
        },
        .{ .expected = "41", .script =
        \\var h = new Headers({ a: "1" }), n = 0;
        \\h.forEach(function(v, k) { n++; if (k === "a") for (var i = 0; i < 40; i++) h.append("x" + i, "9"); });
        \\out += n;
        },
        .{ .expected = "41", .script =
        \\var f = new FormData(), n = 0; f.append("a", "1");
        \\f.forEach(function(v, k) { n++; if (k === "a") for (var i = 0; i < 40; i++) f.append("x" + i, "9"); });
        \\out += n;
        },
        .{ .expected = "1", .script =
        \\var f = new FormData(), n = 0; f.append("a", "1"); f.append("b", "2");
        \\f.forEach(function() { n++; f.delete("a"); f.delete("b"); });
        \\out += n;
        },
    };
    for (cases) |case| {
        errdefer std.debug.print("script: {s}\n", .{case.script});
        const script = try std.fmt.allocPrint(std.testing.allocator, "var out = '';\n{s}\nout;", .{case.script});
        defer std.testing.allocator.free(script);
        const res = try eng.evalJs(script);
        try std.testing.expectEqualStrings(case.expected, res.string.bytes);
    }
}

test "fetch API: Headers, Request, Response text/json/arrayBuffer/clone and FormData body" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example/api/echo",
        .method = "POST",
        .status = 201,
        .status_text = "Created",
        .body = "{\"ok\":true,\"items\":[1,2,3]}",
        .headers = &.{
            .{ .name = "Content-Type", .value = "application/json" },
            .{ .name = "X-Trace", .value = "t-42" },
        },
    });
    try eng.addFetchRoute(.{
        .url = "https://app.example/api/bytes",
        .method = "GET",
        .status = 200,
        .status_text = "OK",
        .body = "ABC",
        .headers = &.{.{ .name = "Content-Type", .value = "application/octet-stream" }},
    });

    try eng.navigateHtml("https://app.example/index.html", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var h = new Headers({ "X-Custom": "alpha" });
        \\h.append("x-custom", "beta");
        \\console.log("hdr:" + h.get("X-CUSTOM") + ":" + h.has("x-custom"));
        \\h.delete("X-Custom");
        \\console.log("hdr_del:" + h.has("x-custom"));
        \\
        \\var fd = new FormData();
        \\fd.append("user", "alice");
        \\fd.append("role", "eng");
        \\var req = new Request("/api/echo", { method: "post", body: fd, headers: { "X-Req": "1" } });
        \\fetch(req).then(function(resp) {
        \\  var cloned = resp.clone();
        \\  console.log("resp:" + resp.ok + ":" + resp.status + ":" + resp.statusText + ":" + resp.headers.get("x-trace"));
        \\  resp.json().then(function(data) {
        \\    console.log("json:" + data.ok + ":" + data.items.length);
        \\  });
        \\  cloned.text().then(function(txt) {
        \\    console.log("clone_len:" + txt.length);
        \\  });
        \\  resp.text().catch(function(e) {
        \\    console.log("double_read:" + e.name);
        \\  });
        \\});
        \\
        \\fetch("/api/bytes").then(function(r) {
        \\  return r.arrayBuffer();
        \\}).then(function(ab) {
        \\  console.log("ab:" + ab.byteLength + ":" + ab.bytes[0] + "," + ab.bytes[1] + "," + ab.bytes[2]);
        \\});
    );

    try std.testing.expectEqual(@as(usize, 7), eng.consoleRing().len());
    try std.testing.expectEqualStrings("hdr:alpha, beta:true", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("hdr_del:false", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("resp:true:201:Created:t-42", eng.consoleRing().get(2).?.message);
    try std.testing.expectEqualStrings("json:true:3", eng.consoleRing().get(3).?.message);
    try std.testing.expectEqualStrings("clone_len:27", eng.consoleRing().get(4).?.message);
    try std.testing.expectEqualStrings("double_read:TypeError", eng.consoleRing().get(5).?.message);
    try std.testing.expectEqualStrings("ab:3:65,66,67", eng.consoleRing().get(6).?.message);

    // Verify FormData multipart serialization was sent to /api/echo
    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 2), logs.len);
    try std.testing.expectEqualStrings("POST", logs[0].method);
    try std.testing.expect(std.mem.indexOf(u8, logs[0].content_type, "multipart/form-data; boundary=") != null);
    try std.testing.expect(std.mem.indexOf(u8, logs[0].body, "name=\"user\"\r\n\r\nalice") != null);
    try std.testing.expect(std.mem.indexOf(u8, logs[0].body, "name=\"role\"\r\n\r\neng") != null);
}

test "fetch security: CSP connect-src enforcement blocks disallowed origins" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example/api/ok",
        .body = "allowed",
    });
    try eng.addFetchRoute(.{
        .url = "https://evil.example/exfil",
        .body = "secret",
        .headers = &.{.{ .name = "Access-Control-Allow-Origin", .value = "*" }},
    });

    const sec_enable = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Security.enable\"}");
    alloc.free(sec_enable);

    try eng.navigateHtmlWithHeaders(
        "https://app.example/page",
        "<!doctype html><html><body></body></html>",
        .{ .content_security_policy = "default-src 'self'; connect-src 'self'" },
    );

    _ = try eng.evalJs(
        \\fetch("/api/ok").then(function(r) { return r.text(); }).then(function(t) { console.log("ok:" + t); });
        \\fetch("https://evil.example/exfil").then(function() {
        \\  console.log("unexpected");
        \\}).catch(function(e) {
        \\  console.log("csp_err:" + e.name);
        \\});
    );

    try std.testing.expectEqual(@as(usize, 2), eng.consoleRing().len());
    try std.testing.expectEqualStrings("ok:allowed", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("csp_err:TypeError", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqual(@as(usize, 1), eng.cspViolations().len);
    try std.testing.expectEqual(storage_v2.policy.Directive.connect_src, eng.cspViolations()[0].directive);

    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 2), logs.len);
    try std.testing.expectEqual(engine_mod.FetchOutcome.ok, logs[0].outcome);
    try std.testing.expectEqual(engine_mod.FetchOutcome.csp_blocked, logs[1].outcome);
}

test "fetch security: CORS preflight OPTIONS, actual validation, and wildcard+credentials block" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    // 1. Cross-origin route missing ACAO -> blocked
    try eng.addFetchRoute(.{
        .url = "https://api.other/no-cors-hdr",
        .body = "private",
    });

    // 2. Wildcard ACAO with credentials: "include" -> blocked
    try eng.addFetchRoute(.{
        .url = "https://api.other/wildcard",
        .body = "wild",
        .headers = &.{.{ .name = "Access-Control-Allow-Origin", .value = "*" }},
    });

    // 3. Cross-origin PUT with custom header -> triggers OPTIONS preflight
    try eng.addFetchRoute(.{
        .url = "https://api.other/secure",
        .method = "OPTIONS",
        .status = 204,
        .status_text = "No Content",
        .headers = &.{
            .{ .name = "Access-Control-Allow-Origin", .value = "https://app.example" },
            .{ .name = "Access-Control-Allow-Credentials", .value = "true" },
            .{ .name = "Access-Control-Allow-Methods", .value = "PUT, DELETE" },
            .{ .name = "Access-Control-Allow-Headers", .value = "X-Token" },
        },
    });
    try eng.addFetchRoute(.{
        .url = "https://api.other/secure",
        .method = "PUT",
        .status = 200,
        .body = "updated",
        .headers = &.{
            .{ .name = "Access-Control-Allow-Origin", .value = "https://app.example" },
            .{ .name = "Access-Control-Allow-Credentials", .value = "true" },
        },
        .set_cookies = &.{"api_sid=xyz; Path=/"},
    });

    try eng.navigateHtml("https://app.example/", "<!doctype html><html><body></body></html>");
    _ = try eng.setCookieHeader("https://api.other/", "api_auth=tok99; Path=/; SameSite=None; Secure", true);

    _ = try eng.evalJs(
        \\fetch("https://api.other/no-cors-hdr").catch(function() { console.log("blocked_no_acao"); });
        \\fetch("https://api.other/wildcard", { credentials: "include" }).catch(function() { console.log("blocked_wildcard_cred"); });
        \\fetch("https://api.other/secure", {
        \\  method: "PUT",
        \\  credentials: "include",
        \\  headers: { "X-Token": "abc" },
        \\  body: "payload"
        \\}).then(function(r) { return r.text(); }).then(function(t) { console.log("cors_ok:" + t); });
    );

    try std.testing.expectEqual(@as(usize, 3), eng.consoleRing().len());
    try std.testing.expectEqualStrings("blocked_no_acao", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("blocked_wildcard_cred", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("cors_ok:updated", eng.consoleRing().get(2).?.message);

    // Verify preflight OPTIONS was logged before the actual PUT, and Cookie was attached on PUT
    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 4), logs.len);
    try std.testing.expectEqual(engine_mod.FetchOutcome.cors_blocked, logs[0].outcome);
    try std.testing.expectEqual(engine_mod.FetchOutcome.cors_blocked, logs[1].outcome);
    try std.testing.expect(logs[2].is_preflight);
    try std.testing.expectEqualStrings("OPTIONS", logs[2].method);
    try std.testing.expectEqual(engine_mod.FetchOutcome.ok, logs[2].outcome);
    try std.testing.expect(!logs[3].is_preflight);
    try std.testing.expectEqualStrings("PUT", logs[3].method);
    try std.testing.expect(std.mem.indexOf(u8, logs[3].cookie_header, "api_auth=tok99") != null);
}

test "fetch security: SSRF blocks private IPs, metadata endpoints, loopback IPv6, and file://" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{ .ssrf_mode = .public_web });
    defer eng.deinit();

    try eng.navigateHtml("https://public.example/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var targets = [
        \\  "http://127.0.0.1/admin",
        \\  "http://169.254.169.254/latest/meta-data/",
        \\  "http://10.0.0.1/internal",
        \\  "http://[::1]/secret",
        \\  "file:///etc/passwd"
        \\];
        \\for (var i = 0; i < targets.length; i++) {
        \\  fetch(targets[i]).catch(function(e) { console.log("ssrf_blocked:" + e.name); });
        \\}
    );

    try std.testing.expectEqual(@as(usize, 5), eng.consoleRing().len());
    for (0..5) |i| {
        try std.testing.expectEqualStrings("ssrf_blocked:TypeError", eng.consoleRing().get(i).?.message);
    }
    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 5), logs.len);
    for (logs) |entry| {
        try std.testing.expectEqual(engine_mod.FetchOutcome.ssrf_blocked, entry.outcome);
    }
}

test "fetch credentials modes: omit vs same-origin vs include with document.cookie" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://shop.example/me",
        .body = "ok",
        .set_cookies = &.{"fresh=yes; Path=/"},
    });

    try eng.navigateHtml("https://shop.example/home", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\document.cookie = "sid=orig123; Path=/";
        \\fetch("/me", { credentials: "omit" });
        \\fetch("/me", { credentials: "same-origin" });
    );

    const logs = eng.fetchLogs();
    try std.testing.expectEqual(@as(usize, 2), logs.len);
    try std.testing.expectEqualStrings("", logs[0].cookie_header);
    try std.testing.expect(std.mem.indexOf(u8, logs[1].cookie_header, "sid=orig123") != null);

    // Set-Cookie from same-origin fetch updated document.cookie
    const ck = try eng.evalJs("document.cookie");
    try std.testing.expect(std.mem.indexOf(u8, ck.string.bytes, "fresh=yes") != null);
}

test "AbortController and AbortSignal.timeout cancel in-flight fetches on virtual clock" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example/slow",
        .body = "slow-data",
        .delay_ms = 100,
    });
    try eng.addFetchRoute(.{
        .url = "https://app.example/fast",
        .body = "fast-data",
        .delay_ms = 20,
    });

    const net_enable = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Network.enable\"}");
    alloc.free(net_enable);

    try eng.navigateHtml("https://app.example/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\// 1. Pre-aborted signal
        \\var pre = AbortSignal.abort("already-stopped");
        \\try { pre.throwIfAborted(); } catch (e) { console.log("threw:" + e); }
        \\fetch("/fast", { signal: pre }).catch(function(r) { console.log("pre:" + r); });
        \\
        \\// 2. Manual AbortController cancelling in-flight fetch + listeners
        \\var ctrl = new AbortController();
        \\var removedCalled = false;
        \\function removable() { removedCalled = true; }
        \\ctrl.signal.addEventListener("abort", removable);
        \\ctrl.signal.removeEventListener("abort", removable);
        \\ctrl.signal.onabort = function() { console.log("onabort:" + ctrl.signal.aborted); };
        \\ctrl.signal.addEventListener("abort", function(ev) { console.log("listener:" + ev.type + ":" + removedCalled); });
        \\fetch("/slow", { signal: ctrl.signal }).catch(function(e) { console.log("manual_abort:" + e.name); });
        \\setTimeout(function() { ctrl.abort(); }, 10);
        \\
        \\// 3. AbortSignal.timeout(30) racing a 100ms fetch
        \\var tsig = AbortSignal.timeout(30);
        \\fetch("/slow", { signal: tsig }).catch(function(e) { console.log("timeout:" + e.name); });
        \\
        \\// 4. Non-aborted 20ms fetch completes normally
        \\fetch("/fast").then(function(r) { return r.text(); }).then(function(t) { console.log("fast:" + t); });
    );

    _ = try eng.tickTimers(150);

    try std.testing.expectEqual(@as(usize, 7), eng.consoleRing().len());
    try std.testing.expectEqualStrings("threw:already-stopped", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("pre:already-stopped", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("onabort:true", eng.consoleRing().get(2).?.message);
    try std.testing.expectEqualStrings("listener:abort:false", eng.consoleRing().get(3).?.message);
    try std.testing.expectEqualStrings("manual_abort:AbortError", eng.consoleRing().get(4).?.message);
    try std.testing.expectEqualStrings("fast:fast-data", eng.consoleRing().get(5).?.message);
    try std.testing.expectEqualStrings("timeout:TimeoutError", eng.consoleRing().get(6).?.message);

    // Verify CDP Network.loadingFailed with canceled:true was emitted
    var saw_canceled = false;
    while (eng.popDevToolsEvent()) |ev_json| {
        defer alloc.free(ev_json);
        if (std.mem.indexOf(u8, ev_json, "\"Network.loadingFailed\"") != null and
            std.mem.indexOf(u8, ev_json, "\"canceled\":true") != null)
        {
            saw_canceled = true;
        }
    }
    try std.testing.expect(saw_canceled);
}

test "FormData and HTML form submission: GET query, POST urlencoded/multipart, validation, preventDefault" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    const html =
        \\<!doctype html><html><body>
        \\<form id="f-get" action="/search" method="get">
        \\  <input id="q" name="q" required minlength="3" pattern="[a-z]+" value="">
        \\  <input id="age" name="age" type="number" min="18" max="99" value="25">
        \\  <input name="skip" value="nope" disabled>
        \\</form>
        \\<form id="f-multi" action="/upload" method="post" enctype="multipart/form-data">
        \\  <input name="title" value="hello">
        \\  <input name="agree" type="checkbox" checked>
        \\</form>
        \\<form id="f-cancel" action="/cancel" method="post">
        \\  <input name="x" value="1">
        \\</form>
        \\</body></html>
    ;
    try eng.navigateHtml("https://forms.example/start", html);

    // 1. Constraint validation fails on empty required field and fires "invalid" event
    _ = try eng.evalJs(
        \\var q = document.getElementById("q");
        \\q.addEventListener("invalid", function() { console.log("invalid_fired"); });
        \\console.log("valid_empty:" + document.getElementById("f-get").checkValidity());
    );
    try std.testing.expectEqualStrings("invalid_fired", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("valid_empty:false", eng.consoleRing().get(1).?.message);
    try std.testing.expect(!(try eng.submitForm("#f-get")));

    // 2. Pattern mismatch fails ("1234" does not match [a-z]+)
    _ = try eng.evalJs("document.getElementById('q').value = '1234';");
    try std.testing.expect(!(try eng.submitForm("#f-get")));

    // 3. Range underflow fails (age = 10 < min 18)
    _ = try eng.evalJs("document.getElementById('q').value = 'ziglang'; document.getElementById('age').value = '10';");
    try std.testing.expect(!(try eng.submitForm("#f-get")));

    // 4. Valid GET submission serializes query string and skips disabled field
    _ = try eng.evalJs("document.getElementById('age').value = '30';");
    try std.testing.expect(try eng.submitForm("#f-get"));
    const sub_get = eng.lastSubmission().?;
    try std.testing.expectEqual(.GET, sub_get.method);
    try std.testing.expectEqualStrings("https://forms.example/search?q=ziglang&age=30", sub_get.url);

    // 5. FormData(formElement) reads live DOM controls
    _ = try eng.evalJs(
        \\var fd = new FormData(document.getElementById("f-get"));
        \\console.log("fd:" + fd.get("q") + ":" + fd.get("age") + ":" + fd.has("skip"));
    );
    try std.testing.expectEqualStrings("fd:ziglang:30:false", eng.consoleRing().get(eng.consoleRing().len() - 1).?.message);

    // 6. POST multipart/form-data submission
    try std.testing.expect(try eng.submitForm("#f-multi"));
    const sub_mp = eng.lastSubmission().?;
    try std.testing.expectEqual(.POST, sub_mp.method);
    try std.testing.expectEqualStrings("https://forms.example/upload", sub_mp.url);
    try std.testing.expect(sub_mp.content_type != null);
    try std.testing.expect(std.mem.startsWith(u8, sub_mp.content_type.?, "multipart/form-data; boundary="));
    try std.testing.expect(std.mem.indexOf(u8, sub_mp.body, "name=\"title\"\r\n\r\nhello") != null);
    try std.testing.expect(std.mem.indexOf(u8, sub_mp.body, "name=\"agree\"\r\n\r\non") != null);

    // 7. submit event preventDefault cancels submission
    _ = try eng.evalJs(
        \\document.getElementById("f-cancel").addEventListener("submit", function(e) {
        \\  e.preventDefault();
        \\  console.log("prevented:" + e.defaultPrevented);
        \\});
    );
    try std.testing.expect(!(try eng.submitForm("#f-cancel")));
    try std.testing.expectEqualStrings("prevented:true", eng.consoleRing().get(eng.consoleRing().len() - 1).?.message);
    // lastSubmission still points to /upload because /cancel was prevented
    try std.testing.expectEqualStrings("https://forms.example/upload", eng.lastSubmission().?.url);
}

test "history pushState/replaceState/popstate, same-origin enforcement, and window.location" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.addRoute("https://spa.example:8443/next", "<!doctype html><html><body><p>Next</p></body></html>");
    try eng.navigateHtml("https://spa.example:8443/app/view?tab=1#top", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\console.log("loc:" + location.protocol + "|" + location.hostname + "|" + location.port + "|" + location.host + "|" + location.pathname + "|" + location.search + "|" + location.hash);
        \\window.addEventListener("popstate", function(e) {
        \\  console.log("pop:" + location.pathname + ":" + (e.state ? e.state.step : "null"));
        \\});
        \\history.pushState({ step: 1 }, "", "/app/step1");
        \\history.pushState({ step: 2 }, "", "/app/step2?x=9");
        \\history.replaceState({ step: 20 }, "", "/app/step2b");
        \\console.log("state:" + history.length + ":" + history.state.step + ":" + location.pathname);
        \\try {
        \\  history.pushState({}, "", "https://evil.other/steal");
        \\} catch (e) {
        \\  console.log("xorigin:" + e.name);
        \\}
    );

    try std.testing.expectEqualStrings("loc:https:|spa.example|8443|spa.example:8443|/app/view|?tab=1|#top", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("state:3:20:/app/step2b", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("xorigin:SecurityError", eng.consoleRing().get(2).?.message);

    // Same-document back/forward triggers popstate without reloading document
    try std.testing.expect(try eng.back());
    try std.testing.expectEqualStrings("https://spa.example:8443/app/step1", eng.currentUrl());
    try std.testing.expectEqualStrings("pop:/app/step1:1", eng.consoleRing().get(3).?.message);

    try std.testing.expect(try eng.forward());
    try std.testing.expectEqualStrings("https://spa.example:8443/app/step2b", eng.currentUrl());
    try std.testing.expectEqualStrings("pop:/app/step2b:20", eng.consoleRing().get(4).?.message);

    // location.assign navigates to registered route
    _ = try eng.evalJs("location.assign('/next');");
    try std.testing.expectEqualStrings("https://spa.example:8443/next", eng.currentUrl());
}

test "document lifecycle ordering (DOMContentLoaded -> load -> beforeunload) and CDP Network.* events" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    const p_en = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Page.enable\"}");
    alloc.free(p_en);
    const n_en = try eng.devtoolsDispatch(alloc, "{\"id\":2,\"method\":\"Network.enable\"}");
    alloc.free(n_en);

    try eng.addFetchRoute(.{
        .url = "https://life.example/data",
        .body = "hello",
    });

    const page1 =
        \\<!doctype html><html><body>
        \\<script>
        \\console.log("inline:" + document.readyState);
        \\document.addEventListener("DOMContentLoaded", function() {
        \\  console.log("dcl:" + document.readyState);
        \\});
        \\window.addEventListener("load", function() {
        \\  console.log("load:" + document.readyState);
        \\});
        \\window.addEventListener("beforeunload", function() {
        \\  console.log("beforeunload");
        \\});
        \\</script>
        \\</body></html>
    ;
    try eng.navigateHtml("https://life.example/p1", page1);
    _ = try eng.evalJs("fetch('/data');");
    try eng.navigateHtml("https://life.example/p2", "<!doctype html><html><body><p>P2</p></body></html>");

    try std.testing.expectEqual(@as(usize, 4), eng.consoleRing().len());
    try std.testing.expectEqualStrings("inline:loading", eng.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("dcl:interactive", eng.consoleRing().get(1).?.message);
    try std.testing.expectEqualStrings("load:complete", eng.consoleRing().get(2).?.message);
    try std.testing.expectEqualStrings("beforeunload", eng.consoleRing().get(3).?.message);

    // Verify CDP Network.* and Page.domContentEventFired -> Page.loadEventFired events
    var saw_req_sent = false;
    var saw_resp_recv = false;
    var saw_load_fin = false;
    var dcl_idx: ?usize = null;
    var load_idx: ?usize = null;
    var idx: usize = 0;
    while (eng.popDevToolsEvent()) |ev_json| : (idx += 1) {
        defer alloc.free(ev_json);
        if (std.mem.indexOf(u8, ev_json, "\"Network.requestWillBeSent\"") != null) saw_req_sent = true;
        if (std.mem.indexOf(u8, ev_json, "\"Network.responseReceived\"") != null) saw_resp_recv = true;
        if (std.mem.indexOf(u8, ev_json, "\"Network.loadingFinished\"") != null) saw_load_fin = true;
        if (dcl_idx == null and std.mem.indexOf(u8, ev_json, "\"Page.domContentEventFired\"") != null) dcl_idx = idx;
        if (load_idx == null and std.mem.indexOf(u8, ev_json, "\"Page.loadEventFired\"") != null) load_idx = idx;
    }
    try std.testing.expect(saw_req_sent);
    try std.testing.expect(saw_resp_recv);
    try std.testing.expect(saw_load_fin);
    try std.testing.expect(dcl_idx != null and load_idx != null and dcl_idx.? < load_idx.?);
}

test "OOM sweep: FailingAllocator across fetch, AbortController, FormData, history, and CDP Network" {
    const scenario = struct {
        fn run(alloc: std.mem.Allocator) !void {
            var eng = try BrowserEngine.init(alloc, .{});
            defer eng.deinit();

            const n_en = try eng.devtoolsDispatch(alloc, "{\"id\":1,\"method\":\"Network.enable\"}");
            alloc.free(n_en);

            try eng.addFetchRoute(.{
                .url = "https://oom.example/api",
                .body = "{\"v\":1}",
                .headers = &.{.{ .name = "Content-Type", .value = "application/json" }},
            });

            try eng.navigateHtml(
                "https://oom.example/",
                "<!doctype html><html><body><form id='f' method='post' action='/go'><input name='a' required value='ok'></form></body></html>",
            );

            _ = try eng.evalJs(
                \\var ctrl = new AbortController();
                \\var fd = new FormData(document.getElementById("f"));
                \\fetch("/api", { method: "POST", body: fd, signal: ctrl.signal });
                \\history.pushState({ n: 1 }, "", "/step1");
            );
            _ = try eng.back();
            _ = try eng.submitForm("#f");
        }
    }.run;

    try std.testing.checkAllAllocationFailures(std.testing.allocator, scenario, .{});
}

test {
    _ = @import("tests_track_az.zig");
}
