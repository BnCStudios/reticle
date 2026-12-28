//! What a collection of the JavaScript heap keeps and frees of a page.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("tests/input_support.zig");

const testing = std.testing;
const BrowserEngine = engine_mod.BrowserEngine;
const cdp = input_support_mod.cdp;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const page_url = input_support_mod.page_url;

const page =
    \\<!doctype html><html><body><div id="box"><p id="one">One</p></div><button id="go">Go</button>
    \\<script>
    \\  var el = function(id) { return document.getElementById(id); };
    \\  var churn = function() { for (let i = 0; i < 4; i++) ({ i }); };
    \\</script></body></html>
;

comptime {
    _ = @import("tests/style_limits.zig");
    _ = @import("tests/unused_nodes.zig");
}

fn open(limits: engine_mod.EngineLimits) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, page);
    return engine;
}

/// A page on which every safe point collects.
fn openStressed() !BrowserEngine {
    return open(.{ .js = .{ .heap = .{ .stress = true } } });
}

fn collections(engine: *const BrowserEngine) usize {
    return engine.state.js.inner.heap.collections;
}

test "elements that come and go do not add up" {
    var engine = try open(.{ .max_listeners = 64, .js = .{ .heap = .{ .max_heap_objects = 6000 } } });
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var made = 0, clicked = 0;
        \\setInterval(function() {
        \\  for (let i = 0; i < 20; i++) {
        \\    const row = document.createElement('div'), label = document.createElement('b');
        \\    row.note = { row, i };
        \\    row.appendChild(label);
        \\    label.addEventListener('click', function() { clicked++; row.note = null; });
        \\    el('box').appendChild(row);
        \\    row.innerHTML;
        \\    label.dispatchEvent(new Event('click'));
        \\    el('box').removeChild(row);
        \\    made++;
        \\  }
        \\}, 10);
    );
    const state = engine.state;
    for (0..100) |_| {
        _ = try engine.tickTimers(10);
        try testing.expect(state.bridge.shared.wrappers.count() <= 2000);
        try testing.expect(state.events.listeners.items.len <= 128);
    }
    try expectJs(&engine, "made + ' ' + clicked", "2000 2000");
    try testing.expect(collections(&engine) > 10);
}

test "an element of the document keeps its object without script holding it" {
    var engine = try openStressed();
    defer engine.deinit();
    _ = try engine.evalJs("el('one').note = { v: 'n' + 1 }; el('one').addEventListener('click', () => { clicks += 1; }); var clicks = 0;");
    // Not even through these.
    _ = try engine.evalJs("try { document.body = null } catch (e) {} document.documentElement = null");
    _ = try engine.evalJs("churn()");
    try expectJs(&engine, "churn(); const one = el('one'); one.dispatchEvent(new Event('click')); one.note.v + clicks + (one === el('one'))", "n11true");
}

test "a tree outside the document stays while script has any part of it" {
    var engine = try openStressed();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var log = [];
        \\var leaf = (() => {
        \\  const top = document.createElement('section'), mid = document.createElement('p'), end = document.createElement('i');
        \\  top.appendChild(mid); mid.appendChild(end);
        \\  top.note = { v: 'top' + 1 };
        \\  top.addEventListener('ping', (ev) => { churn(); log.push(ev.currentTarget.note.v, ev.target === leaf); });
        \\  return end;
        \\})();
    );
    _ = try engine.evalJs("churn()");
    try expectJs(&engine, "churn(); leaf.dispatchEvent(new Event('ping', { bubbles: true })); log.join()", "top1,true");
    const before = engine.state.bridge.shared.wrappers.count();
    _ = try engine.evalJs("leaf = null; log = [];");
    _ = try engine.evalJs("churn()");
    try testing.expectEqual(before - 3, engine.state.bridge.shared.wrappers.count());
    try testing.expectEqual(0, engine.state.bridge.shared.listener_count);
}

test "a dispatch keeps its event and the listeners on its path" {
    var engine = try openStressed();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var log = [];
        \\(() => {
        \\  const outer = document.createElement('div'), inner = document.createElement('button');
        \\  inner.setAttribute('id', 'inner'); inner.textContent = 'Press here';
        \\  outer.appendChild(inner); el('box').appendChild(outer);
        \\  inner.addEventListener('click', (ev) => { ev.seen = { v: 's' + 1 }; });
        \\  inner.addEventListener('click', (ev) => { churn(); log.push(ev.seen.v); outer.removeChild(inner); el('box').removeChild(outer); });
        \\  outer.addEventListener('click', (ev) => { churn(); log.push(ev.seen.v, ev.target.id); });
        \\})();
    );
    _ = try clickId(&engine, "inner");
    try expectJs(&engine, "log.join()", "s1,s1,inner");
}

test "timers and animation frames keep what they run" {
    var engine = try openStressed();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var log = [];
        \\(() => {
        \\  const own = { v: 'o' + 1 };
        \\  setTimeout(() => { churn(); log.push('t', own.v); }, 40);
        \\  let left = 2;
        \\  const id = setInterval(() => { churn(); log.push('i', own.v); if (--left === 0) clearInterval(id); }, 5);
        \\  requestAnimationFrame(() => { churn(); log.push('f', own.v); });
        \\  requestAnimationFrame(() => { churn(); log.push('g', own.v); });
        \\})();
        \\window.addEventListener('blip', () => {});
    );
    _ = try engine.evalJs("churn()");
    _ = try engine.tickTimers(100);
    try expectJs(&engine, "log.join()", "i,o1,i,o1,f,o1,g,o1,t,o1");
}

test "abort signals and closed sockets do not run out" {
    var engine = try open(.{});
    defer engine.deinit();
    try engine.addWebSocketRoute(.{ .url = "wss://form.example/live" });
    _ = try engine.evalJs(
        \\var kept = new AbortController(), aborted = 0, closed = 0;
        \\(() => { const own = { v: 1 }; kept.signal.addEventListener('abort', () => { aborted += own.v; }); })();
        \\for (let i = 0; i < 1000; i++) new AbortController().signal.addEventListener('abort', () => i);
    );
    for (0..200) |_| {
        _ = try engine.evalJs("{ const ws = new WebSocket('wss://form.example/live'); ws.onopen = () => ws.close(); ws.onclose = () => { closed++; }; }");
        engine.state.js.inner.heap.hurry();
    }
    try expectJs(&engine, "kept.abort(); aborted + ' ' + closed", "1 200");
}

test "a page can hold thousands of abort signals with any number of listeners" {
    var engine = try open(.{});
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var all = [], heard = 0, order = [];
        \\for (let i = 0; i < 3000; i++) { all.push(new AbortController()); all[i].signal.addEventListener('abort', () => { heard += i; }); }
        \\// What only another signal leads to stays, in either direction.
        \\var first = new AbortController(), last = first;
        \\for (let i = 0; i < 20; i++) { const next = new AbortController(); next.signal.addEventListener('abort', () => order.push(i)); last.signal.addEventListener('abort', () => next.abort()); last = next; }
        \\last = null;
        \\for (let i = 0; i < 40; i++) all[0].signal.addEventListener('abort', () => { heard += 10000; });
    );
    engine.state.js.inner.heap.hurry();
    _ = try engine.evalJs("churn(); all[0].abort(); all[2999].abort('why');");
    try expectJs(&engine, "heard + all[2999].signal.reason", "402999why");
    try expectJs(&engine, "first.abort(); order.length + ' ' + order[0]", "20 0");

    // Those that wait for their time stay without script, so they have a limit.
    try expectJs(&engine, "var n = 0; try { for (; n < 1000; n++) AbortSignal.timeout(5); } catch (e) {} n", "128");
}

test "sockets that the policy blocks do not run out" {
    var engine = try open(.{});
    defer engine.deinit();
    try engine.navigateHtmlWithHeaders(page_url, page, .{ .content_security_policy = "connect-src 'none'" });
    _ = try engine.evalJs("var failed = 0;");
    for (0..80) |_| {
        _ = try engine.evalJs("{ const ws = new WebSocket('wss://form.example/live'); ws.onerror = () => { failed++; }; }");
        engine.state.js.inner.heap.hurry();
    }
    try expectJs(&engine, "failed", "80");
}

test "what the network sends to a dropped stream does not reach the next one" {
    for ([_][]const u8{ "EventSource('https://form.example/", "WebSocket('wss://form.example/" }) |make| {
        var engine = try openStressed();
        defer engine.deinit();
        for ([_][]const u8{ "https://form.example/a", "https://form.example/b" }) |url| try engine.addEventSourceRoute(.{ .url = url });
        for ([_][]const u8{ "wss://form.example/a", "wss://form.example/b" }) |url| try engine.addWebSocketRoute(.{ .url = url });
        _ = try engine.evalJs("var log = [], a, b;");
        var buf: [512]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "(() => {{ a = new {s}a'); }})(); 0", .{make}));
        _ = try engine.evalJs("churn(); log.push(a.readyState);");
        // The script that throws leaves its microtasks to run before the message is delivered.
        const thrown = engine.evalJs(try std.fmt.bufPrint(&buf,
            \\Promise.resolve().then(() => {{ a.close(); a = null; }}).then(churn).then(churn)
            \\  .then(() => {{ b = new {s}b'); b.onmessage = (e) => log.push(e.data); el('one').textContent = 'After'; }}); throw new Error('page');
        , .{make}));
        try testing.expect(std.meta.isError(thrown));
        const streams = &engine.state.streaming;
        const events = std.mem.startsWith(u8, make, "Event");
        if (events) {
            _ = try engine.pushEventSourceChunk("https://form.example/a", "data: for a\n\n");
            try testing.expect(streams.findEventSourceByUrl("https://form.example/a") == null);
            try testing.expectEqual(&streams.es_slots[0], streams.findEventSourceByUrl("https://form.example/b").?);
        } else {
            try engine.deliverWebSocketText("wss://form.example/a", "for a");
            try testing.expect(streams.findWebSocketByUrl("wss://form.example/a") == null);
            try testing.expectEqual(&streams.ws_slots[0], streams.findWebSocketByUrl("wss://form.example/b").?);
        }
        // What the scripts did to the page counts even if nothing was delivered.
        const dom = &engine.state.dom;
        const text = try dom.getTextContent(testing.allocator, dom.getElementById("one").?);
        defer testing.allocator.free(text);
        try testing.expectEqualStrings("After", text);
        if (events) {
            _ = try engine.pushEventSourceChunk("https://form.example/b", "data: for b\n\n");
        } else try engine.deliverWebSocketText("wss://form.example/b", "for b");
        try expectJs(&engine, "log.join()", "1,for b");
    }
}

test "devtools keeps the objects it has handed out" {
    var engine = try openStressed();
    defer engine.deinit();
    var made = try cdp(&engine, "{{\"id\":1,\"method\":\"Runtime.evaluate\",\"params\":{{\"expression\":\"({{ v: 'v' + 1 }})\"}}}}", .{});
    defer made.deinit();
    const id = made.value.object.get("result").?.object.get("result").?.object.get("objectId").?.string;
    _ = try engine.evalJs("churn()");
    var called = try cdp(&engine, "{{\"id\":2,\"method\":\"Runtime.callFunctionOn\",\"params\":{{\"objectId\":\"{s}\",\"returnByValue\":true," ++
        "\"functionDeclaration\":\"function(a, b) {{ churn(); Promise.resolve().then(churn); return {{ all: this.v + a.w + b }}; }}\"," ++
        "\"arguments\":[{{\"value\":{{\"w\":\"w1\"}}}},{{\"value\":\"text\"}}]}}}}", .{id});
    defer called.deinit();
    const result = called.value.object.get("result").?.object.get("result").?.object.get("value").?;
    try testing.expectEqualStrings("v1w1text", result.object.get("all").?.string);
}

test "a class list that script holds keeps its element" {
    var engine = try openStressed();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var list = (() => { const p = document.createElement('p'), b = document.createElement('b'); p.note = 'kept'; p.appendChild(b); return p.classList; })();
    );
    const before = engine.state.bridge.shared.wrappers.count();
    _ = try engine.evalJs("churn(); list.add('x')");
    try expectJs(&engine, "churn(); el('box').appendChild(document.createElement('i')); list.contains('x')", "true");
    try testing.expectEqual(before + 2, engine.state.bridge.shared.wrappers.count());
    _ = try engine.evalJs("list = null");
    _ = try engine.evalJs("churn()");
    try testing.expect(engine.state.bridge.shared.wrappers.count() < before + 1);
}

test "the place of a listener that ran once or was removed can be used again during the dispatch" {
    var engine = try openStressed();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var log = [], one = el('one');
        \\var add = (name) => one.addEventListener('ping', () => { churn(); log.push(name + { v: 1 }.v); });
        \\var gone = () => log.push('gone');
        \\one.addEventListener('ping', () => {
        \\  churn();
        \\  one.removeEventListener('ping', gone);
        \\  add('new'); add('newer');
        \\  churn();
        \\  log.push('once');
        \\}, { once: true });
        \\one.addEventListener('ping', gone);
        \\add('old');
    );
    _ = try engine.evalJs("one.dispatchEvent(new Event('ping')); churn(); log.push('|'); one.dispatchEvent(new Event('ping'))");
    try expectJs(&engine, "churn(); log.join()", "once,old1,|,old1,new1,newer1");
    try testing.expectEqual(3, engine.state.bridge.shared.listener_count);
}
