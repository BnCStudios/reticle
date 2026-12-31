//! Which nodes of a page are freed, and that nothing finds another node in their place.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const testing = std.testing;
const BrowserEngine = engine_mod.BrowserEngine;
const cdp = input_support_mod.cdp;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const page_url = input_support_mod.page_url;

const page =
    \\<!doctype html><html><head></head><body><div id="box"><p id="one">One</p></div><button id="go">Go</button>
    \\<script>
    \\  var el = function(id) { return document.getElementById(id); };
    \\  var churn = function() { for (let i = 0; i < 4; i++) ({ i }); };
    \\</script></body></html>
;

fn open(limits: engine_mod.EngineLimits) !BrowserEngine {
    return openHtml(limits, page);
}

fn openHtml(limits: engine_mod.EngineLimits, html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    return engine;
}

/// A page on which every safe point collects.
const stressed: engine_mod.EngineLimits = .{ .js = .{ .heap = .{ .stress = true } } };

fn nodeCount(engine: *const BrowserEngine) usize {
    return engine.state.dom.nodes.count;
}

test "a script that sets text or makes elements without end needs little memory" {
    // Of its own, so that nothing else counts.
    var debug: std.heap.DebugAllocator(.{ .enable_memory_limit = true }) = .init;
    defer testing.expect(debug.deinit() == .ok) catch @panic("leak");
    var engine = try BrowserEngine.init(debug.allocator(), .{ .viewport_width = 320, .viewport_height = 240 });
    defer engine.deinit();
    try engine.navigateHtml(page_url, page);
    const before = debug.total_requested_bytes;
    debug.requested_memory_limit = before + (24 << 20);
    _ = try engine.evalJs("var i = 0; var text = 'x'.repeat(100); for (; i < 50000; i++) el('one').textContent = text + i;");
    _ = try engine.evalJs("for (; i < 100000; i++) { const e = document.createElement('p'); e.setAttribute('title', text); e.className; }");
    try expectJs(&engine, "i + el('one').textContent.slice(100)", "10000049999");
    engine.state.js.inner.heap.hurry();
    _ = try engine.evalJs("churn()");
    try testing.expect(nodeCount(&engine) < 20_000);
}

test "one listener can make more rows than a document has room for" {
    var engine = try open(.{ .dom = .{ .max_nodes = 400 } });
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var made = 0;
        \\el('go').addEventListener('click', () => {
        \\  const first = document.createElement('ul');
        \\  first.innerHTML = '<li>first</li>';
        \\  for (let i = 0; i < 2000; i++) { const row = document.createElement('p'); row.innerHTML = '<b>' + i + '</b>'; el('box').textContent = row.textContent; made++; }
        \\  el('box').appendChild(first);
        \\});
    );
    _ = try clickId(&engine, "go");
    try expectJs(&engine, "made + el('box').innerHTML", "20001999<ul><li>first</li></ul>");
    try testing.expect(nodeCount(&engine) <= 400);
}

test "what script can still get to stays, by whatever way" {
    var engine = try open(stressed);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var tree = () => { const top = document.createElement('section'); top.innerHTML = '<p title="t" style="color: red">text<b></b></p>'; return top; };
        \\var host = document.createElement('div'), root = host.attachShadow({ mode: 'closed' }); root.innerHTML = '<i>in</i>';
        \\var held = {
        \\  child: tree().firstChild.lastChild, nodes: tree().childNodes, found: tree().getElementsByTagName('b'), once: tree().querySelectorAll('p'),
        \\  attribute: tree().firstChild.getAttributeNode('title'), attributes: tree().firstChild.attributes, style: tree().firstChild.style,
        \\  classes: tree().firstChild.classList, inner: root.firstChild,
        \\};
        \\host = root = null;
        \\var gone = tree();
    );
    _ = try engine.evalJs("churn()");
    const all = nodeCount(&engine);
    _ = try engine.evalJs("gone = null");
    _ = try engine.evalJs("churn()");
    try testing.expectEqual(all - 4, nodeCount(&engine));
    try expectJs(&engine,
        \\churn();
        \\const roots = [held.child.parentNode.parentNode, held.nodes[0].parentNode, held.found[0].parentNode.parentNode, held.once[0].parentNode, held.attribute.ownerElement.parentNode];
        \\roots.map((r) => r.nodeName + r.textContent).join() + held.attributes.length + held.style.color + held.classes.length + held.inner.getRootNode().host.nodeName
    , "SECTIONtext,SECTIONtext,SECTIONtext,SECTIONtext,SECTIONtext2red0DIV");
}

test "an event goes along its path after the nodes on it were dropped" {
    var engine = try open(stressed);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var log = [];
        \\el('box').innerHTML = '<div id="outer"><span id="mid"><button id="inner">Press</button></span></div>';
        \\window.addEventListener('click', () => {
        \\  for (const id of ['inner', 'mid', 'outer']) el(id).parentNode.removeChild(el(id));
        \\  churn(); for (let i = 0; i < 30; i++) document.createElement('p'); churn();
        \\}, true);
        \\document.addEventListener('click', (e) => { churn(); log.push(e.target.id, e.composedPath().map((n) => n === window ? 'window' : n.id || n.nodeName)); }, true);
    );
    _ = try clickId(&engine, "inner");
    try expectJs(&engine, "log.join()", "inner,inner,mid,outer,box,BODY,HTML,#document,window");
}

test "a script that an earlier one dropped still runs, and as itself" {
    var engine = try openHtml(stressed,
        \\<body><script>
        \\  var ran = '', keep = [], old = document.getElementById('second');
        \\  old.parentNode.removeChild(old); old = null;
        \\  for (let i = 0; i < 30; i++) { const s = document.createElement('script'); s.textContent = 'ran += "new"'; keep.push(s); for (let j = 0; j < 3; j++) ({ j }); }
        \\</script><script id="second">ran += 'second';</script><script>ran += 'third';</script></body>
    );
    defer engine.deinit();
    try expectJs(&engine, "ran", "secondthird");
}

test "a chain of trees that each keep the next is followed once" {
    // Each step of the old search went through all of them.
    var engine = try open(.{});
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var first = document.createElement('p'), last = first;
        \\for (let i = 1; i < 30000; i++) { const top = document.createElement('p'), leaf = document.createElement('b'); top.appendChild(leaf); last.next = leaf; last = top; }
        \\last = null;
    );
    engine.state.js.inner.heap.hurry();
    const start = std.Io.Timestamp.now(testing.io, .awake);
    _ = try engine.evalJs("churn()");
    try testing.expect(start.untilNow(testing.io, .awake).toMilliseconds() < 3000);
    try testing.expect(engine.state.bridge.shared.wrappers.count() > 59_000);
    try expectJs(&engine, "let n = 1; for (let at = first; at.next; at = at.next.parentNode) n++; n", "30000");
}

test "a page can hold tens of thousands of elements" {
    var engine = try open(.{});
    defer engine.deinit();
    try expectJs(&engine, "var rows = []; for (let i = 0; i < 40000; i++) { const row = document.createElement('p'); row.number = i; el('box').appendChild(row); rows.push(row); } rows[39999] === el('box').lastChild && el('box').childNodes[20001].number", "20000");
}

test "the style of an element that is gone does not become that of a new one" {
    var engine = try open(stressed);
    defer engine.deinit();
    _ = try engine.evalJs("var style = getComputedStyle((() => { const p = document.createElement('p'); el('box').appendChild(p); el('box').removeChild(p); return p; })());");
    _ = try engine.evalJs("churn(); for (let i = 0; i < 20; i++) { const p = document.createElement('p'); p.setAttribute('style', 'color: red'); el('box').appendChild(p); churn(); }");
    try expectJs(&engine, "'[' + style.color + ']'", "[]");
}

test "a new element has a style of its own after others were asked for" {
    var engine = try open(.{});
    defer engine.deinit();
    try expectJs(&engine, "let own = 0; for (let i = 0; i < 40; i++) { getComputedStyle(el('one')).color; const p = document.createElement('p'); getComputedStyle(p).display; el('box').appendChild(p); if (getComputedStyle(p).display === 'block') own++; } own", "40");
}

test "decisions about styles go with their elements" {
    var engine = try open(stressed);
    defer engine.deinit();
    try engine.navigateHtmlWithHeaders(page_url, page, .{ .content_security_policy = "style-src 'nonce-yes'" });
    _ = try engine.evalJs(
        \\function put(nonce, css) { const s = document.createElement('style'); if (nonce) s.setAttribute('nonce', nonce); s.textContent = css; el('box').appendChild(s); return s; }
        \\for (let i = 0; i < 20; i++) { const s = put('', '#one { color: red }'); getComputedStyle(el('one')).color; el('box').removeChild(s); churn(); }
        \\put('yes', '#one { color: rgb(0, 0, 9) }'); 0
    );
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "churn(); getComputedStyle(el('one')).color", "rgb(0, 0, 9)");
    try testing.expect(engine.state.style_decisions.count() < 5);
}

test "devtools does not find a node that is gone" {
    var engine = try open(stressed);
    defer engine.deinit();
    _ = try engine.evalJs("{ const p = document.createElement('p'); p.setAttribute('id', 'known'); el('box').appendChild(p); }");
    var found = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.querySelector\",\"params\":{{\"nodeId\":{d},\"selector\":\"#known\"}}}}", .{engine.state.devtools.numberOf(engine.state.dom.root)});
    defer found.deinit();
    const id = found.value.object.get("result").?.object.get("nodeId").?.integer;
    _ = try engine.evalJs("el('box').removeChild(el('known')); churn()");
    _ = try engine.evalJs("churn(); for (let i = 0; i < 20; i++) { el('box').appendChild(document.createElement('i')); churn(); }");
    for ([_][]const u8{ "getOuterHTML", "describeNode", "getBoxModel", "scrollIntoViewIfNeeded", "focus", "getAttributes", "requestChildNodes" }) |method| {
        var answer = try cdp(&engine, "{{\"id\":2,\"method\":\"DOM.{s}\",\"params\":{{\"nodeId\":{d}}}}}", .{ method, id });
        defer answer.deinit();
        try testing.expect(answer.value.object.get("error") != null);
    }
}

test "a field that a check of its form drops still gets its event" {
    var engine = try open(stressed);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var log = [], add = (name, tag, type) => {
        \\  const made = document.createElement(tag);
        \\  made.setAttribute('id', name); made.setAttribute('type', type); made.setAttribute('required', '');
        \\  if (name !== 'c') made.addEventListener('invalid', () => { log.push(name); });
        \\  (el('form') || el('box')).appendChild(made);
        \\};
        \\add('form', 'form', ''); add('a', 'input', 'text'); add('b', 'input', 'text'); add('c', 'input', 'text'); add('send', 'button', 'submit');
        \\el('send').textContent = 'Send';
        \\el('a').addEventListener('invalid', () => {
        \\  el('form').removeChild(el('b')); el('form').removeChild(el('c'));
        \\  churn();
        \\  for (let i = 0; i < 6; i++) { add('new' + i, 'input', 'text'); churn(); }
        \\});
    );
    _ = try clickId(&engine, "send");
    try expectJs(&engine, "log.join() + el('form').innerHTML.split('new').length", "a,b7");
}

test "what the mouse pressed stays until the release" {
    var engine = try open(stressed);
    defer engine.deinit();
    const target = engine.state.dom.getElementById("go").?;
    const rect = (try engine.elementRectById("go")).?;
    const x, const y = .{ rect.x + 2, rect.y + 2 };
    _ = try engine.dispatchMouseInput(.{ .kind = .pressed, .x = x, .y = y }, .human);
    engine.state.dom.focus_start = engine.state.dom.root;
    _ = try engine.evalJs("el('go').parentNode.removeChild(el('go')); churn()");
    _ = try engine.evalJs("churn()");
    try testing.expect(engine.state.dom.get(target) != null);
    _ = try engine.dispatchMouseInput(.{ .kind = .released, .x = x, .y = y }, .human);
    engine.state.input_states.reset();
    _ = try engine.evalJs("churn()");
    try testing.expectEqual(null, engine.state.dom.get(target));
}

test "long texts and markup use up the budget by their length" {
    for ([_][]const u8{
        "const t = '<p>x</p>'.repeat(10000); for (; ; n++) el('one').innerHTML = t;",
        "const t = 'x'.repeat(1000000); for (; ; n++) el('one').textContent = t;",
        "const t = 'x'.repeat(1000000); for (; ; n++) document.body.id = t;",
        "const t = 'p { color: red } '.repeat(10000), s = document.createElement('style'); document.body.appendChild(s); for (; ; n++) { s.textContent = t + n; getComputedStyle(el('one')).color; }",
    }) |script| {
        var engine = try open(.{ .js = .{ .max_instructions = 500_000 } });
        defer engine.deinit();
        _ = try engine.evalJs("var n = 0;");
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(script));
        const rounds = (try engine.evalJs("n")).number;
        try testing.expect(rounds > 0 and rounds < 40);
    }
}

test "a script that takes itself out of the document is still the current one" {
    var engine = try openHtml(stressed,
        \\<body><script id="me">
        \\  { const me = document.getElementById('me'); me.parentNode.removeChild(me); }
        \\  for (let i = 0; i < 9; i++) document.createElement('p');
        \\  var who = document.currentScript.id;
        \\</script></body>
    );
    defer engine.deinit();
    try expectJs(&engine, "who + document.currentScript", "menull");
}

test "the style sheets that script gave to a dropped tree go with it" {
    var engine = try open(stressed);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var kept = document.createElement('div').attachShadow({ mode: 'open' }), plain = new CSSStyleSheet();
        \\kept.adoptedStyleSheets = [plain];
        \\kept.adoptedStyleSheets[0].mark = 'kept';
        \\plain = null;
        \\document.adoptedStyleSheets = [new CSSStyleSheet()];
        \\document.adoptedStyleSheets[0].mark = 'document';
        \\churn();
    );
    const before = nodeCount(&engine);
    _ = try engine.evalJs(
        \\for (let i = 0; i < 5; i++) {
        \\  const root = document.createElement('div').attachShadow({ mode: 'open' }), sheet = new CSSStyleSheet();
        \\  sheet.root = root;
        \\  root.adoptedStyleSheets = [sheet];
        \\  const style = document.createElement('style');
        \\  el('box').appendChild(style);
        \\  style.sheet.insertRule('p { width: 5px }');
        \\  el('box').removeChild(style);
        \\}
    );
    // Until then their events are still to come.
    _ = try engine.tickTimers(0);
    _ = try engine.evalJs("churn()");
    try testing.expectEqual(before, nodeCount(&engine));
    try testing.expectEqual(2, engine.state.bridge.adopted.count());
    try testing.expectEqual(0, engine.state.bridge.changed_sheets.items.len);
    try expectJs(&engine, "kept.adoptedStyleSheets[0].mark + document.adoptedStyleSheets[0].mark", "keptdocument");
}
