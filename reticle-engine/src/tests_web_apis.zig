const std = @import("std");
const engine_mod = @import("engine");
const storage_mod = @import("storage");

const BrowserEngine = engine_mod.BrowserEngine;

test "cross-context localStorage StorageEvent fan-out and origin isolation" {
    const alloc = std.testing.allocator;
    var shared = storage_mod.StorageManager.init(alloc, .{});
    defer shared.deinit();

    var ctx_a = try BrowserEngine.init(alloc, .{
        .context_id = 10,
        .shared_storage = &shared,
    });
    defer ctx_a.deinit();

    var ctx_b = try BrowserEngine.init(alloc, .{
        .context_id = 20,
        .shared_storage = &shared,
    });
    defer ctx_b.deinit();

    var ctx_other = try BrowserEngine.init(alloc, .{
        .context_id = 30,
        .shared_storage = &shared,
    });
    defer ctx_other.deinit();

    const html =
        \\<!doctype html><html><body><div id="out"></div>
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

    // Mutate localStorage in ctx_a
    _ = try ctx_a.evalJs(
        \\localStorage.setItem("theme", "dark");
        \\localStorage.setItem("theme", "solarized");
        \\localStorage.removeItem("theme");
    );

    // Mutating context should NOT receive its own storage events
    try std.testing.expectEqual(@as(usize, 0), try ctx_a.deliverStorageEvents());
    // Cross-origin context should NOT receive storage events
    try std.testing.expectEqual(@as(usize, 0), try ctx_other.deliverStorageEvents());
    // Same-origin sibling context MUST receive all 3 events in order
    try std.testing.expectEqual(@as(usize, 3), try ctx_b.deliverStorageEvents());

    const joined = try ctx_b.evalJs("window.__events.join('|')");
    try std.testing.expectEqualStrings(
        "theme:null->dark@https://app.example/tab1|theme:dark->solarized@https://app.example/tab1|theme:solarized->null@https://app.example/tab1",
        joined.string.bytes,
    );

    // The pages have one localStorage together, but each its own sessionStorage.
    _ = try ctx_a.evalJs("localStorage.setItem('both', 1); sessionStorage.setItem('own', 'a')");
    _ = try ctx_b.evalJs("sessionStorage.setItem('own', 'b')");
    for ([_]struct { *BrowserEngine, []const u8 }{ .{ &ctx_a, "1a1" }, .{ &ctx_b, "1b1" }, .{ &ctx_other, "nullnull0" } }) |page| {
        const seen = try page[0].evalJs("'' + localStorage.getItem('both') + sessionStorage.getItem('own') + sessionStorage.length");
        try std.testing.expectEqualStrings(page[1], seen.string.bytes);
    }
    try std.testing.expectEqualStrings("a", (try ctx_a.getStorageItem(.session, "own")).?);
}

test "CacheStorage JS bindings (caches & Cache) with origin isolation" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();

    try eng.navigateHtml("https://cache.example/app", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(
        \\window.__res = {};
        \\caches.open("v1").then(function(cache) {
        \\  return cache.put("/api/data?q=1", new Response('{"ok":true,"n":42}', {
        \\    status: 200,
        \\    statusText: "OK",
        \\    headers: { "content-type": "application/json", "x-custom": "yes" }
        \\  })).then(function() {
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
        \\    return cache.keys();
        \\  }).then(function(reqs) {
        \\    window.__res.keyCount = reqs.length;
        \\    return cache.delete("/api/data?q=1");
        \\  }).then(function(deleted) {
        \\    window.__res.deleted = deleted;
        \\    return caches.match("/api/data?q=1");
        \\  }).then(function(afterDel) {
        \\    window.__res.afterDelUndefined = (afterDel === undefined);
        \\  });
        \\});
    );

    try std.testing.expectEqual(true, (try eng.evalJs("window.__res.hasV1")).bool_val);
    try std.testing.expectEqualStrings("v1", (try eng.evalJs("window.__res.cacheNames")).string.bytes);
    try std.testing.expectEqual(@as(f64, 200), (try eng.evalJs("window.__res.status")).number);
    try std.testing.expectEqualStrings("yes", (try eng.evalJs("window.__res.hdr")).string.bytes);
    try std.testing.expectEqual(@as(f64, 42), (try eng.evalJs("window.__res.n")).number);
    try std.testing.expectEqual(@as(f64, 1), (try eng.evalJs("window.__res.keyCount")).number);
    try std.testing.expectEqual(true, (try eng.evalJs("window.__res.deleted")).bool_val);
    try std.testing.expectEqual(true, (try eng.evalJs("window.__res.afterDelUndefined")).bool_val);

    // Origin isolation: navigating to another origin cannot see v1
    try eng.navigateHtml("https://other.example/app", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs("caches.has('v1').then(function(h){ window.__hasOther = h; });");
    try std.testing.expectEqual(false, (try eng.evalJs("window.__hasOther")).bool_val);
}

test "IndexedDB-lite JS bindings with upgrade, indexes, key ranges, and abort rollback" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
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
        \\  window.__idb.dbName = db.name;
        \\  window.__idb.dbVer = db.version;
        \\  var tx = db.transaction(["items"], "readwrite");
        \\  var s = tx.objectStore("items");
        \\  s.put({ id: 1, tag: "work", title: "Alpha" });
        \\  s.put({ id: 2, tag: "home", title: "Beta" });
        \\  s.put({ id: 3, tag: "work", title: "Gamma" });
        \\  tx.commit();
        \\
        \\  // Aborted transaction must NOT persist
        \\  var badTx = db.transaction("items", "readwrite");
        \\  badTx.objectStore("items").put({ id: 99, tag: "ghost", title: "Ghost" });
        \\  badTx.abort();
        \\
        \\  // Read back via key, range, and secondary index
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

    try std.testing.expectEqualStrings("0->1", (try eng.evalJs("window.__idb.upgraded")).string.bytes);
    try std.testing.expectEqualStrings("notes", (try eng.evalJs("window.__idb.dbName")).string.bytes);
    try std.testing.expectEqual(@as(f64, 1), (try eng.evalJs("window.__idb.dbVer")).number);
    try std.testing.expectEqualStrings("Beta", (try eng.evalJs("window.__idb.item2")).string.bytes);
    try std.testing.expectEqual(true, (try eng.evalJs("window.__idb.ghostMissing")).bool_val);
    try std.testing.expectEqual(@as(f64, 3), (try eng.evalJs("window.__idb.total")).number);
    try std.testing.expectEqual(@as(f64, 2), (try eng.evalJs("window.__idb.rangeLen")).number);
    try std.testing.expectEqual(@as(f64, 2), (try eng.evalJs("window.__idb.workCount")).number);

    // Check databases() and deleteDatabase()
    _ = try eng.evalJs(
        \\indexedDB.databases().then(function(list) {
        \\  window.__idb.dbListLen = list.length;
        \\  var del = indexedDB.deleteDatabase("notes");
        \\  del.onsuccess = function(e) { window.__idb.deleted = e.target.result; };
        \\});
    );
    try std.testing.expectEqual(@as(f64, 1), (try eng.evalJs("window.__idb.dbListLen")).number);
    try std.testing.expectEqual(true, (try eng.evalJs("window.__idb.deleted")).bool_val);
}

test "deterministic setInterval, queueMicrotask, and requestAnimationFrame" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{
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

    // Microtasks drained right after evalJs before any timer tick
    try std.testing.expectEqualStrings("sync,micro1,prom1", (try eng.evalJs("window.__log.join(',')")).string.bytes);

    // Advance virtual clock by 35ms:
    // t=10: iv1, t=16: raf1@16 (schedules raf2 for next frame t=32), t=20: iv2, t=30: iv3 (clears iv), t=32: raf2@32
    const fired = try eng.tickTimers(35);
    try std.testing.expectEqual(@as(usize, 5), fired);
    try std.testing.expectEqual(@as(usize, 0), eng.activeRafCount());

    const full_log = (try eng.evalJs("window.__log.join(',')")).string.bytes;
    try std.testing.expectEqualStrings(
        "sync,micro1,prom1,iv1,raf1@16,iv2,iv3,raf2@32",
        full_log,
    );
}

test "WHATWG URL/URLSearchParams, SSE EventSource parser, and RFC 6455 WebSocket" {
    const alloc = std.testing.allocator;

    // 1. Pure-Zig RFC 6455 handshake test vector (RFC 6455 Section 1.3)
    const accept = try engine_mod.computeWebSocketAccept("dGhlIHNhbXBsZSBub25jZQ==");
    try std.testing.expectEqualStrings("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", &accept);
    try std.testing.expect(engine_mod.verifyWebSocketAccept("dGhlIHNhbXBsZSBub25jZQ==", "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="));
    try std.testing.expect(!engine_mod.verifyWebSocketAccept("dGhlIHNhbXBsZSBub25jZQ==", "wrong"));

    // 2. Pure-Zig RFC 6455 frame encode/decode (masked + 16-bit extended length + control frame guards)
    const big_payload: [300]u8 = @splat('A');
    const wire = try engine_mod.encodeWsFrameAlloc(alloc, .text, true, &big_payload, .{ 0x12, 0x34, 0x56, 0x78 }, 4096);
    defer alloc.free(wire);
    var decoded = try engine_mod.decodeWsFrameAlloc(alloc, wire, 4096);
    defer decoded.frame.deinit(alloc);
    try std.testing.expectEqual(engine_mod.WsOpcode.text, decoded.frame.opcode);
    try std.testing.expect(decoded.frame.fin);
    try std.testing.expect(decoded.frame.masked);
    try std.testing.expectEqualStrings(&big_payload, decoded.frame.payload);
    try std.testing.expectError(
        error.ControlFrameFragmented,
        engine_mod.encodeWsFrameAlloc(alloc, .ping, false, "hi", null, 1024),
    );
    try std.testing.expectError(
        error.ControlFrameTooLarge,
        engine_mod.encodeWsFrameAlloc(alloc, .ping, true, &@as([126]u8, @splat('x')), null, 1024),
    );

    // 3. Pure-Zig SSE Parser (BOM, CRLF, multi-line data, comments, NUL-id ignore, retry)
    var parser = engine_mod.SseParser.init(alloc, .{});
    defer parser.deinit();
    var sse_events: std.ArrayList(engine_mod.SseEvent) = .empty;
    defer {
        for (sse_events.items) |*e| e.deinit(alloc);
        sse_events.deinit(alloc);
    }
    try parser.feed(
        "\xEF\xBB\xBF:comment line\r\nid: 7\r\nevent: update\r\ndata: line1\r\ndata: line2\r\nretry: 1500\r\n\r\nid: bad\x00id\ndata: second\n\n",
        &sse_events,
    );
    try std.testing.expectEqual(@as(usize, 2), sse_events.items.len);
    try std.testing.expectEqualStrings("update", sse_events.items[0].event_type);
    try std.testing.expectEqualStrings("line1\nline2", sse_events.items[0].data);
    try std.testing.expectEqualStrings("7", sse_events.items[0].last_event_id);
    try std.testing.expectEqual(@as(u64, 1500), parser.retry_ms);
    try std.testing.expectEqualStrings("message", sse_events.items[1].event_type);
    try std.testing.expectEqualStrings("second", sse_events.items[1].data);
    try std.testing.expectEqualStrings("7", sse_events.items[1].last_event_id);

    // 4. Engine JS bindings for URL/URLSearchParams, EventSource, and WebSocket
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();
    try eng.addEventSourceRoute(.{
        .url = "https://stream.example/sse?topic=news",
        .status = 200,
        .initial_chunk = "id: 1\ndata: hello\n\n",
    });
    try eng.addWebSocketRoute(.{
        .url = "wss://stream.example/ws",
        .subprotocol = "chat.v1",
        .auto_open = true,
    });
    try eng.navigateHtml("https://stream.example/", "<!doctype html><html><body></body></html>");

    _ = try eng.evalJs(
        \\var u = new window.URL("/sse?topic=news&x=1", "https://stream.example");
        \\u.searchParams.delete("x");
        \\window.__sseUrl = u.toString();
        \\window.__sseLog = [];
        \\var es = new EventSource(u);
        \\es.onopen = function() { window.__sseLog.push("open"); };
        \\es.onmessage = function(e) { window.__sseLog.push("msg:" + e.lastEventId + ":" + e.data); };
        \\es.addEventListener("alert", function(e) { window.__sseLog.push("alert:" + e.data); });
        \\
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

    try std.testing.expectEqualStrings("https://stream.example/sse?topic=news", (try eng.evalJs("window.__sseUrl")).string.bytes);
    // Push live SSE chunk + live WebSocket text + server ping (auto-pong) + JS close
    try std.testing.expectEqual(@as(usize, 1), try eng.pushEventSourceChunk("https://stream.example/sse?topic=news", "event: alert\ndata: boom\n\n"));
    try std.testing.expectEqualStrings("open,msg:1:hello,alert:boom", (try eng.evalJs("window.__sseLog.join(',')")).string.bytes);

    try eng.deliverWebSocketText("wss://stream.example/ws", "hello-client");
    const ping_wire = try engine_mod.encodeWsFrameAlloc(alloc, .ping, true, "hb", null, 1024);
    defer alloc.free(ping_wire);
    try eng.deliverWebSocketFrame("wss://stream.example/ws", ping_wire);
    _ = try eng.evalJs("window.__ws.close(1000, 'done');");

    try std.testing.expectEqualStrings("open:chat.v1,rx:hello-client,close:1000:done", (try eng.evalJs("window.__wsLog.join(',')")).string.bytes);
    // Outbound frames: text("ping-from-js"), auto-pong("hb"), close(1000, "done")
    const sent = eng.wsSentFrames();
    try std.testing.expectEqual(@as(usize, 3), sent.len);
    try std.testing.expectEqual(engine_mod.WsOpcode.text, sent[0].opcode);
    try std.testing.expectEqualStrings("ping-from-js", sent[0].payload);
    try std.testing.expectEqual(engine_mod.WsOpcode.pong, sent[1].opcode);
    try std.testing.expectEqualStrings("hb", sent[1].payload);
    try std.testing.expectEqual(engine_mod.WsOpcode.close, sent[2].opcode);
}

test "WebSocket frames keep their bytes in both directions" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{});
    defer eng.deinit();
    const url = "wss://stream.example/ws";
    try eng.addWebSocketRoute(.{ .url = url, .subprotocol = "", .auto_open = true });
    try eng.navigateHtml("https://stream.example/", "<!doctype html><html><body></body></html>");
    _ = try eng.evalJs(
        \\window.log = [];
        \\var ws = new WebSocket("wss://stream.example/ws");
        \\ws.onopen = function() {
        \\  var bytes = new Uint8Array([255, 0, 254]);
        \\  ws.send(bytes.buffer);
        \\  ws.send(bytes.subarray(1));
        \\  ws.send(new DataView(bytes.buffer, 2));
        \\  ws.send("\ud83dx");
        \\};
        \\ws.onmessage = function(e) {
        \\  window.log.push(e.data instanceof ArrayBuffer ? new Uint8Array(e.data).join() : JSON.stringify(e.data));
        \\};
    );
    for ([_]engine_mod.WsOpcode{ .binary, .text }) |opcode| {
        const wire = try engine_mod.encodeWsFrameAlloc(alloc, opcode, true, "\xFF\x00\xFE", null, 1024);
        defer alloc.free(wire);
        try eng.deliverWebSocketFrame(url, wire);
    }
    try std.testing.expectEqualStrings("255,0,254 \"\u{FFFD}\\u0000\u{FFFD}\" arraybuffer", (try eng.evalJs("window.log.join(' ') + ' ' + ws.binaryType")).string.bytes);

    const sent = eng.wsSentFrames();
    const expected = [_]struct { engine_mod.WsOpcode, []const u8 }{
        .{ .binary, "\xFF\x00\xFE" }, .{ .binary, "\x00\xFE" }, .{ .binary, "\xFE" }, .{ .text, "\u{FFFD}x" },
    };
    try std.testing.expectEqual(expected.len, sent.len);
    for (expected, sent) |want, frame| {
        try std.testing.expectEqual(want[0], frame.opcode);
        try std.testing.expectEqualStrings(want[1], frame.payload);
    }
}

test "CDP parity (Page, DOM, DOM.resolveNode, Runtime.evaluate, Runtime.callFunctionOn)" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{
        .viewport_width = 320,
        .viewport_height = 200,
    });
    defer eng.deinit();

    try eng.addRoute("https://cdp.example/home",
        \\<!doctype html><html><head><title>CDP Home</title></head>
        \\<body><h1 id="hdr" data-role="banner">Hello CDP</h1></body></html>
    );

    // 1. Page.navigate + Page.getFrameTree + Page.captureScreenshot
    const nav_resp = try eng.devtoolsDispatch(alloc,
        \\{"id":1,"method":"Page.navigate","params":{"url":"https://cdp.example/home"}}
    );
    defer alloc.free(nav_resp);
    try std.testing.expect(std.mem.indexOf(u8, nav_resp, "\"frameId\":\"main-frame\"") != null);

    const ft_resp = try eng.devtoolsDispatch(alloc,
        \\{"id":2,"method":"Page.getFrameTree"}
    );
    defer alloc.free(ft_resp);
    try std.testing.expect(std.mem.indexOf(u8, ft_resp, "https://cdp.example/home") != null);

    const shot_resp = try eng.devtoolsDispatch(alloc,
        \\{"id":3,"method":"Page.captureScreenshot"}
    );
    defer alloc.free(shot_resp);
    // PNG magic bytes base64-encode starting with "iVBORw0KGgo"
    try std.testing.expect(std.mem.indexOf(u8, shot_resp, "\"data\":\"iVBORw0KGgo") != null);

    // 2. DOM.getDocument -> DOM.querySelector -> DOM.getOuterHTML -> DOM.resolveNode
    const doc_resp = try eng.devtoolsDispatch(alloc,
        \\{"id":4,"method":"DOM.getDocument","params":{"depth":2}}
    );
    defer alloc.free(doc_resp);
    var doc_parsed = try std.json.parseFromSlice(std.json.Value, alloc, doc_resp, .{});
    defer doc_parsed.deinit();
    const root_node_id = doc_parsed.value.object.get("result").?.object.get("root").?.object.get("nodeId").?.integer;

    const qs_req = try std.fmt.allocPrint(
        alloc,
        "{{\"id\":5,\"method\":\"DOM.querySelector\",\"params\":{{\"nodeId\":{d},\"selector\":\"#hdr\"}}}}",
        .{root_node_id},
    );
    defer alloc.free(qs_req);
    const qs_resp = try eng.devtoolsDispatch(alloc, qs_req);
    defer alloc.free(qs_resp);
    var qs_parsed = try std.json.parseFromSlice(std.json.Value, alloc, qs_resp, .{});
    defer qs_parsed.deinit();
    const hdr_id = qs_parsed.value.object.get("result").?.object.get("nodeId").?.integer;

    const outer_req = try std.fmt.allocPrint(
        alloc,
        "{{\"id\":6,\"method\":\"DOM.getOuterHTML\",\"params\":{{\"nodeId\":{d}}}}}",
        .{hdr_id},
    );
    defer alloc.free(outer_req);
    const outer_resp = try eng.devtoolsDispatch(alloc, outer_req);
    defer alloc.free(outer_resp);
    try std.testing.expect(std.mem.indexOf(u8, outer_resp, "Hello CDP") != null);

    const resolve_req = try std.fmt.allocPrint(
        alloc,
        "{{\"id\":7,\"method\":\"DOM.resolveNode\",\"params\":{{\"nodeId\":{d}}}}}",
        .{hdr_id},
    );
    defer alloc.free(resolve_req);
    const resolve_resp = try eng.devtoolsDispatch(alloc, resolve_req);
    defer alloc.free(resolve_resp);
    var resolve_parsed = try std.json.parseFromSlice(std.json.Value, alloc, resolve_resp, .{});
    defer resolve_parsed.deinit();
    const hdr_oid = resolve_parsed.value.object.get("result").?.object.get("object").?.object.get("objectId").?.string;

    // 3. Runtime.callFunctionOn bound to resolved DOM element + arguments + returnByValue
    const call_req = try std.fmt.allocPrint(
        alloc,
        "{{\"id\":8,\"method\":\"Runtime.callFunctionOn\",\"params\":{{\"objectId\":\"{s}\",\"functionDeclaration\":\"function(suffix){{ this.textContent = this.textContent + suffix; return {{ role: this.getAttribute('data-role'), text: this.textContent }}; }}\",\"arguments\":[{{\"value\":\"!\"}}],\"returnByValue\":true}}}}",
        .{hdr_oid},
    );
    defer alloc.free(call_req);
    const call_resp = try eng.devtoolsDispatch(alloc, call_req);
    defer alloc.free(call_resp);
    try std.testing.expect(std.mem.indexOf(u8, call_resp, "\"role\":\"banner\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, call_resp, "\"text\":\"Hello CDP!\"") != null);

    // 4. Runtime.evaluate with returnByValue + Runtime.releaseObject
    const eval_resp = try eng.devtoolsDispatch(alloc,
        \\{"id":9,"method":"Runtime.evaluate","params":{"expression":"[1,2,3]","returnByValue":true}}
    );
    defer alloc.free(eval_resp);
    try std.testing.expect(std.mem.indexOf(u8, eval_resp, "\"value\":[1,2,3]") != null);

    const rel_req = try std.fmt.allocPrint(
        alloc,
        "{{\"id\":10,\"method\":\"Runtime.releaseObject\",\"params\":{{\"objectId\":\"{s}\"}}}}",
        .{hdr_oid},
    );
    defer alloc.free(rel_req);
    const rel_resp = try eng.devtoolsDispatch(alloc, rel_req);
    defer alloc.free(rel_resp);
    try std.testing.expect(std.mem.indexOf(u8, rel_resp, "\"result\":{}") != null);
}

test "full multi-subsystem E2E transaction (HTML+CSS+Layout+JS+DOM+Storage+Fetch+Streaming+CDP)" {
    const alloc = std.testing.allocator;
    var eng = try BrowserEngine.init(alloc, .{
        .viewport_width = 400,
        .viewport_height = 240,
    });
    defer eng.deinit();

    const api_headers = [_]engine_mod.FetchHeader{
        .{ .name = "content-type", .value = "application/json" },
    };
    try eng.addFetchRoute(.{
        .url = "https://e2e.example/api/user",
        .status = 200,
        .headers = &api_headers,
        .set_cookies = &.{"sid=tok42; Path=/"},
        .body = "{\"user\":\"Ada\"}",
    });
    try eng.addEventSourceRoute(.{
        .url = "https://e2e.example/events",
        .status = 200,
        .initial_chunk = "data: ready\n\n",
    });

    try eng.navigateHtml("https://e2e.example/index.html",
        \\<!doctype html><html><head><style>
        \\  #card { width: 200px; height: 60px; background: #224488; color: #ffffff; }
        \\</style></head><body>
        \\  <div id="card">loading</div>
        \\  <script>
        \\    localStorage.setItem("boot", "1");
        \\    document.cookie = "client=ok; Path=/";
        \\    fetch("/api/user").then(function(r){ return r.json(); }).then(function(d){
        \\      window.__user = d.user;
        \\      return caches.open("e2e").then(function(c){
        \\        return c.put("/api/user", new Response(JSON.stringify(d)));
        \\      });
        \\    });
        \\    var es = new EventSource("https://e2e.example/events");
        \\    es.onmessage = function(e) { window.__sse = e.data; };
        \\    requestAnimationFrame(function(ts) {
        \\      document.getElementById("card").textContent = (window.__user || "?") + ":" + (window.__sse || "?") + "@" + ts;
        \\    });
        \\  </script>
        \\</body></html>
    );

    _ = try eng.stepAnimationFrame();
    const text = (try eng.evalJs("document.getElementById('card').textContent")).string.bytes;
    try std.testing.expectEqualStrings("Ada:ready@16", text);

    // Verify cookie from both document.cookie and Fetch Set-Cookie
    const cookie_hdr = try eng.cookieHeaderAlloc(alloc, "https://e2e.example/api/user", .{ .is_http_api = true, .is_same_site = true });
    defer alloc.free(cookie_hdr);
    try std.testing.expect(std.mem.indexOf(u8, cookie_hdr, "sid=tok42") != null);
    try std.testing.expect(std.mem.indexOf(u8, cookie_hdr, "client=ok") != null);

    // Verify layout & render
    const rect = (try eng.elementRectById("card")).?;
    try std.testing.expectEqual(@as(f32, 200), rect.w);
    try std.testing.expectEqual(@as(f32, 60), rect.h);
    const png = try eng.renderPng(alloc);
    defer alloc.free(png);
    try std.testing.expect(png.len > 32);
}

fn oomTrackAzStreamingScenario(alloc: std.mem.Allocator) !void {
    var parser = engine_mod.SseParser.init(alloc, .{});
    defer parser.deinit();
    var events: std.ArrayList(engine_mod.SseEvent) = .empty;
    defer {
        for (events.items) |*e| e.deinit(alloc);
        events.deinit(alloc);
    }
    try parser.feed("id: 1\nevent: ping\ndata: hi\ndata: there\n\n", &events);

    const wire = try engine_mod.encodeWsFrameAlloc(alloc, .text, true, "hello-ws", .{ 1, 2, 3, 4 }, 1024);
    defer alloc.free(wire);
    var dec = try engine_mod.decodeWsFrameAlloc(alloc, wire, 1024);
    defer dec.frame.deinit(alloc);
}

fn oomTrackAzEngineScenario(alloc: std.mem.Allocator) !void {
    var eng = try BrowserEngine.init(alloc, .{
        .viewport_width = 160,
        .viewport_height = 120,
    });
    defer eng.deinit();

    try eng.addEventSourceRoute(.{
        .url = "https://oom.example/sse",
        .status = 200,
        .initial_chunk = "data: ok\n\n",
    });
    try eng.addWebSocketRoute(.{
        .url = "wss://oom.example/ws",
        .subprotocol = "v1",
        .auto_open = true,
    });
    try eng.navigateHtml(
        "https://oom.example/",
        "<!doctype html><html><body><p id='p'>hi</p></body></html>",
    );

    _ = try eng.evalJs(
        \\caches.open("c").then(function(c){ return c.put("/x", new Response("ok")); });
        \\var r = indexedDB.open("d", 1);
        \\r.onupgradeneeded = function(e){ e.target.result.createObjectStore("s", { keyPath: "k" }); };
        \\var id = setInterval(function(){ clearInterval(id); }, 5);
        \\requestAnimationFrame(function(){});
        \\queueMicrotask(function(){});
        \\var es = new EventSource("https://oom.example/sse");
        \\var ws = new WebSocket("wss://oom.example/ws");
    );
    _ = try eng.tickTimers(20);
    const cdp = try eng.devtoolsDispatch(alloc,
        \\{"id":1,"method":"Runtime.callFunctionOn","params":{"functionDeclaration":"function(x){ return x + 1; }","arguments":[{"value":41}],"returnByValue":true}}
    );
    defer alloc.free(cdp);
}

test "OOM sweep: FailingAllocator on SSE parser and WebSocket frame codec" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomTrackAzStreamingScenario, .{});
}

test "OOM sweep: FailingAllocator on storage, timers, streaming, and CDP callFunctionOn" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomTrackAzEngineScenario, .{});
}

test "shared local storage agrees across scripts and DevTools" {
    const a = std.testing.allocator;
    var shared = storage_mod.StorageManager.init(a, .{});
    defer shared.deinit();
    var first = try BrowserEngine.init(a, .{ .context_id = 1, .shared_storage = &shared });
    defer first.deinit();
    var second = try BrowserEngine.init(a, .{ .context_id = 2, .shared_storage = &shared });
    defer second.deinit();
    var other = try BrowserEngine.init(a, .{});
    defer other.deinit();
    for ([_]*BrowserEngine{ &first, &second, &other }) |page| try page.navigateHtml("https://site.example/", "");
    const brand = try first.evalJs(
        \\[localStorage, sessionStorage].every(s => {
        \\  if (!(s instanceof Storage)) return false;
        \\  return ["key","getItem","setItem","removeItem"].every(name => {
        \\    try { Storage.prototype[name].call(s); } catch (e) { return e instanceof TypeError; }
        \\    return false;
        \\  });
        \\})
    );
    try std.testing.expect(brand.bool_val);
    _ = try first.evalJs("localStorage.setItem('k','v'); sessionStorage.setItem('k','one')");
    _ = try second.evalJs("sessionStorage.setItem('k','two')");
    _ = try other.evalJs("localStorage.setItem('k','other')");
    try std.testing.expectEqualStrings("v", (try second.evalJs("localStorage.getItem('k')")).string.bytes);
    const usage = try second.devtoolsDispatch(a,
        \\{"id":1,"method":"Storage.getUsageAndQuota"}
    );
    defer a.free(usage);
    try std.testing.expect(std.mem.indexOf(u8, usage, "\"localStorageLength\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, usage, "\"localStorageBytes\":2") != null);
    const cleared = try second.devtoolsDispatch(a,
        \\{"id":2,"method":"Storage.clearDataForOrigin","params":{"origin":"https://site.example","storageTypes":"local_storage"}}
    );
    defer a.free(cleared);
    const both = "[localStorage.getItem('k'),sessionStorage.getItem('k')].join()";
    try std.testing.expectEqualStrings(",one", (try first.evalJs(both)).string.bytes);
    try std.testing.expectEqualStrings(",two", (try second.evalJs(both)).string.bytes);
    try std.testing.expectEqualStrings("other,", (try other.evalJs(both)).string.bytes);
}

test "initial page has a complete blank HTML document" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    try std.testing.expectEqualStrings("about:blank,complete,HTML,HEAD,BODY", (try engine.evalJs("[document.URL,document.readyState,document.documentElement.tagName,document.head.tagName,document.body.tagName].join()")).string.bytes);
}

test "only the first legend escapes fieldset disabling across focus, validation and submission" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/",
        \\<form action=/sent><fieldset disabled><div></div><legend><input id=a name=a value=yes></legend>
        \\<legend><input id=b required name=b></legend><input id=c name=c required></fieldset></form>
    );
    const state = try engine.evalJs(
        \\[...document.querySelectorAll("input")].map(e => {
        \\  e.focus();
        \\  return [e.disabled,e.matches(":disabled"),e.willValidate,document.activeElement===e].join();
        \\}).join("/")
    );
    try std.testing.expectEqualStrings("false,false,true,true/false,true,false,false/false,true,false,false", state.string.bytes);
    try std.testing.expect(try engine.submitForm("form"));
    try std.testing.expectEqualStrings("https://site.example/sent?a=yes", engine.lastSubmission().?.url);
}

const api = engine_mod.popups;
const PopupHost = struct {
    finds: usize = 0,
    actions: usize = 0,
    fn open(_: *anyopaque, _: *const api.Opening) anyerror!?u64 {
        return null;
    }
    fn find(ctx: *anyopaque, _: []const u8) ?u64 {
        const self: *PopupHost = @ptrCast(@alignCast(ctx));
        self.finds += 1;
        return 2;
    }
    fn isOpen(_: *anyopaque, _: u64) bool {
        return true;
    }
    fn act(ctx: *anyopaque, _: u64, _: api.Act) anyerror!void {
        const self: *PopupHost = @ptrCast(@alignCast(ctx));
        self.actions += 1;
    }
    fn close(_: *anyopaque) anyerror!void {}
};

test "frames cannot borrow top-level popup access" {
    var host: PopupHost = .{};
    var engine = try BrowserEngine.init(std.testing.allocator, .{
        .opener = 1,
        .popups = .{ .ctx = &host, .open = PopupHost.open, .find = PopupHost.find, .isOpen = PopupHost.isOpen, .act = PopupHost.act, .close = PopupHost.close },
    });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/",
        \\<iframe sandbox="allow-scripts" srcdoc="<script>try { open('/x','named') } catch {} try { top.opener.close() } catch {} try { top.opener.location='https://site.example/' } catch {} parent.postMessage('ran','*')</script>"></iframe>
        \\<script>var seen=''; onmessage=e=>seen=e.data</script>
    );
    _ = try engine.tickTimers(0);
    try std.testing.expectEqualStrings("ran", (try engine.evalJs("seen")).string.bytes);
    try std.testing.expectEqual(0, host.finds);
    try std.testing.expectEqual(0, host.actions);
    _ = try engine.evalJs("opener.close()");
    try std.testing.expectEqual(1, host.actions);
}

test "oversized popup messages release the requested origin once" {
    var host: PopupHost = .{};
    var engine = try BrowserEngine.init(std.testing.allocator, .{
        .opener = 1,
        .popups = .{ .ctx = &host, .open = PopupHost.open, .find = PopupHost.find, .isOpen = PopupHost.isOpen, .act = PopupHost.act, .close = PopupHost.close },
    });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "");
    const result = try engine.evalJs(
        \\(() => {
        \\  const piece = "x".repeat(1024 * 1024);
        \\  try { opener.postMessage(Array(65).fill(piece), "https://site.example"); }
        \\  catch (e) { return e.name; }
        \\  return "sent";
        \\})()
    );
    try std.testing.expectEqualStrings("DataCloneError", result.string.bytes);
}

test "storage key uses an unsigned long and submit buttons validate outside datalists" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<button></button><datalist><input></datalist>");
    try std.testing.expectEqualStrings("first,true,false", (try engine.evalJs(
        \\localStorage.setItem("first", "value");
        \\[localStorage.key(2**32),document.querySelector("button").willValidate,document.querySelector("input").willValidate].join()
    )).string.bytes);
}

test "atob and btoa turn bytes into base64 and back" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<script>const thrown = (f) => { try { return f(); } catch (e) { return e.name; } };</script>");
    for ([_][2][]const u8{
        .{ "btoa('') + btoa('a') + btoa('ab') + btoa('abc') + btoa('\\0\\xff')", "YQ==YWI=YWJjAP8=" },
        .{ "atob('YQ==') + atob('YQ') + atob(' Y W\\tJ\\nj ') + atob('')", "aaabc" },
        .{ "[...atob('AP+A')].map((c) => c.charCodeAt(0)).join()", "0,255,128" },
        // The key of a page on tldraw.com's login service.
        .{ "atob('Y2xlcmsuc2l0ZS5leGFtcGxlJA')", "clerk.site.example$" },
        .{ "btoa(null) + btoa(12)", "bnVsbA==MTI=" },
        .{ "[() => btoa('\\u0100'), () => atob('a'), () => atob('YQ='), () => atob('YQ==='), () => atob('Y-_='), () => atob('Y=Q=')].map(thrown).join()", "InvalidCharacterError,InvalidCharacterError,InvalidCharacterError,InvalidCharacterError,InvalidCharacterError,InvalidCharacterError" },
        .{ "[() => atob(), () => btoa()].map(thrown).join()", "TypeError,TypeError" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try std.testing.expectEqualStrings(case[1], (try engine.evalJs(case[0])).string.bytes);
    }
}

fn expectDrawnText(engine: *BrowserEngine, expected: []const u8) !void {
    const page = try engine.ensureLayout();
    var drawn: std.ArrayList(u8) = .empty;
    defer drawn.deinit(std.testing.allocator);
    for (page.render_list.commands.items) |cmd| try drawn.appendSlice(std.testing.allocator, cmd.text);
    try std.testing.expectEqualStrings(expected, drawn.items);
}

test "a closed select draws the live selectedIndex" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/",
        \\<select id=s><div><option selected>Aa<option>Bb</div><optgroup label="Theme"><option>Dark</option></optgroup></select>
        \\<script>const s = document.getElementById('s'), o = document.createElement('option');
        \\o.text = 'Light'; o.selected = true; s.add(o);</script>
    );
    for ([_][2][]const u8{
        .{ "s.selectedIndex", "Light" },
        .{ "s.selectedIndex = 2", "Dark" },
        .{ "s.selectedIndex = 1", "Bb" },
        .{ "s.selectedIndex = -1", "" },
        .{ "s.options[0].selected = true", "Aa" },
    }) |case| {
        _ = try engine.evalJs(case[0]);
        try expectDrawnText(&engine, case[1]);
    }
    _ = try engine.chooseOption(engine.dom().getElementById("s").?, 1, .agent);
    try std.testing.expectEqualStrings("Bb", (try engine.evalJs("s.value")).string.bytes);
    try expectDrawnText(&engine, "Bb");
}

test "layout survives the selectedcontent copy budget after adding node IDs" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{});
    defer engine.deinit();
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(alloc);
    // Each selection replaces 32 copies. At 8191 bytes each, 32 selections
    // fit just under 8 MiB until the renderer adds data-zbe-nid to each span.
    const value: [8191 - "spanx".len]u8 = @splat('a');
    try html.appendSlice(alloc, "<h1 style='width:73px'>Heading</h1><select>");
    for (0..32) |_| try html.appendSlice(alloc, "<selectedcontent></selectedcontent>");
    for (0..32) |_| try html.appendSlice(alloc, "<option selected><span x='" ++ value ++ "'></span></option>");
    try html.appendSlice(alloc, "</select>");
    try engine.navigateHtml("https://site.example/", html.items);

    const width = try engine.evalJs("String(document.querySelector('h1').getBoundingClientRect().width)");
    try std.testing.expectEqualStrings("73", width.string.bytes);
    const page = try engine.ensureLayout();
    const last_target = page.doc.get(page.doc.findFirst("option").?).prev_sibling;
    try std.testing.expectEqual(@import("html").tree.none, page.doc.get(last_target).first_child);
}

test "a chosen option in a multiple select keeps its own row below the first option" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    // The copy has a one-pixel box at the top of the first row.
    try engine.navigateHtml("https://site.example/",
        \\<style>select { display: block; border: 0 } option { height: 18px; padding: 0 }
        \\selectedcontent { display: block; height: 0 } selectedcontent option { height: 1px }</style>
        \\<select multiple><selectedcontent></selectedcontent><option>Aa<option selected>Bb</select>
    );
    const rows = try engine.evalJs(
        \\const [a, b] = [...document.querySelector('select').options].map(o => o.getBoundingClientRect());
        \\[a.y, b.y, b.height].join()
    );
    try std.testing.expectEqualStrings("8,26,18", rows.string.bytes);
}

test "add and remove change the options of a select and keep its choice" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/",
        \\<script>const option = () => { const o = document.createElement('option'); o.text = 'n'; return o; };
        \\const on = (change) => { const s = document.createElement('select'); s.innerHTML = '<option>a</option><optgroup label="g"><option>b</option></optgroup><option>c</option>';
        \\  let said; try { said = change(s); } catch (e) { said = e.name; }
        \\  return said + ' ' + s.innerHTML.replace(/<optgroup.*?>/g, '(').replace('</optgroup>', ')').replace(/<.*?>/g, '') + s.selectedIndex; };</script>
    );
    // The answers of Chrome 159.
    for ([_][2][]const u8{
        .{ "s.add(option())", "undefined a(b)cn0" },
        .{ "s.add(option(), null)", "undefined a(b)cn0" },
        .{ "s.add(option(), 0)", "undefined na(b)c1" },
        .{ "s.add(option(), 1)", "undefined a(nb)c0" },
        .{ "s.add(option(), 9)", "undefined a(b)cn0" },
        .{ "s.add(option(), -1)", "undefined a(b)cn0" },
        .{ "s.add(option(), '1')", "undefined a(nb)c0" },
        .{ "s.add(option(), s.options[1])", "NotFoundError a(b)c0" },
        .{ "s.add(option(), s.children[1])", "undefined an(b)c0" },
        .{ "s.add(option(), document.body)", "NotFoundError a(b)c0" },
        .{ "s.add(s.options[0], s.options[0])", "undefined a(b)c0" },
        .{ "s.add(document.createElement('div'))", "TypeError a(b)c0" },
        .{ "s.add()", "TypeError a(b)c0" },
        .{ "{ const o = option(); o.selected = true; s.add(o); }", "undefined a(b)cn3" },
        .{ "s.options.add(option(), 0)", "undefined na(b)c1" },
        .{ "s.remove(0)", "undefined (b)c0" },
        .{ "s.remove(1)", "undefined a()c0" },
        .{ "s.remove(9)", "undefined a(b)c0" },
        .{ "s.remove(-1)", "undefined a(b)c0" },
        .{ "{ s.selectedIndex = 2; s.remove(0); }", "undefined (b)c1" },
        .{ "{ document.body.append(s); s.remove(); return s.isConnected; }", "false a(b)c0" },
        .{ "s.options.remove(1)", "undefined a()c0" },
        .{ "s.options.remove()", "TypeError a(b)c0" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const script = try std.fmt.allocPrint(std.testing.allocator, "on((s) => {s})", .{case[0]});
        defer std.testing.allocator.free(script);
        try std.testing.expectEqualStrings(case[1], (try engine.evalJs(script)).string.bytes);
    }
}
