//! Authored cases for zig-browser-engine:
//! Fetch API, Headers/Request/Response, AbortController/AbortSignal,
//! FormData & HTML form constraint validation, History/Location,
//! document lifecycle (DOMContentLoaded/load), and CDP Network.* events.

const std = @import("std");
const engine_mod = @import("engine");
const storage_mod = @import("storage");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const expect = runner.expect;
const expectEq = runner.expectEq;
const expectStr = runner.expectStr;

fn testFetchHeadersRequestResponseJson(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example.test/api/items",
        .method = "POST",
        .status = 201,
        .status_text = "Created",
        .body = "{\"id\":42,\"ok\":true}",
        .headers = &.{
            .{ .name = "Content-Type", .value = "application/json" },
            .{ .name = "X-Trace-Id", .value = "tr-9001" },
        },
    });
    try eng.navigateHtml("https://app.example.test/index.html", "<!doctype html><html><body><p>App</p></body></html>");

    _ = try eng.evalJs(
        \\var fetchStatus = 0;
        \\var fetchTrace = "";
        \\var fetchId = 0;
        \\var fetchOk = false;
        \\const h = new Headers([["Accept", "application/json"], ["X-Client", "wpt"]]);
        \\const req = new Request("https://app.example.test/api/items", {
        \\  method: "POST",
        \\  headers: h,
        \\  body: JSON.stringify({ name: "widget" })
        \\});
        \\fetch(req).then((resp) => {
        \\  fetchStatus = resp.status;
        \\  fetchOk = resp.ok;
        \\  fetchTrace = resp.headers.get("x-trace-id") || "";
        \\  return resp.json();
        \\}).then((data) => {
        \\  fetchId = data.id;
        \\});
    );
    _ = try eng.tickTimers(10);

    const ok = try eng.evalJs(
        \\fetchStatus === 201 && fetchOk === true && fetchTrace === "tr-9001" && fetchId === 42
    );
    try expect(ok == .bool_val and ok.bool_val);
    try expect(eng.fetchLogs().len >= 1);
}

fn testAbortControllerPreAndInFlight(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example.test/slow",
        .status = 200,
        .body = "done",
        .delay_ms = 50,
    });
    try eng.navigateHtml("https://app.example.test/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var preAbortedReason = "";
        \\var preResolved = false;
        \\var inFlightAbortedName = "";
        \\var inFlightSettled = false;
        \\var inFlightResolved = false;
        \\var abortEventFired = false;
        \\const c1 = new AbortController();
        \\c1.signal.addEventListener("abort", () => { abortEventFired = true; });
        \\c1.abort("manual-cancel");
        \\fetch("https://app.example.test/slow", { signal: c1.signal }).then(() => {
        \\  preResolved = true;
        \\}, (e) => {
        \\  preAbortedReason = String(e);
        \\});
        \\const c2 = new AbortController();
        \\fetch("https://app.example.test/slow", { signal: c2.signal }).then(() => {
        \\  inFlightSettled = true;
        \\  inFlightResolved = true;
        \\}, (e) => {
        \\  inFlightSettled = true;
        \\  inFlightAbortedName = e && e.name ? e.name : String(e);
        \\});
    );
    // Advance less than delay_ms (50ms) to confirm c2's request is genuinely pending in-flight.
    _ = try eng.tickTimers(10);
    const pending_ok = try eng.evalJs(
        \\abortEventFired === true &&
        \\c1.signal.aborted === true &&
        \\c1.signal.reason === "manual-cancel" &&
        \\preResolved === false &&
        \\preAbortedReason === "manual-cancel" &&
        \\c2.signal.aborted === false &&
        \\inFlightSettled === false
    );
    try expect(pending_ok == .bool_val and pending_ok.bool_val);

    // Abort the pending in-flight fetch and confirm it rejects specifically with AbortError.
    _ = try eng.evalJs("c2.abort();");
    _ = try eng.tickTimers(100);

    const ok = try eng.evalJs(
        \\c2.signal.aborted === true &&
        \\inFlightSettled === true &&
        \\inFlightResolved === false &&
        \\inFlightAbortedName === "AbortError"
    );
    try expect(ok == .bool_val and ok.bool_val);
}

fn testFormDataAndConstraintValidation(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://app.example.test/signup",
        \\<!doctype html><html><body>
        \\<form id="f" action="/submit" method="post" enctype="multipart/form-data">
        \\  <input id="email" name="email" type="email" required pattern="^[^@]+@[^@]+$" value="not-an-email">
        \\  <input id="user" name="user" type="text" required minlength="3" value="alice">
        \\</form>
        \\</body></html>
    );

    const form_id = eng.dom().getElementById("f") orelse return error.MissingForm;
    const bad = try engine_mod.forms.validateForm(allocator, eng.dom(), null, form_id, false);
    try expect(!bad.valid);

    const email_id = eng.dom().getElementById("email") orelse return error.MissingEmail;
    try eng.dom().setAttribute(email_id, "value", "alice@example.test");
    const good = try engine_mod.forms.validateForm(allocator, eng.dom(), null, form_id, false);
    try expect(good.valid);

    var prepared = try engine_mod.forms.prepareSubmission(allocator, eng.dom(), form_id, null, "https://app.test/");
    defer prepared.deinit(allocator);
    try expect(std.mem.indexOf(u8, prepared.body, "name=\"email\"") != null);
    try expect(std.mem.indexOf(u8, prepared.body, "alice@example.test") != null);

    const js_ok = try eng.evalJs(
        \\const fd = new FormData();
        \\fd.append("k", "v1");
        \\fd.append("k", "v2");
        \\fd.set("solo", "only");
        \\const hasBefore = fd.has("k") && fd.get("k") === "v1" && fd.getAll("k").join(",") === "v1,v2";
        \\fd.delete("k");
        \\hasBefore && !fd.has("k") && fd.get("solo") === "only"
    );
    try expect(js_ok == .bool_val and js_ok.bool_val);
}

fn testHistoryPushReplaceBackForwardLocation(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://app.example.test/home?tab=1#top", "<!doctype html><html><body><p>Home</p></body></html>");

    const ok = try eng.evalJs(
        \\const initOk = location.pathname === "/home" && location.search === "?tab=1" && location.hash === "#top";
        \\history.pushState({ step: 2 }, "", "/step2?x=9#s2");
        \\const pushOk = location.pathname === "/step2" && location.search === "?x=9" && location.hash === "#s2" && history.length === 2;
        \\history.replaceState({ step: 2, edited: true }, "", "/step2b");
        \\const replaceOk = location.pathname === "/step2b" && history.length === 2;
        \\initOk && pushOk && replaceOk
    );
    try expect(ok == .bool_val and ok.bool_val);

    try expect(try eng.back());
    try expectStr("https://app.example.test/home?tab=1#top", eng.currentUrl());
    try expect(try eng.forward());
    try expectStr("https://app.example.test/step2b", eng.currentUrl());
}

fn testDocumentLifecycleDomContentLoadedAndLoad(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://app.example.test/life",
        \\<!doctype html><html><body>
        \\<script>
        \\  window.__events = [];
        \\  document.addEventListener("DOMContentLoaded", () => window.__events.push("dcl:" + document.readyState));
        \\  window.addEventListener("load", () => window.__events.push("load:" + document.readyState));
        \\</script>
        \\<p>Ready</p>
        \\</body></html>
    );
    _ = try eng.tickTimers(10);

    const ready = try eng.evalJs("document.readyState === 'complete'");
    try expect(ready == .bool_val and ready.bool_val);
    const ev = try eng.evalJs("window.__events.join('|')");
    try expect(ev == .string);
    try expect(std.mem.indexOf(u8, ev.string.bytes, "dcl:") != null);
    try expect(std.mem.indexOf(u8, ev.string.bytes, "load:") != null);
}

fn testCdpNetworkEventsAndPageLifecycle(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.addFetchRoute(.{
        .url = "https://app.example.test/data.json",
        .status = 200,
        .body = "{\"ok\":true}",
        .headers = &.{.{ .name = "Content-Type", .value = "application/json" }},
    });

    const r1 = try eng.devtoolsDispatch(allocator, "{\"id\":1,\"method\":\"Network.enable\"}");
    defer allocator.free(r1);
    const r2 = try eng.devtoolsDispatch(allocator, "{\"id\":2,\"method\":\"Page.enable\"}");
    defer allocator.free(r2);

    try eng.navigateHtml("https://app.example.test/cdp", "<!doctype html><html><body><p>CDP</p></body></html>");
    _ = try eng.evalJs("fetch('https://app.example.test/data.json').then(r => r.text());");
    _ = try eng.tickTimers(10);

    var saw_req = false;
    var saw_resp = false;
    var saw_finished = false;
    var saw_dcl = false;
    while (eng.popDevToolsEvent()) |ev_json| {
        defer allocator.free(ev_json);
        if (std.mem.indexOf(u8, ev_json, "Network.requestWillBeSent") != null) saw_req = true;
        if (std.mem.indexOf(u8, ev_json, "Network.responseReceived") != null) saw_resp = true;
        if (std.mem.indexOf(u8, ev_json, "Network.loadingFinished") != null) saw_finished = true;
        if (std.mem.indexOf(u8, ev_json, "Page.domContentEventFired") != null) saw_dcl = true;
    }

    try expect(saw_req);
    try expect(saw_resp);
    try expect(saw_finished);
    try expect(saw_dcl);
}

fn testStorageEventCrossContextFanout(allocator: std.mem.Allocator) !void {
    var shared = storage_mod.StorageManager.init(allocator, .{});
    defer shared.deinit();

    var ctx_a = try engine_mod.BrowserEngine.init(allocator, .{
        .context_id = 10,
        .shared_storage = &shared,
    });
    defer ctx_a.deinit();

    var ctx_b = try engine_mod.BrowserEngine.init(allocator, .{
        .context_id = 20,
        .shared_storage = &shared,
    });
    defer ctx_b.deinit();

    var ctx_other = try engine_mod.BrowserEngine.init(allocator, .{
        .context_id = 30,
        .shared_storage = &shared,
    });
    defer ctx_other.deinit();

    const html =
        \\<!doctype html><html><body>
        \\<script>
        \\  window.__events = [];
        \\  window.addEventListener("storage", function(e) {
        \\    window.__events.push(e.key + ":" + e.oldValue + "->" + e.newValue + "@" + e.url);
        \\  });
        \\</script></body></html>
    ;

    try ctx_a.navigateHtml("https://app.example/tab1", html);
    try ctx_b.navigateHtml("https://app.example/tab2", html);
    try ctx_other.navigateHtml("https://other.example/tab3", html);

    _ = try ctx_a.evalJs(
        \\localStorage.setItem("theme", "dark");
        \\localStorage.setItem("theme", "solarized");
        \\localStorage.removeItem("theme");
    );

    try expectEq(usize, 0, try ctx_a.deliverStorageEvents());
    try expectEq(usize, 0, try ctx_other.deliverStorageEvents());
    try expectEq(usize, 3, try ctx_b.deliverStorageEvents());

    const joined = try ctx_b.evalJs("window.__events.join('|')");
    try expect(joined == .string);
    try expectStr(
        "theme:null->dark@https://app.example/tab1|theme:dark->solarized@https://app.example/tab1|theme:solarized->null@https://app.example/tab1",
        joined.string.bytes,
    );
}

fn testCacheStorageOpenPutMatchDelete(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://cache.example/app", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(
        \\window.__res = {};
        \\caches.open("v1").then(function(cache) {
        \\  return cache.put("/api/data?q=1", {
        \\    status: 200,
        \\    statusText: "OK",
        \\    headers: { "content-type": "application/json", "x-custom": "yes" },
        \\    body: '{"ok":true,"n":42}'
        \\  }).then(function() {
        \\    return caches.has("v1");
        \\  }).then(function(hasV1) {
        \\    window.__res.hasV1 = hasV1;
        \\    return caches.keys();
        \\  }).then(function(keys) {
        \\    window.__res.cacheNames = keys.join(",");
        \\    return cache.match("/api/data", { ignoreSearch: true });
        \\  }).then(function(resp) {
        \\    window.__res.status = resp.status;
        \\    window.__res.hdr = resp.headers.get("x-custom");
        \\    return resp.json();
        \\  }).then(function(parsed) {
        \\    window.__res.n = parsed.n;
        \\    return cache.delete("/api/data?q=1");
        \\  }).then(function(deleted) {
        \\    window.__res.deleted = deleted;
        \\    return caches.match("/api/data?q=1");
        \\  }).then(function(afterDel) {
        \\    window.__res.afterDelUndefined = (afterDel === undefined);
        \\  });
        \\});
    );

    const ok = try eng.evalJs(
        \\window.__res.hasV1 === true &&
        \\window.__res.cacheNames === "v1" &&
        \\window.__res.status === 200 &&
        \\window.__res.hdr === "yes" &&
        \\window.__res.n === 42 &&
        \\window.__res.deleted === true &&
        \\window.__res.afterDelUndefined === true
    );
    try expect(ok == .bool_val and ok.bool_val);

    // Cross-origin isolation
    try eng.navigateHtml("https://other.example/app", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs("caches.has('v1').then(function(h){ window.__hasOther = h; });");
    const other = try eng.evalJs("window.__hasOther");
    try expect(other == .bool_val and !other.bool_val);
}

fn testIndexedDbUpgradeIndexRangeAbort(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://idb.example/app", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(
        \\window.__idb = {};
        \\var req = indexedDB.open("notes", 1);
        \\req.onupgradeneeded = function(ev) {
        \\  var db = ev.target.result;
        \\  var store = db.createObjectStore("items", { keyPath: "id", autoIncrement: true });
        \\  store.createIndex("by_tag", "tag", { unique: false });
        \\  window.__idb.upgraded = ev.oldVersion + "->" + ev.newVersion;
        \\};
        \\req.onsuccess = function(ev) {
        \\  var db = ev.target.result;
        \\  var tx = db.transaction(["items"], "readwrite");
        \\  var s = tx.objectStore("items");
        \\  s.put({ id: 1, tag: "work", title: "Alpha" });
        \\  s.put({ id: 2, tag: "home", title: "Beta" });
        \\  s.put({ id: 3, tag: "work", title: "Gamma" });
        \\  tx.commit();
        \\
        \\  var badTx = db.transaction("items", "readwrite");
        \\  badTx.objectStore("items").put({ id: 99, tag: "ghost", title: "Ghost" });
        \\  badTx.abort();
        \\
        \\  var rtx = db.transaction("items", "readonly");
        \\  var rs = rtx.objectStore("items");
        \\  rs.get(2).onsuccess = function(e) { window.__idb.item2 = e.target.result.title; };
        \\  rs.get(99).onsuccess = function(e) { window.__idb.ghostMissing = (e.target.result === undefined); };
        \\  rs.count().onsuccess = function(e) { window.__idb.total = e.target.result; };
        \\  rs.getAll(IDBKeyRange.bound(1, 2, false, false)).onsuccess = function(e) {
        \\    window.__idb.rangeLen = e.target.result.length;
        \\  };
        \\  rs.index("by_tag").getAll("work").onsuccess = function(e) {
        \\    window.__idb.workCount = e.target.result.length;
        \\  };
        \\  rtx.commit();
        \\};
    );

    const ok = try eng.evalJs(
        \\window.__idb.upgraded === "0->1" &&
        \\window.__idb.item2 === "Beta" &&
        \\window.__idb.ghostMissing === true &&
        \\window.__idb.total === 3 &&
        \\window.__idb.rangeLen === 2 &&
        \\window.__idb.workCount === 2
    );
    try expect(ok == .bool_val and ok.bool_val);

    _ = try eng.evalJs(
        \\indexedDB.databases().then(function(list) {
        \\  window.__idb.dbListLen = list.length;
        \\  var del = indexedDB.deleteDatabase("notes");
        \\  del.onsuccess = function(e) { window.__idb.deleted = e.target.result; };
        \\});
    );
    const del_ok = try eng.evalJs("window.__idb.dbListLen === 1 && window.__idb.deleted === true");
    try expect(del_ok == .bool_val and del_ok.bool_val);
}

fn testTimersIntervalRafMicrotaskOrder(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{
        .limits = .{
            .max_timers = 16,
            .max_timer_fires_per_tick = 32,
            .max_raf_callbacks = 16,
            .frame_interval_ms = 16,
        },
    });
    defer eng.deinit();

    try eng.navigateHtml("https://loop.example/", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(
        \\window.__log = [];
        \\queueMicrotask(function() { window.__log.push("micro1"); });
        \\Promise.resolve().then(function() { window.__log.push("prom1"); });
        \\window.__log.push("sync");
        \\
        \\var ivCount = 0;
        \\var ivId = setInterval(function() {
        \\  ivCount += 1;
        \\  window.__log.push("iv" + ivCount);
        \\  if (ivCount === 3) clearInterval(ivId);
        \\}, 10);
        \\
        \\var cancelledRaf = requestAnimationFrame(function() { window.__log.push("BAD_RAF"); });
        \\cancelAnimationFrame(cancelledRaf);
        \\requestAnimationFrame(function(ts) {
        \\  window.__log.push("raf1@" + ts);
        \\  requestAnimationFrame(function(ts2) {
        \\    window.__log.push("raf2@" + ts2);
        \\  });
        \\});
    );

    const pre = try eng.evalJs("window.__log.join(',')");
    try expect(pre == .string);
    try expectStr("sync,micro1,prom1", pre.string.bytes);

    const fired = try eng.tickTimers(35);
    try expectEq(usize, 5, fired);
    try expectEq(usize, 0, eng.activeRafCount());

    const full = try eng.evalJs("window.__log.join(',')");
    try expect(full == .string);
    try expectStr("sync,micro1,prom1,iv1,raf1@16,iv2,iv3,raf2@32", full.string.bytes);
}

fn testUrlAndUrlSearchParams(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://url.example/", "<!doctype html><html><body></body></html>");
    const ok = try eng.evalJs(
        \\var u = new window.URL("/api/search?q=zig&page=1&drop=yes#results", "https://url.example:8443");
        \\u.searchParams.set("page", "2");
        \\u.searchParams.append("tag", "wpt");
        \\u.searchParams.delete("drop");
        \\u.hostname === "url.example" &&
        \\u.port === "8443" &&
        \\u.pathname === "/api/search" &&
        \\u.hash === "#results" &&
        \\u.searchParams.get("q") === "zig" &&
        \\u.searchParams.get("page") === "2" &&
        \\u.searchParams.get("tag") === "wpt" &&
        \\u.searchParams.has("drop") === false &&
        \\u.toString() === "https://url.example:8443/api/search?q=zig&page=2&tag=wpt#results"
    );
    try expect(ok == .bool_val and ok.bool_val);
}

fn testEventSourceSseStreaming(allocator: std.mem.Allocator) !void {
    var parser = engine_mod.SseParser.init(allocator, .{});
    defer parser.deinit();
    var sse_events: std.ArrayList(engine_mod.SseEvent) = .empty;
    defer {
        for (sse_events.items) |*e| e.deinit(allocator);
        sse_events.deinit(allocator);
    }
    try parser.feed(
        "\xEF\xBB\xBF:comment line\r\nid: 7\r\nevent: update\r\ndata: line1\r\ndata: line2\r\nretry: 1500\r\n\r\nid: bad\x00id\ndata: second\n\n",
        &sse_events,
    );
    try expectEq(usize, 2, sse_events.items.len);
    try expectStr("update", sse_events.items[0].event_type);
    try expectStr("line1\nline2", sse_events.items[0].data);
    try expectStr("7", sse_events.items[0].last_event_id);
    try expectEq(u64, 1500, parser.retry_ms);
    try expectStr("message", sse_events.items[1].event_type);
    try expectStr("second", sse_events.items[1].data);
    try expectStr("7", sse_events.items[1].last_event_id);

    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();
    try eng.addEventSourceRoute(.{
        .url = "https://stream.example/sse?topic=news",
        .status = 200,
        .initial_chunk = "id: 1\ndata: hello\n\n",
    });
    try eng.navigateHtml("https://stream.example/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\window.__sseLog = [];
        \\var es = new EventSource("https://stream.example/sse?topic=news");
        \\es.onopen = function() { window.__sseLog.push("open"); };
        \\es.onmessage = function(e) { window.__sseLog.push("msg:" + e.lastEventId + ":" + e.data); };
        \\es.addEventListener("alert", function(e) { window.__sseLog.push("alert:" + e.data); });
    );

    try expectEq(usize, 1, try eng.pushEventSourceChunk("https://stream.example/sse?topic=news", "event: alert\ndata: boom\n\n"));
    const sse_log = try eng.evalJs("window.__sseLog.join(',')");
    try expect(sse_log == .string);
    try expectStr("open,msg:1:hello,alert:boom", sse_log.string.bytes);
}

fn testWebSocketRfc6455HandshakeAndFrames(allocator: std.mem.Allocator) !void {
    const accept = try engine_mod.computeWebSocketAccept("dGhlIHNhbXBsZSBub25jZQ==");
    try expectStr("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", &accept);
    try expect(engine_mod.verifyWebSocketAccept("dGhlIHNhbXBsZSBub25jZQ==", "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="));
    try expect(!engine_mod.verifyWebSocketAccept("dGhlIHNhbXBsZSBub25jZQ==", "wrong"));

    const big_payload: [300]u8 = @splat('A');
    const wire = try engine_mod.encodeWsFrameAlloc(allocator, .text, true, &big_payload, .{ 0x12, 0x34, 0x56, 0x78 }, 4096);
    defer allocator.free(wire);
    var decoded = try engine_mod.decodeWsFrameAlloc(allocator, wire, 4096);
    defer decoded.frame.deinit(allocator);
    try expectEq(engine_mod.WsOpcode, .text, decoded.frame.opcode);
    try expect(decoded.frame.fin);
    try expect(decoded.frame.masked);
    try expectStr(&big_payload, decoded.frame.payload);
    try expect(std.meta.isError(engine_mod.encodeWsFrameAlloc(allocator, .ping, false, "hi", null, 1024)));
    try expect(std.meta.isError(engine_mod.encodeWsFrameAlloc(allocator, .ping, true, &@as([126]u8, @splat('x')), null, 1024)));

    var eng = try engine_mod.BrowserEngine.init(allocator, .{});
    defer eng.deinit();
    try eng.addWebSocketRoute(.{
        .url = "wss://stream.example/ws",
        .subprotocol = "chat.v1",
        .auto_open = true,
    });
    try eng.navigateHtml("https://stream.example/", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(
        \\window.__wsLog = [];
        \\var ws = new WebSocket("wss://stream.example/ws");
        \\ws.onopen = function() {
        \\  window.__wsLog.push("open:" + ws.protocol);
        \\  ws.send("ping-from-js");
        \\};
        \\ws.onmessage = function(e) { window.__wsLog.push("rx:" + e.data); };
        \\ws.onclose = function(e) { window.__wsLog.push("close:" + e.code + ":" + e.reason); };
        \\window.__ws = ws;
    );

    try eng.deliverWebSocketText("wss://stream.example/ws", "hello-client");
    const ping_wire = try engine_mod.encodeWsFrameAlloc(allocator, .ping, true, "hb", null, 1024);
    defer allocator.free(ping_wire);
    try eng.deliverWebSocketFrame("wss://stream.example/ws", ping_wire);
    _ = try eng.evalJs("window.__ws.close(1000, 'done');");

    const ws_log = try eng.evalJs("window.__wsLog.join(',')");
    try expect(ws_log == .string);
    try expectStr("open:chat.v1,rx:hello-client,close:1000:done", ws_log.string.bytes);

    const sent = eng.wsSentFrames();
    try expectEq(usize, 3, sent.len);
    try expectEq(engine_mod.WsOpcode, .text, sent[0].opcode);
    try expectStr("ping-from-js", sent[0].payload);
    try expectEq(engine_mod.WsOpcode, .pong, sent[1].opcode);
    try expectStr("hb", sent[1].payload);
    try expectEq(engine_mod.WsOpcode, .close, sent[2].opcode);
}

fn testCdpPageDomResolveRuntimeCallFunctionOn(allocator: std.mem.Allocator) !void {
    var eng = try engine_mod.BrowserEngine.init(allocator, .{
        .viewport_width = 320,
        .viewport_height = 200,
    });
    defer eng.deinit();

    try eng.addRoute(
        "https://cdp.example/home",
        "<!doctype html><html><head><title>CDP Home</title></head><body><h1 id=\"hdr\" data-role=\"banner\">Hello CDP</h1></body></html>",
    );

    const nav_resp = try eng.devtoolsDispatch(allocator, "{\"id\":1,\"method\":\"Page.navigate\",\"params\":{\"url\":\"https://cdp.example/home\"}}");
    defer allocator.free(nav_resp);
    try expect(std.mem.indexOf(u8, nav_resp, "\"frameId\":\"main-frame\"") != null);

    const ft_resp = try eng.devtoolsDispatch(allocator, "{\"id\":2,\"method\":\"Page.getFrameTree\"}");
    defer allocator.free(ft_resp);
    try expect(std.mem.indexOf(u8, ft_resp, "https://cdp.example/home") != null);

    const shot_resp = try eng.devtoolsDispatch(allocator, "{\"id\":3,\"method\":\"Page.captureScreenshot\"}");
    defer allocator.free(shot_resp);
    try expect(std.mem.indexOf(u8, shot_resp, "\"data\":\"iVBORw0KGgo") != null);

    const doc_resp = try eng.devtoolsDispatch(allocator, "{\"id\":4,\"method\":\"DOM.getDocument\",\"params\":{\"depth\":2}}");
    defer allocator.free(doc_resp);
    var doc_parsed = try std.json.parseFromSlice(std.json.Value, allocator, doc_resp, .{});
    defer doc_parsed.deinit();
    const root_node_id = doc_parsed.value.object.get("result").?.object.get("root").?.object.get("nodeId").?.integer;

    const qs_req = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":5,\"method\":\"DOM.querySelector\",\"params\":{{\"nodeId\":{d},\"selector\":\"#hdr\"}}}}",
        .{root_node_id},
    );
    defer allocator.free(qs_req);
    const qs_resp = try eng.devtoolsDispatch(allocator, qs_req);
    defer allocator.free(qs_resp);
    var qs_parsed = try std.json.parseFromSlice(std.json.Value, allocator, qs_resp, .{});
    defer qs_parsed.deinit();
    const hdr_id = qs_parsed.value.object.get("result").?.object.get("nodeId").?.integer;

    const outer_req = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":6,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}",
        .{hdr_id},
    );
    defer allocator.free(outer_req);
    const outer_resp = try eng.devtoolsDispatch(allocator, outer_req);
    defer allocator.free(outer_resp);
    try expect(std.mem.indexOf(u8, outer_resp, "Hello CDP") != null);

    const resolve_req = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":7,\"method\":\"DOM.resolveNode\",\"params\":{{\"nodeId\":{d}}}}}",
        .{hdr_id},
    );
    defer allocator.free(resolve_req);
    const resolve_resp = try eng.devtoolsDispatch(allocator, resolve_req);
    defer allocator.free(resolve_resp);
    var resolve_parsed = try std.json.parseFromSlice(std.json.Value, allocator, resolve_resp, .{});
    defer resolve_parsed.deinit();
    const hdr_oid = resolve_parsed.value.object.get("result").?.object.get("object").?.object.get("objectId").?.string;

    const call_req = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":8,\"method\":\"Runtime.callFunctionOn\",\"params\":{{\"objectId\":\"{s}\",\"functionDeclaration\":\"function(suffix){{ this.textContent = this.textContent + suffix; return {{ role: this.getAttribute('data-role'), text: this.textContent }}; }}\",\"arguments\":[{{\"value\":\"!\"}}],\"returnByValue\":true}}}}",
        .{hdr_oid},
    );
    defer allocator.free(call_req);
    const call_resp = try eng.devtoolsDispatch(allocator, call_req);
    defer allocator.free(call_resp);
    try expect(std.mem.indexOf(u8, call_resp, "\"role\":\"banner\"") != null);
    try expect(std.mem.indexOf(u8, call_resp, "\"text\":\"Hello CDP!\"") != null);

    const eval_resp = try eng.devtoolsDispatch(allocator, "{\"id\":9,\"method\":\"Runtime.evaluate\",\"params\":{\"expression\":\"[1,2,3]\",\"returnByValue\":true}}");
    defer allocator.free(eval_resp);
    try expect(std.mem.indexOf(u8, eval_resp, "\"value\":[1,2,3]") != null);

    const rel_req = try std.fmt.allocPrint(
        allocator,
        "{{\"id\":10,\"method\":\"Runtime.releaseObject\",\"params\":{{\"objectId\":\"{s}\"}}}}",
        .{hdr_oid},
    );
    defer allocator.free(rel_req);
    const rel_resp = try eng.devtoolsDispatch(allocator, rel_req);
    defer allocator.free(rel_resp);
    try expect(std.mem.indexOf(u8, rel_resp, "\"result\":{}") != null);
}

pub const cases = [_]TestCase{
    .{
        .subsystem = .engine,
        .id = "engine/fetch-headers-request-response-json",
        .related_upstream = .{ .repo = .wpt, .path = "fetch/api/basic/request-headers.any.js", .blob = "f6a7fe1494bb61d6d7c7e52be070954828ed9e52" },
        .style = .wpt,
        .name = "Fetch API Headers, Request, Response.status/headers/json over deterministic route",
        .run_fn = testFetchHeadersRequestResponseJson,
    },
    .{
        .subsystem = .engine,
        .id = "engine/abort-controller-pre-and-inflight",
        .related_upstream = .{ .repo = .wpt, .path = "fetch/api/abort/general.any.js", .blob = "5d085cd2de20e0b55d426aff14232ccb1b0b2ebb" },
        .style = .wpt,
        .name = "AbortController and AbortSignal pre-aborted and in-flight fetch cancellation",
        .run_fn = testAbortControllerPreAndInFlight,
    },
    .{
        .subsystem = .engine,
        .id = "engine/formdata-and-constraint-validation",
        .related_upstream = .{ .repo = .wpt, .path = "xhr/formdata/append.any.js", .blob = "6871f69df591cc468e5fd99ae6456d48ad96e3a9" },
        .style = .wpt,
        .name = "FormData CRUD, HTML form constraint validation, and multipart/form-data encoding",
        .run_fn = testFormDataAndConstraintValidation,
    },
    .{
        .subsystem = .engine,
        .id = "engine/history-pushstate-popstate-location",
        .related_upstream = .{ .repo = .wpt, .path = "html/browsers/history/the-history-interface/001.html", .blob = "cf2f5231057581f3b7d4bf37b4bc84c42459fd73" },
        .style = .wpt,
        .name = "History pushState/replaceState/back/forward and Location URL components",
        .run_fn = testHistoryPushReplaceBackForwardLocation,
    },
    .{
        .subsystem = .engine,
        .id = "engine/document-lifecycle-domcontentloaded-load",
        .related_upstream = .{ .repo = .wpt, .path = "html/syntax/parsing/DOMContentLoaded-defer.html", .blob = "44946adf4e76d0b3512149626473c6737231e1f1" },
        .style = .wpt,
        .name = "Document lifecycle DOMContentLoaded, load events, and readyState complete",
        .run_fn = testDocumentLifecycleDomContentLoadedAndLoad,
    },
    .{
        .subsystem = .engine,
        .id = "engine/cdp-network-events-and-page-lifecycle",
        .style = .cdp,
        .name = "CDP Network.requestWillBeSent/responseReceived/loadingFinished and Page.domContentEventFired",
        .run_fn = testCdpNetworkEventsAndPageLifecycle,
    },
    .{
        .subsystem = .engine,
        .id = "engine/storage-event-cross-context-fanout",
        .related_upstream = .{ .repo = .wpt, .path = "webstorage/event_local_key.html", .blob = "84512da2d2d5b7b1d739c5ebb7495872dcfc25d6" },
        .style = .wpt,
        .name = "Cross-context localStorage StorageEvent fan-out and origin isolation",
        .run_fn = testStorageEventCrossContextFanout,
    },
    .{
        .subsystem = .engine,
        .id = "engine/cache-storage-open-put-match-delete",
        .related_upstream = .{ .repo = .wpt, .path = "service-workers/cache-storage/cache-match.https.any.js", .blob = "9ca45903cbb101810488ced4b31bb9f34957b1ef" },
        .style = .wpt,
        .name = "CacheStorage open/put/has/keys/match(ignoreSearch)/delete and origin isolation",
        .run_fn = testCacheStorageOpenPutMatchDelete,
    },
    .{
        .subsystem = .engine,
        .id = "engine/indexeddb-upgrade-index-range-abort",
        .related_upstream = .{ .repo = .wpt, .path = "IndexedDB/idbtransaction_abort.any.js", .blob = "1f14bbe4d5dd7c82a9fea8dc96cc6e63362d2104" },
        .style = .wpt,
        .name = "IndexedDB upgrade, secondary index, IDBKeyRange.bound, commit, and abort rollback",
        .run_fn = testIndexedDbUpgradeIndexRangeAbort,
    },
    .{
        .subsystem = .engine,
        .id = "engine/timers-interval-raf-microtask-order",
        .style = .wpt,
        .name = "Deterministic setInterval, requestAnimationFrame, cancelAnimationFrame, and queueMicrotask ordering",
        .run_fn = testTimersIntervalRafMicrotaskOrder,
    },
    .{
        .subsystem = .engine,
        .id = "engine/url-and-urlsearchparams",
        .related_upstream = .{ .repo = .wpt, .path = "url/url-constructor.any.js", .blob = "b4b639b813e9752db24c38e94dcf57c084ee52fd" },
        .style = .wpt,
        .name = "WHATWG URL relative resolution and URLSearchParams set/append/delete serialization",
        .run_fn = testUrlAndUrlSearchParams,
    },
    .{
        .subsystem = .engine,
        .id = "engine/eventsource-sse-streaming",
        .related_upstream = .{ .repo = .wpt, .path = "eventsource/format-data-before-final-empty-line.any.js", .blob = "5a4d84d28d3bc2ac0a70aba339e32819b59a76ac" },
        .style = .wpt,
        .name = "EventSource SSE parser (BOM/CRLF/multiline/retry) and live chunk dispatch",
        .run_fn = testEventSourceSseStreaming,
    },
    .{
        .subsystem = .engine,
        .id = "engine/websocket-rfc6455-handshake-and-frames",
        .related_upstream = .{ .repo = .wpt, .path = "websockets/Send-data.any.js", .blob = "a606ada310d2e529a6325df4679dc4ab83ddd6ac" },
        .style = .wpt,
        .name = "WebSocket RFC 6455 handshake, masked/extended framing, auto-pong, and JS close",
        .run_fn = testWebSocketRfc6455HandshakeAndFrames,
    },
    .{
        .subsystem = .engine,
        .id = "engine/cdp-page-dom-resolve-runtime-callfunctionon",
        .style = .cdp,
        .name = "CDP Page.navigate/captureScreenshot, DOM.resolveNode, and Runtime.callFunctionOn",
        .run_fn = testCdpPageDomResolveRuntimeCallFunctionOn,
    },
};
