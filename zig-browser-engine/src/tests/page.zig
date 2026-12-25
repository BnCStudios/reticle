const std = @import("std");
const media_mod = @import("media");
const layout_mod = @import("layout");
const engine_mod = @import("engine");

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
        .background = layout_mod.Color.white,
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

    var decoded_before = try media_mod.decodePng(alloc, png_before, .{}, .straight);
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

    var decoded_after = try media_mod.decodePng(alloc, png_after, .{}, .straight);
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

test "scripts of every document use the time zone of the engine" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{ .time_zone = .{ .offset_minutes = -330, .name = "Test Time" } });
    defer engine.deinit();
    const source = "new Date(0).toString() + new Date(1970, 0, 1).getTime()";
    const expected = "Wed Dec 31 1969 18:30:00 GMT-0530 (Test Time)19800000";
    try std.testing.expectEqualStrings(expected, (try engine.evalJs(source)).string.bytes);
    try engine.navigateHtml("https://zone.example/", "<!doctype html><p>x</p>");
    try std.testing.expectEqualStrings(expected, (try engine.evalJs(source)).string.bytes);
}

test "a page sees the clock it was given, and it moves on with its timers" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{ .initial_epoch_ms = 1_234_567_890_123 });
    defer engine.deinit();
    try expectNumber(&engine, 1_234_567_890_123, "Date.now()");
    try engine.navigateHtml("https://clock.example/",
        \\<!doctype html><script>
        \\var page = document, began = Date.now(), seen = [], frames = [];
        \\setTimeout(function () { seen.push(new Date() - began); setTimeout(function () { seen.push(new Date() - began); }, 1000); }, 250);
        \\requestAnimationFrame(function (at) { frames.push(at === Date.now() - began); });
        \\document.cookie = 'short=1; Max-Age=2';
        \\document.cookie = 'long=1; Max-Age=60';
        \\</script>
    );
    try expectNumber(&engine, 1_234_567_890_123, "began");
    _ = try engine.tickTimers(1_400);
    try std.testing.expectEqualStrings("250,1250|true", (try engine.evalJs("seen.join() + '|' + frames.join()")).string.bytes);
    try expectNumber(&engine, 1_234_567_891_523, "Date.now()");
    try std.testing.expectEqualStrings("short=1; long=1", (try engine.evalJs("page.cookie")).string.bytes);
    _ = try engine.tickTimers(600);
    try std.testing.expectEqualStrings("long=1", (try engine.evalJs("page.cookie")).string.bytes);

    // The next document begins its own timers, but not its own time.
    try engine.navigateHtml("https://clock.example/next", "<!doctype html><script>var began = Date.now();</script>");
    try expectNumber(&engine, 1_234_567_892_123, "began");
    try engine.setEpochMs(-1);
    try expectNumber(&engine, -1, "Date.now()");
    try std.testing.expectEqual(-1, engine.epochSeconds());
    try std.testing.expectEqual(0, engine.state.timers.now_ms);
}

test "timers that are late do not move the clock back or on" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{ .limits = .{ .max_timer_fires_per_tick = 1 } });
    defer engine.deinit();
    _ = try engine.evalJs("var began = Date.now(); setTimeout(function () {}, 10); setTimeout(function () {}, 20);");
    try std.testing.expectEqual(1, try engine.tickTimers(100));
    try std.testing.expectEqual(100, engine.state.timers.now_ms);
    try std.testing.expectEqual(1, try engine.tickTimers(0));
    try std.testing.expectEqual(100, engine.state.timers.now_ms);
    try expectNumber(&engine, 100, "Date.now() - began");
}

fn expectNumber(engine: *BrowserEngine, expected: f64, source: []const u8) !void {
    try std.testing.expectEqual(expected, (try engine.evalJs(source)).number);
}
