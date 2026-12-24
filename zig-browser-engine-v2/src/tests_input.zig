const std = @import("std");
const engine_v2 = @import("engine_v2");
const dom_runtime_v2 = @import("dom_runtime_v2");
const devtools_v2 = @import("devtools_v2");

const BrowserEngine = engine_v2.BrowserEngine;
const NodeId = dom_runtime_v2.NodeId;
const testing = std.testing;

const page_url = "https://form.example/page";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn initEngine() !BrowserEngine {
    return BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240 });
}

fn expectJs(engine: *BrowserEngine, expression: []const u8, expected: []const u8) !void {
    const val = try engine.evalJs(expression);
    const text = try val.formatAlloc(testing.allocator);
    defer testing.allocator.free(text);
    const actual = if (val == .string) val.string.bytes else text;
    try testing.expectEqualStrings(expected, actual);
}

fn nodeById(engine: *BrowserEngine, id: []const u8) NodeId {
    return engine.dom().getElementById(id).?;
}

fn centerOf(engine: *BrowserEngine, id: []const u8) ![2]f32 {
    const r = (try engine.elementRectById(id)).?;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

fn clickId(engine: *BrowserEngine, id: []const u8) !engine_v2.ClickResult {
    const p = try centerOf(engine, id);
    return engine.click(p[0], p[1]);
}

/// Sends one CDP request and returns the parsed response.
fn cdp(engine: *BrowserEngine, comptime fmt: []const u8, args: anytype) !std.json.Parsed(std.json.Value) {
    const request = try std.fmt.allocPrint(testing.allocator, fmt, args);
    defer testing.allocator.free(request);
    const response = try engine.devtoolsDispatch(testing.allocator, request);
    defer testing.allocator.free(response);
    return std.json.parseFromSlice(std.json.Value, testing.allocator, response, .{ .allocate = .alloc_always });
}

fn cdpOk(engine: *BrowserEngine, comptime fmt: []const u8, args: anytype) !void {
    var parsed = try cdp(engine, fmt, args);
    defer parsed.deinit();
    if (parsed.value.object.get("error")) |e| {
        std.debug.print("unexpected CDP error: {s}\n", .{e.object.get("message").?.string});
        return error.UnexpectedCdpError;
    }
}

fn cdpMouse(engine: *BrowserEngine, kind: []const u8, p: [2]f32) !void {
    try cdpOk(
        engine,
        "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"x\":{d:.2},\"y\":{d:.2},\"button\":\"left\",\"clickCount\":1}}}}",
        .{ kind, p[0], p[1] },
    );
}

fn cdpClick(engine: *BrowserEngine, id: []const u8) !void {
    const p = try centerOf(engine, id);
    try cdpMouse(engine, "mousePressed", p);
    try cdpMouse(engine, "mouseReleased", p);
}

/// Presses and releases one key. `text` is the JSON-escaped text the key produces.
fn cdpKey(engine: *BrowserEngine, key: []const u8, text: []const u8, modifiers: u8) !void {
    try cdpOk(
        engine,
        "{{\"id\":2,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"{s}\",\"text\":\"{s}\",\"modifiers\":{d}}}}}",
        .{ key, text, modifiers },
    );
    try cdpOk(
        engine,
        "{{\"id\":3,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyUp\",\"key\":\"{s}\",\"modifiers\":{d}}}}}",
        .{ key, modifiers },
    );
}

const Observation = struct {
    parsed: std.json.Parsed(std.json.Value),

    fn take(engine: *BrowserEngine) !Observation {
        var parsed = try cdp(engine, "{{\"id\":10,\"method\":\"Agent.observe\"}}", .{});
        errdefer parsed.deinit();
        try testing.expect(parsed.value.object.get("result") != null);
        return .{ .parsed = parsed };
    }

    fn deinit(self: *Observation) void {
        self.parsed.deinit();
    }

    fn result(self: *const Observation) std.json.ObjectMap {
        return self.parsed.value.object.get("result").?.object;
    }

    fn documentId(self: *const Observation) []const u8 {
        return self.result().get("documentId").?.string;
    }

    fn revision(self: *const Observation) i64 {
        return self.result().get("revision").?.integer;
    }

    fn controls(self: *const Observation) []std.json.Value {
        return self.result().get("controls").?.array.items;
    }

    fn find(self: *const Observation, node: NodeId) ?std.json.ObjectMap {
        for (self.controls()) |c| {
            if (c.object.get("nodeId").?.integer == node) return c.object;
        }
        return null;
    }
};

/// Sends `Agent.act`. `action` is the JSON fragment naming the action. Returns the refusal
/// message, or null when the action was performed. The caller frees the message.
fn actWith(engine: *BrowserEngine, document_id: []const u8, revision: i64, node: NodeId, action: []const u8) !?[]u8 {
    var parsed = try cdp(
        engine,
        "{{\"id\":11,\"method\":\"Agent.act\",\"params\":{{\"documentId\":\"{s}\",\"revision\":{d},\"nodeId\":{d},{s}}}}}",
        .{ document_id, revision, node, action },
    );
    defer parsed.deinit();
    if (parsed.value.object.get("error")) |e| {
        return try testing.allocator.dupe(u8, e.object.get("message").?.string);
    }
    try testing.expect(parsed.value.object.get("result").?.object.get("performed").?.bool);
    return null;
}

/// Observes, then acts on the element with this id.
fn observeAndAct(engine: *BrowserEngine, id: []const u8, action: []const u8) !void {
    var obs = try Observation.take(engine);
    defer obs.deinit();
    if (try actWith(engine, obs.documentId(), obs.revision(), nodeById(engine, id), action)) |message| {
        defer testing.allocator.free(message);
        std.debug.print("unexpected refusal: {s}\n", .{message});
        return error.UnexpectedRefusal;
    }
}

const Hash = [std.crypto.hash.sha2.Sha256.digest_length]u8;

const PageHashes = struct {
    dom: Hash,
    pixels: Hash,

    /// The DOM hash covers structure, attributes, live form values, and the focused element.
    fn take(engine: *BrowserEngine) !PageHashes {
        const Sha256 = std.crypto.hash.sha2.Sha256;
        const html = try engine_v2.serializeDomForRender(testing.allocator, engine.dom());
        defer testing.allocator.free(html);
        var h = Sha256.init(.{});
        h.update(html);
        h.update(std.mem.asBytes(&std.mem.nativeToLittle(u32, engine.dom().activeElement() orelse dom_runtime_v2.none)));
        var out: PageHashes = undefined;
        h.final(&out.dom);
        const pixels = try engine.renderRgba(testing.allocator);
        defer testing.allocator.free(pixels);
        Sha256.hash(pixels, &out.pixels, .{});
        return out;
    }

    fn expectEqual(expected: PageHashes, actual: PageHashes) !void {
        try testing.expectEqualSlices(u8, &expected.dom, &actual.dom);
        try testing.expectEqualSlices(u8, &expected.pixels, &actual.pixels);
    }
};

/// Asserts that `Agent.act` refuses with `expected` and leaves the page exactly as it was.
fn expectRefusal(
    engine: *BrowserEngine,
    document_id: []const u8,
    revision: i64,
    node: NodeId,
    action: []const u8,
    expected: engine_v2.agent.Refusal,
) !void {
    const before = try PageHashes.take(engine);
    const generation = engine.dom().generation;
    const revision_before = try engine.documentRevision();
    const message = (try actWith(engine, document_id, revision, node, action)) orelse return error.ActionWasNotRefused;
    defer testing.allocator.free(message);
    try testing.expectEqualStrings(expected.message(), message);
    try testing.expectEqual(generation, engine.dom().generation);
    try testing.expectEqual(revision_before, try engine.documentRevision());
    try PageHashes.expectEqual(before, try PageHashes.take(engine));
}

// ---------------------------------------------------------------------------
// Event order and payloads
// ---------------------------------------------------------------------------

const logging_page =
    \\<!doctype html><html><head><style>
    \\  body { margin: 0; }
    \\  #name, #go, #agree { display: block; width: 200px; height: 30px; }
    \\  #go { background: #0044cc; color: #ffffff; }
    \\</style></head><body>
    \\<input id="name"><button id="go" type="button">Go</button><input id="agree" type="checkbox">
    \\<script>
    \\  var order = "";
    \\  var last = null;
    \\  function log(ev) { order += (order ? "," : "") + ev.type; last = ev; }
    \\  var types = ["pointerdown", "mousedown", "focus", "pointerup", "mouseup", "click", "keydown", "keypress", "beforeinput", "input", "change", "keyup"];
    \\  var ids = ["name", "go", "agree"];
    \\  for (var i = 0; i < ids.length; i++) {
    \\    for (var j = 0; j < types.length; j++) {
    \\      document.getElementById(ids[i]).addEventListener(types[j], log);
    \\    }
    \\  }
    \\</script></body></html>
;

const pointer_order = "pointerdown,mousedown,focus,pointerup,mouseup,click";
const key_order = "keydown,keypress,beforeinput,input,keyup";

test "pointer order is pointerdown, mousedown, focus, pointerup, mouseup, click for click() and CDP" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);

    const res = try clickId(&engine, "go");
    try testing.expect(res.hit and res.clicked);
    try testing.expectEqual(nodeById(&engine, "go"), res.focused_node);
    try expectJs(&engine, "order", pointer_order);

    try engine.navigateHtml(page_url, logging_page);
    try cdpClick(&engine, "go");
    try expectJs(&engine, "order", pointer_order);

    try engine.navigateHtml(page_url, logging_page);
    try observeAndAct(&engine, "go", "\"action\":\"click\"");
    try expectJs(&engine, "order", pointer_order);
}

test "keyboard order is keydown, keypress, beforeinput, input, keyup for typeText() and CDP" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try clickId(&engine, "name");
    _ = try engine.evalJs("order = ''");

    try engine.typeText("ab");
    try expectJs(&engine, "order", key_order ++ "," ++ key_order);
    try expectJs(&engine, "document.getElementById('name').value", "ab");

    _ = try engine.evalJs("order = ''");
    try cdpKey(&engine, "c", "c", 0);
    try expectJs(&engine, "order", key_order);
    try expectJs(&engine, "document.getElementById('name').value", "abc");

    _ = try engine.evalJs("order = ''");
    try cdpOk(&engine, "{{\"id\":4,\"method\":\"Input.insertText\",\"params\":{{\"text\":\"\u{00e9}!\"}}}}", .{});
    try expectJs(&engine, "order", "beforeinput,input");
    try expectJs(&engine, "last.data + '|' + last.inputType", "\u{00e9}!|insertText");
    try expectJs(&engine, "document.getElementById('name').value", "abc\u{00e9}!");
}

test "scripts see coordinates, buttons, modifiers, key, code, and isTrusted" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs(
        \\var seen = "";
        \\function show(ev) {
        \\  seen = [ev.type, ev.clientX, ev.clientY, ev.x, ev.pageY, ev.button, ev.buttons, ev.detail,
        \\          ev.shiftKey, ev.ctrlKey, ev.altKey, ev.metaKey, ev.pointerType, ev.isTrusted].join(" ");
        \\}
        \\document.getElementById("go").addEventListener("mousedown", show);
        \\document.getElementById("go").addEventListener("click", show);
        \\function showKey(ev) { seen = [ev.type, ev.key, ev.code, ev.repeat, ev.shiftKey, ev.altKey, ev.isTrusted].join(" "); }
        \\document.getElementById("name").addEventListener("keydown", showKey);
    );

    const go = try centerOf(&engine, "go");
    const press = "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"x\":{d},\"y\":{d},\"button\":\"left\",\"clickCount\":1,\"modifiers\":10}}}}";
    const x: i64 = @intFromFloat(go[0]);
    const y: i64 = @intFromFloat(go[1]);
    try testing.expectEqual(@as(i64, 100), x);
    try testing.expectEqual(@as(i64, 45), y);
    try cdpOk(&engine, press, .{ "mousePressed", x, y });
    try expectJs(&engine, "seen", "mousedown 100 45 100 45 0 1 1 true true false false mouse true");
    try cdpOk(&engine, press, .{ "mouseReleased", x, y });
    try expectJs(&engine, "seen", "click 100 45 100 45 0 0 1 true true false false mouse true");

    try cdpOk(&engine, "{{\"id\":2,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{nodeById(&engine, "name")});
    try cdpOk(&engine, "{{\"id\":3,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"A\",\"code\":\"KeyA\",\"text\":\"A\",\"modifiers\":8,\"autoRepeat\":true}}}}", .{});
    try expectJs(&engine, "seen", "keydown A KeyA true true false true");
    try engine.typeText("?");
    try expectJs(&engine, "seen", "keydown ? Slash false true false true");

    // A script cannot forge a trusted event.
    _ = try engine.evalJs(
        \\var forged = new Event("click");
        \\forged.isTrusted = true;
        \\document.getElementById("go").dispatchEvent(forged);
    );
    try expectJs(&engine, "last.type + ' ' + last.isTrusted", "click false");
}

test "page coordinates include the scroll offset and the wheel scrolls unless cancelled" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>body { margin: 0; } #tall { height: 900px; background: #eeeeee; }</style></head>
        \\<body><div id="tall">x</div><script>
        \\  var at = ""; var block = false;
        \\  document.getElementById("tall").addEventListener("mousedown", function(ev) { at = ev.clientY + "/" + ev.pageY; });
        \\  document.getElementById("tall").addEventListener("wheel", function(ev) { at = "wheel " + ev.deltaY; if (block) ev.preventDefault(); });
        \\</script></body></html>
    );
    const wheel = "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mouseWheel\",\"x\":20,\"y\":20,\"deltaX\":0,\"deltaY\":60}}}}";
    try cdpOk(&engine, wheel, .{});
    try expectJs(&engine, "at", "wheel 60");
    _ = try engine.click(20, 20);
    try expectJs(&engine, "at", "20/80");
    _ = try engine.evalJs("block = true");
    try cdpOk(&engine, wheel, .{});
    _ = try engine.click(20, 20);
    try expectJs(&engine, "at", "20/80");
}

test "cancelling pointerdown drops mouse events, and that or cancelling mousedown keeps focus where it was" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs("document.getElementById('go').addEventListener('pointerdown', function(ev) { ev.preventDefault(); })");
    _ = try clickId(&engine, "go");
    try expectJs(&engine, "order", "pointerdown,pointerup,click");
    try testing.expectEqual(@as(?NodeId, null), engine.dom().activeElement());

    try engine.navigateHtml(page_url, logging_page);
    _ = try clickId(&engine, "name");
    _ = try engine.evalJs("order = ''; document.getElementById('go').addEventListener('mousedown', function(ev) { ev.preventDefault(); })");
    _ = try clickId(&engine, "go");
    try expectJs(&engine, "order", "pointerdown,mousedown,pointerup,mouseup,click");
    try testing.expectEqual(nodeById(&engine, "name"), engine.dom().activeElement().?);
}

test "a press and release on different elements do not click" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    try cdpMouse(&engine, "mousePressed", try centerOf(&engine, "go"));
    try cdpMouse(&engine, "mouseReleased", try centerOf(&engine, "agree"));
    try testing.expect(!dom_runtime_v2.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
    try expectJs(&engine, "order", "pointerdown,mousedown,focus,pointerup,mouseup");
}

// ---------------------------------------------------------------------------
// Keyboard default actions
// ---------------------------------------------------------------------------

test "Tab walks displayed enabled controls both ways and Space and Enter activate them" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute("https://form.example/next", "<!doctype html><html><body><p>next</p></body></html>");
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>.gone { display: none; }</style></head><body>
        \\<input id="first"><input id="hidden" class="gone"><button id="off" disabled>Off</button>
        \\<input id="agree" type="checkbox"><button id="go" type="button">Go</button><a id="link" href="/next">Next</a>
        \\<script>
        \\  var clicks = "";
        \\  document.getElementById("go").addEventListener("click", function(ev) { clicks += "go" + ev.detail + ev.isTrusted + " "; });
        \\</script></body></html>
    );
    const focused = struct {
        fn is(e: *BrowserEngine, id: []const u8) !void {
            try testing.expectEqual(nodeById(e, id), e.dom().activeElement().?);
        }
    }.is;

    try cdpKey(&engine, "Tab", "", 0);
    try focused(&engine, "first");
    try cdpKey(&engine, "Tab", "", 0);
    try focused(&engine, "agree");

    // Space toggles on keyup, not on keydown.
    const agree = nodeById(&engine, "agree");
    try cdpOk(&engine, "{{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"code\":\"Space\",\"text\":\" \"}}}}", .{});
    try testing.expect(!dom_runtime_v2.forms.isChecked(engine.dom(), agree));
    try cdpOk(&engine, "{{\"id\":2,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyUp\",\"code\":\"Space\"}}}}", .{});
    try testing.expect(dom_runtime_v2.forms.isChecked(engine.dom(), agree));

    try cdpKey(&engine, "Tab", "", 0);
    try focused(&engine, "go");
    try cdpKey(&engine, " ", " ", 0);
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "clicks", "go0true go0true ");

    try cdpKey(&engine, "Tab", "", 8);
    try focused(&engine, "agree");
    try cdpKey(&engine, "Tab", "", 0);
    try cdpKey(&engine, "Tab", "", 0);
    try focused(&engine, "link");
    try cdpOk(&engine, "{{\"id\":3,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"Enter\",\"text\":\"\\r\"}}}}", .{});
    try testing.expectEqualStrings("https://form.example/next", engine.currentUrl());
}

test "Enter submits through the default button, respects a disabled one, and breaks lines in a textarea" {
    var engine = try initEngine();
    defer engine.deinit();
    const html =
        \\<!doctype html><html><body><form id="f" action="/save" method="get">
        \\<input id="q" name="q"><input id="r" name="r"><button id="ok" name="via" value="ok">OK</button></form>
        \\<textarea id="note"></textarea>
        \\<script>var clicks = 0; document.getElementById("ok").addEventListener("click", function() { clicks++; });</script></body></html>
    ;
    try engine.navigateHtml(page_url, html);
    try testing.expect(try engine.focusNode(nodeById(&engine, "q")));
    try engine.typeText("a b\n");
    try expectJs(&engine, "clicks", "1");
    try testing.expectEqualStrings("https://form.example/save?q=a+b&r=&via=ok", engine.lastSubmission().?.url);

    try testing.expect(try engine.focusNode(nodeById(&engine, "note")));
    try engine.typeText("x\ny");
    try expectJs(&engine, "document.getElementById('note').value", "x\ny");

    _ = try engine.evalJs("document.getElementById('ok').setAttribute('disabled', '')");
    try testing.expect(try engine.focusNode(nodeById(&engine, "q")));
    try engine.typeText("\n");
    try expectJs(&engine, "clicks", "1");
}

test "a cancelled keydown inserts no text and runs no default action" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    _ = try engine.evalJs(
        \\order = "";
        \\function cancel(ev) { ev.preventDefault(); }
        \\document.getElementById("name").addEventListener("keydown", cancel);
        \\document.getElementById("agree").addEventListener("keydown", cancel);
    );

    try engine.typeText("a");
    try cdpKey(&engine, "b", "b", 0);
    // rawKeyDown followed by char is the split form of the same key press.
    try cdpOk(&engine, "{{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"rawKeyDown\",\"key\":\"c\"}}}}", .{});
    try cdpOk(&engine, "{{\"id\":2,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"char\",\"text\":\"c\"}}}}", .{});
    try observeAndAct(&engine, "name", "\"action\":\"type\",\"text\":\"d\"");
    try expectJs(&engine, "document.getElementById('name').value", "");
    try expectJs(&engine, "order.indexOf('input')", "-1");

    try cdpKey(&engine, "Tab", "", 0);
    try testing.expectEqual(nodeById(&engine, "name"), engine.dom().activeElement().?);

    try testing.expect(try engine.focusNode(nodeById(&engine, "agree")));
    try cdpKey(&engine, " ", " ", 0);
    try testing.expect(!dom_runtime_v2.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
}

test "read-only fields and shortcut chords insert nothing" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body><input id=\"ro\" value=\"keep\" readonly><input id=\"rw\"></body></html>");
    try testing.expect(try engine.focusNode(nodeById(&engine, "ro")));
    try engine.typeText("x");
    try expectJs(&engine, "document.getElementById('ro').value", "keep");
    try testing.expect(try engine.focusNode(nodeById(&engine, "rw")));
    try cdpKey(&engine, "a", "a", 2);
    try expectJs(&engine, "document.getElementById('rw').value", "");
}

test "input stops when a listener navigates, and location changes from listeners are followed" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute("https://form.example/next", "<!doctype html><html><body><input id=\"other\"></body></html>");
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs("document.getElementById('go').addEventListener('mousedown', function() { location.href = '/next'; })");
    const res = try clickId(&engine, "go");
    try testing.expect(res.navigated and !res.clicked);
    try testing.expectEqualStrings("https://form.example/next", engine.currentUrl());
}

test "Input and DOM.focus reject malformed parameters and unfocusable nodes" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body><p id=\"p\">text</p></body></html>");
    const bad = [_][]const u8{
        "{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{\"type\":\"mousePressed\",\"x\":1}}",
        "{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{\"type\":\"squeeze\",\"x\":1,\"y\":1}}",
        "{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{\"type\":\"mousePressed\",\"x\":1,\"y\":1,\"button\":\"nose\"}}",
        "{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{\"type\":\"keyWiggle\"}}",
        "{\"id\":1,\"method\":\"Input.insertText\"}",
        "{\"id\":1,\"method\":\"DOM.focus\"}",
        "{\"id\":1,\"method\":\"DOM.focus\",\"params\":{\"objectId\":\"obj-999\"}}",
        "{\"id\":1,\"method\":\"Agent.act\",\"params\":{\"revision\":1,\"nodeId\":1,\"action\":\"click\"}}",
        "{\"id\":1,\"method\":\"Agent.act\",\"params\":{\"documentId\":\"doc-1\",\"nodeId\":1,\"action\":\"click\"}}",
        "{\"id\":1,\"method\":\"Agent.act\",\"params\":{\"documentId\":\"doc-1\",\"revision\":1,\"nodeId\":1,\"action\":\"press\",\"key\":\"F13\"}}",
    };
    for (bad) |request| {
        const response = try engine.devtoolsDispatch(testing.allocator, request);
        defer testing.allocator.free(response);
        try testing.expect(std.mem.indexOf(u8, response, "-32602") != null);
    }
    var parsed = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{nodeById(&engine, "p")});
    defer parsed.deinit();
    try testing.expectEqualStrings("Element is not focusable", parsed.value.object.get("error").?.object.get("message").?.string);
    try testing.expectError(error.NoFocusedInput, engine.typeText("x"));
}

test "DOM.focus accepts an objectId and fires focus events" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    var resolved = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.resolveNode\",\"params\":{{\"nodeId\":{d}}}}}", .{nodeById(&engine, "name")});
    defer resolved.deinit();
    const object_id = resolved.value.object.get("result").?.object.get("object").?.object.get("objectId").?.string;
    try cdpOk(&engine, "{{\"id\":2,\"method\":\"DOM.focus\",\"params\":{{\"objectId\":\"{s}\"}}}}", .{object_id});
    try testing.expectEqual(nodeById(&engine, "name"), engine.dom().activeElement().?);
    try expectJs(&engine, "order", "focus");
}

// ---------------------------------------------------------------------------
// Agent observation and refusal
// ---------------------------------------------------------------------------

const click_action = "\"action\":\"click\"";

test "Agent.observe reports displayed controls with a stable document and revision" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body>
        \\<label for="email">Email address</label><input id="email" value="a@b.c">
        \\<input id="pw" type="password" value="hunter2"><input id="agree" type="checkbox" checked aria-label="Agree">
        \\<button id="off" disabled>Off</button><p id="p">Not a control</p></body></html>
    );
    var first = try Observation.take(&engine);
    defer first.deinit();
    var second = try Observation.take(&engine);
    defer second.deinit();
    try testing.expectEqualStrings(first.documentId(), second.documentId());
    try testing.expectEqual(first.revision(), second.revision());
    try testing.expectEqual(@as(usize, 4), first.controls().len);
    try testing.expect(first.find(nodeById(&engine, "p")) == null);

    const email = first.find(nodeById(&engine, "email")).?;
    try testing.expectEqualStrings("textbox", email.get("role").?.string);
    try testing.expectEqualStrings("Email address", email.get("name").?.string);
    try testing.expectEqualStrings("a@b.c", email.get("value").?.string);
    try testing.expect(email.get("boundingBox").?.object.get("width") != null);
    try testing.expect(email.get("blocked") == null);
    try testing.expect(first.find(nodeById(&engine, "pw")).?.get("value") == null);
    try testing.expect(first.find(nodeById(&engine, "agree")).?.get("checked").?.bool);
    try testing.expect(first.find(nodeById(&engine, "off")).?.get("disabled").?.bool);
}

test "Agent.act refuses a control replaced by one with the same label" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><div id="box"><button id="old" type="button">Delete</button></div>
        \\<script>
        \\  var hits = "";
        \\  document.getElementById("old").addEventListener("click", function() { hits += "old "; });
        \\  function swap() {
        \\    var box = document.getElementById("box");
        \\    box.removeChild(document.getElementById("old"));
        \\    var b = document.createElement("button");
        \\    b.setAttribute("id", "new"); b.setAttribute("type", "button"); b.textContent = "Delete";
        \\    b.addEventListener("click", function() { hits += "new "; });
        \\    box.appendChild(b);
        \\  }
        \\  function relabel() { document.getElementById("new").setAttribute("data-target", "everything"); }
        \\</script></body></html>
    );
    const old = nodeById(&engine, "old");
    var before = try Observation.take(&engine);
    defer before.deinit();
    _ = try engine.evalJs("swap()");

    // Neither the old control nor its look-alike is usable with the old revision.
    try expectRefusal(&engine, before.documentId(), before.revision(), old, click_action, .stale_revision);
    try expectRefusal(&engine, before.documentId(), before.revision(), nodeById(&engine, "new"), click_action, .stale_revision);
    try expectJs(&engine, "hits", "");

    // With a fresh revision the removed node is simply not a control any more.
    var after = try Observation.take(&engine);
    defer after.deinit();
    try testing.expect(after.revision() != before.revision());
    try expectRefusal(&engine, after.documentId(), after.revision(), old, click_action, .unknown_control);
    try observeAndAct(&engine, "new", click_action);
    try expectJs(&engine, "hits", "new ");

    // The same node with changed meaning is stale too, as is a revision from the future.
    var current = try Observation.take(&engine);
    defer current.deinit();
    _ = try engine.evalJs("relabel()");
    try expectRefusal(&engine, current.documentId(), current.revision(), nodeById(&engine, "new"), click_action, .stale_revision);
    try expectRefusal(&engine, current.documentId(), current.revision() + 100, nodeById(&engine, "new"), click_action, .stale_revision);
    try expectJs(&engine, "hits", "new ");
}

test "scrolling makes an observation stale" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>body { margin: 0; } #tall { height: 900px; } button { display: block; height: 30px; }</style></head>
        \\<body><button id="top" type="button">Top</button><div id="tall">x</div><button id="end" type="button">End</button></body></html>
    );
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try testing.expectEqualStrings("outside_viewport", obs.find(nodeById(&engine, "end")).?.get("blocked").?.string);
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "end"), click_action, .outside_viewport);

    try testing.expect(try engine.scroll(0, 2000));
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "top"), click_action, .stale_revision);
    // Scrolled into view, the same control works.
    try observeAndAct(&engine, "end", click_action);
    try testing.expectEqual(nodeById(&engine, "end"), engine.dom().activeElement().?);
}

test "hidden controls are neither observed nor usable" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>#none { display: none; } #invisible { visibility: hidden; }</style></head><body>
        \\<button id="none" type="button">A</button><button id="invisible" type="button">B</button>
        \\<div style="display: none"><button id="nested" type="button">C</button></div>
        \\<input id="hidden" type="hidden" value="x"><button id="shown" type="button">D</button></body></html>
    );
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try testing.expectEqual(@as(usize, 1), obs.controls().len);
    try testing.expect(obs.find(nodeById(&engine, "shown")) != null);
    for ([_][]const u8{ "none", "invisible", "nested" }) |id| {
        try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, id), click_action, .hidden);
    }
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "hidden"), click_action, .unknown_control);
}

test "disabled controls ignore human and agent input" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><form action="/save"><button id="off" disabled>Save</button></form>
        \\<fieldset disabled><input id="field"></fieldset>
        \\<script>var hits = 0; document.getElementById("off").addEventListener("click", function() { hits++; });</script></body></html>
    );
    const res = try clickId(&engine, "off");
    try testing.expect(res.hit and !res.clicked and !res.submitted);
    try cdpClick(&engine, "off");
    try testing.expect(engine.dom().activeElement() == null);

    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try testing.expectEqualStrings("disabled", obs.find(nodeById(&engine, "off")).?.get("blocked").?.string);
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "off"), click_action, .disabled);
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "field"), "\"action\":\"type\",\"text\":\"x\"", .disabled);
    try expectJs(&engine, "hits", "0");
    try testing.expect(engine.lastSubmission() == null);
}

test "covered controls are refused, partly covered ones are used where they show" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>
        \\  body { margin: 0; } button { display: block; width: 100px; height: 40px; background: #dddddd; }
        \\  #cover { position: absolute; left: 0px; top: 0px; width: 100px; height: 60px; background: #ff0000; }
        \\</style></head><body>
        \\<button id="under" type="button">Pay</button><button id="partly" type="button">Cancel</button><div id="cover">Ad</div>
        \\<script>
        \\  var hits = "";
        \\  var ids = ["under", "partly", "cover"];
        \\  for (var i = 0; i < ids.length; i++) {
        \\    document.getElementById(ids[i]).addEventListener("pointerdown", function(ev) { hits += ev.currentTarget.id + " "; });
        \\  }
        \\</script></body></html>
    );
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try testing.expectEqualStrings("covered", obs.find(nodeById(&engine, "under")).?.get("blocked").?.string);
    try testing.expect(obs.find(nodeById(&engine, "partly")).?.get("blocked") == null);
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "under"), click_action, .covered);
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "under"), "\"action\":\"press\",\"key\":\"Enter\"", .covered);
    try expectJs(&engine, "hits", "");
    try observeAndAct(&engine, "partly", click_action);
    try expectJs(&engine, "hits", "partly ");
}

test "duplicate controls stay distinct even with equal ids and labels" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><button id="same" class="b" type="button">Add</button><button id="same" class="b" type="button">Add</button>
        \\<script>
        \\  var hits = ""; var all = document.querySelectorAll(".b");
        \\  all[0].addEventListener("click", function() { hits += "first "; });
        \\  all[1].addEventListener("click", function() { hits += "second "; });
        \\</script></body></html>
    );
    const all = try engine.dom().querySelectorAll(testing.allocator, ".b");
    defer testing.allocator.free(all);
    try testing.expectEqual(@as(usize, 2), all.len);
    for ([_]usize{ 1, 0 }) |which| {
        var obs = try Observation.take(&engine);
        defer obs.deinit();
        try testing.expectEqual(@as(usize, 2), obs.controls().len);
        try testing.expectEqualStrings("Add", obs.find(all[which]).?.get("name").?.string);
        const refusal = try actWith(&engine, obs.documentId(), obs.revision(), all[which], click_action);
        try testing.expect(refusal == null);
    }
    try expectJs(&engine, "hits", "second first ");

    // DOM.getBoxModel must report each duplicate's own box as well.
    var boxes: [2]f64 = undefined;
    for (all, 0..) |node, i| {
        var parsed = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}", .{node});
        defer parsed.deinit();
        const x = parsed.value.object.get("result").?.object.get("model").?.object.get("border").?.array.items[0];
        boxes[i] = switch (x) {
            .integer => |v| @floatFromInt(v),
            .float => |v| v,
            else => return error.UnexpectedJson,
        };
    }
    try testing.expect(boxes[1] > boxes[0]);
}

test "navigation and reload invalidate observations of an identical page" {
    var engine = try initEngine();
    defer engine.deinit();
    const html =
        \\<!doctype html><html><body><button id="go" type="button">Go</button>
        \\<script>var hits = 0; document.getElementById("go").addEventListener("click", function() { hits++; });</script></body></html>
    ;
    try engine.navigateHtml(page_url, html);
    var old = try Observation.take(&engine);
    defer old.deinit();
    const old_node = nodeById(&engine, "go");

    // The same page again: node ids and revisions repeat, so only documentId tells them apart.
    try engine.navigateHtml(page_url, html);
    var fresh = try Observation.take(&engine);
    defer fresh.deinit();
    try testing.expectEqual(old_node, nodeById(&engine, "go"));
    try testing.expectEqual(old.revision(), fresh.revision());
    try expectRefusal(&engine, old.documentId(), old.revision(), old_node, click_action, .stale_document);
    try expectJs(&engine, "hits", "0");

    try testing.expect(try engine.reload());
    try expectRefusal(&engine, fresh.documentId(), fresh.revision(), old_node, click_action, .stale_document);
    try observeAndAct(&engine, "go", click_action);
    try expectJs(&engine, "hits", "1");
}

test "the trace records origin, agent input is never a human gesture, and typed text is not traced" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    engine.clearTraceLog();

    try observeAndAct(&engine, "name", "\"action\":\"type\",\"text\":\"s3cret\"");
    try observeAndAct(&engine, "go", click_action);
    try observeAndAct(&engine, "agree", "\"action\":\"press\",\"key\":\"Space\"");
    try testing.expect(dom_runtime_v2.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
    try testing.expectEqual(@as(u64, 0), engine.humanGestureCount());
    try testing.expect(!engine.hasHumanActivation());

    var inputs: usize = 0;
    var i: usize = 0;
    while (engine.traceLog().get(i)) |entry| : (i += 1) {
        try testing.expect(std.mem.indexOf(u8, entry.detail, "s3cret") == null);
        if (entry.category != .input) continue;
        inputs += 1;
        try testing.expectEqual(dom_runtime_v2.EventOrigin.agent, entry.origin);
    }
    try testing.expect(inputs >= 8);

    // Page scripts still see ordinary trusted events: agents use the same input path.
    try expectJs(&engine, "last.isTrusted", "true");

    engine.clearTraceLog();
    _ = try clickId(&engine, "go");
    try testing.expectEqual(@as(u64, 1), engine.humanGestureCount());
    try testing.expect(engine.hasHumanActivation());
    try cdpKey(&engine, "Tab", "", 0);
    try testing.expectEqual(@as(u64, 2), engine.humanGestureCount());

    const raw = try engine.devtoolsDispatch(testing.allocator, "{\"id\":1,\"method\":\"Tracing.getTrace\"}");
    defer testing.allocator.free(raw);
    try testing.expect(std.mem.indexOf(u8, raw, "\"name\":\"mousePressed\"") != null);
    try testing.expect(std.mem.indexOf(u8, raw, "\"origin\":\"human\"") != null);
    try testing.expect(std.mem.indexOf(u8, raw, "\"origin\":\"agent\"") == null);
}

// ---------------------------------------------------------------------------
// Equal results from every route
// ---------------------------------------------------------------------------

const route_page =
    \\<!doctype html><html><head><title>Profile</title><style>
    \\  body { margin: 0; background: #ffffff; }
    \\  #name { display: block; width: 200px; height: 30px; }
    \\  #agree { display: block; width: 20px; height: 20px; }
    \\  #save { display: block; width: 120px; height: 30px; background: #0044cc; color: #ffffff; }
    \\  #save.done { background: #00aa00; }
    \\  #status { height: 30px; }
    \\</style></head><body>
    \\<input id="name"><input id="agree" type="checkbox"><button id="save" type="button">Save</button><div id="status">idle</div>
    \\<script>
    \\  var name = document.getElementById("name");
    \\  var save = document.getElementById("save");
    \\  var keys = 0;
    \\  name.addEventListener("input", function(ev) { if (ev.isTrusted) keys++; });
    \\  save.addEventListener("click", function(ev) {
    \\    save.classList.add("done");
    \\    document.getElementById("status").textContent = "saved " + name.value + " " + keys + " " + ev.isTrusted;
    \\  });
    \\</script></body></html>
;

test "pointer, keyboard, and agent leave the same page with identical DOM and pixels" {
    var pointer = try initEngine();
    defer pointer.deinit();
    try pointer.navigateHtml(page_url, route_page);
    const untouched = try PageHashes.take(&pointer);
    try cdpClick(&pointer, "name");
    for ("Ada") |c| try cdpKey(&pointer, &.{c}, &.{c}, 0);
    try cdpClick(&pointer, "agree");
    try cdpClick(&pointer, "save");
    const expected = try PageHashes.take(&pointer);
    try testing.expect(!std.mem.eql(u8, &untouched.dom, &expected.dom));
    try testing.expect(!std.mem.eql(u8, &untouched.pixels, &expected.pixels));
    try expectJs(&pointer, "document.getElementById('status').textContent", "saved Ada 3 true");
    try testing.expect(dom_runtime_v2.forms.isChecked(pointer.dom(), nodeById(&pointer, "agree")));

    // The native API is the same path as the protocol.
    var native = try initEngine();
    defer native.deinit();
    try native.navigateHtml(page_url, route_page);
    _ = try clickId(&native, "name");
    try native.typeText("Ada");
    _ = try clickId(&native, "agree");
    _ = try clickId(&native, "save");
    try PageHashes.expectEqual(expected, try PageHashes.take(&native));

    var keyboard = try initEngine();
    defer keyboard.deinit();
    try keyboard.navigateHtml(page_url, route_page);
    try cdpKey(&keyboard, "Tab", "", 0);
    for ("Ada") |c| try cdpKey(&keyboard, &.{c}, &.{c}, 0);
    try cdpKey(&keyboard, "Tab", "", 0);
    try cdpKey(&keyboard, " ", " ", 0);
    try cdpKey(&keyboard, "Tab", "", 0);
    try cdpKey(&keyboard, "Enter", "\\r", 0);
    try PageHashes.expectEqual(expected, try PageHashes.take(&keyboard));

    var agent = try initEngine();
    defer agent.deinit();
    try agent.navigateHtml(page_url, route_page);
    try observeAndAct(&agent, "name", "\"action\":\"type\",\"text\":\"Ada\"");
    try observeAndAct(&agent, "agree", click_action);
    try observeAndAct(&agent, "save", click_action);
    try PageHashes.expectEqual(expected, try PageHashes.take(&agent));

    try testing.expect(pointer.humanGestureCount() > 0);
    try testing.expect(keyboard.humanGestureCount() > 0);
    try testing.expectEqual(@as(u64, 0), agent.humanGestureCount());
}

test "allocation failures during input and agent actions leak nothing" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine, alloc: std.mem.Allocator) !void {
            const go = engine.dom().getElementById("go").?;
            const name = engine.dom().getElementById("name").?;
            const observed = try engine_v2.agent.observeJson(engine, alloc);
            alloc.free(observed);
            var id_buf: [32]u8 = undefined;
            const doc_id = try std.fmt.bufPrint(&id_buf, "doc-{d}", .{engine.documentId()});
            const clicked = try engine_v2.agent.act(engine, .{
                .document_id = doc_id,
                .revision = try engine.documentRevision(),
                .node = go,
                .action = .click,
            });
            try testing.expect(clicked == .performed);
            _ = try engine.focusNode(name);
            try engine.typeText("a");
            const tab = devtools_v2.input.keyDownFor("Tab").?;
            _ = try engine.dispatchKeyInput(tab, .human);
        }
    };
    const html = "<!doctype html><html><body><input id=\"name\"><button id=\"go\" type=\"button\">Go</button></body></html>";

    var fail_at: usize = 0;
    while (true) : (fail_at += 7) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        {
            const alloc = failing.allocator();
            var engine = try BrowserEngine.init(alloc, .{ .viewport_width = 160, .viewport_height = 80 });
            defer engine.deinit();
            try engine.navigateHtml(page_url, html);
            failing.fail_index = failing.alloc_index + fail_at;
            Scenario.run(&engine, alloc) catch |err| try testing.expectEqual(error.OutOfMemory, err);
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        if (!failing.has_induced_failure) break;
    }
}

// ---------------------------------------------------------------------------
// JS heap cost of typing
// ---------------------------------------------------------------------------

fn repeated(comptime text: []const u8, comptime count: usize) []const u8 {
    const blocks: [count][text.len]u8 = @splat(text[0..text.len].*);
    const flat: [count * text.len]u8 = @bitCast(blocks);
    return &flat;
}

/// JS heap objects used per typed character in a field with one `input` listener, on a page
/// where scripts hold `others` more elements.
fn typingObjectsPerKey(others: usize, chars: usize) !f64 {
    var engine = try initEngine();
    defer engine.deinit();
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<!doctype html><html><body><input id=\"field\">");
    for (0..others) |i| {
        const item = try std.fmt.allocPrint(testing.allocator, "<p class=\"other\">Item {d}</p>", .{i});
        defer testing.allocator.free(item);
        try html.appendSlice(testing.allocator, item);
    }
    try html.appendSlice(testing.allocator,
        \\<script>
        \\  var seen = 0;
        \\  var others = document.querySelectorAll(".other");
        \\  document.getElementById("field").addEventListener("input", function(ev) { seen++; });
        \\</script></body></html>
    );
    try engine.navigateHtml(page_url, html.items);
    try testing.expect(try engine.focusNode(nodeById(&engine, "field")));

    const heap = &engine.state.js.inner.heap;
    const before = heap.object_count;
    const typed = comptime repeated("abcdefghij", 5);
    var left = chars;
    while (left > 0) {
        const n = @min(left, 50);
        engine.typeText(typed[0..n]) catch |err| {
            std.debug.print("typing failed with {s} after about {d} characters, {d} others\n", .{ @errorName(err), chars - left, others });
            return err;
        };
        left -= n;
    }
    const used: f64 = @floatFromInt(heap.object_count - before);
    const value = try dom_runtime_v2.forms.getValue(engine.dom(), testing.allocator, nodeById(&engine, "field"));
    defer testing.allocator.free(value);
    try testing.expectEqual(chars, value.len);
    const expected = try std.fmt.allocPrint(testing.allocator, "{d} {d}", .{ chars, chars });
    defer testing.allocator.free(expected);
    try expectJs(&engine, "seen + ' ' + document.getElementById('field').value.length", expected);
    return used / @as(f64, @floatFromInt(chars));
}

test "typing costs the same few JS objects per key however many elements scripts hold" {
    for ([_]usize{ 1, 10, 30 }) |others| {
        const per_key = try typingObjectsPerKey(others, 400);
        if (per_key > 5.1) {
            std.debug.print("{d:.2} objects per key with {d} others\n", .{ per_key, others });
            return error.TypingCostsTooManyObjects;
        }
    }
}

test "a page with an input listener and 30 held elements takes 5000 typed characters" {
    _ = try typingObjectsPerKey(30, 5000);
}

test "a character counter on a 100 KB page takes 2500 keys and copies no page text" {
    var engine = try initEngine();
    defer engine.deinit();
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<!doctype html><html><body><input id=\"field\"><p id=\"count\">0</p>");
    for (0..500) |_| try html.appendSlice(testing.allocator, comptime "<p class=\"filler\">" ++ repeated("Filler text. ", 14) ++ "</p>");
    try html.appendSlice(testing.allocator,
        \\<script>
        \\  var field = document.getElementById("field"); var body = document.body;
        \\  field.addEventListener("input", function() { document.getElementById("count").textContent = field.value.length; });
        \\</script></body></html>
    );
    try testing.expect(html.items.len > 100_000);
    try engine.navigateHtml(page_url, html.items);
    try testing.expect(try engine.focusNode(nodeById(&engine, "field")));

    const heap = &engine.state.js.inner.heap;
    const objects = heap.object_count;
    const bytes = heap.string_bytes;
    const keys = 2500;
    const typed = comptime repeated("abcdefghij", 5);
    var done: usize = 0;
    while (done < keys) : (done += typed.len) {
        engine.typeText(typed) catch |err| {
            std.debug.print("typing failed with {s} after about {d} keys\n", .{ @errorName(err), done });
            return err;
        };
    }
    const objects_per_key = @as(f64, @floatFromInt(heap.object_count - objects)) / keys;
    const bytes_per_key = @as(f64, @floatFromInt(heap.string_bytes - bytes)) / keys;
    if (objects_per_key > 16 or bytes_per_key > 64) {
        std.debug.print("{d:.2} objects and {d:.1} string bytes per key\n", .{ objects_per_key, bytes_per_key });
        return error.TypingCostsTooMuchHeap;
    }
    try expectJs(&engine, "document.getElementById('count').textContent", "2500");
    try expectJs(&engine, "body.innerHTML.indexOf('<p id=\"count\">2500</p>') > 0", "true");
}

test "content properties follow the document and accept every kind of assignment" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body><div id=\"box\"><i>one</i></div></body></html>");
    _ = try engine.evalJs("var box = document.getElementById('box'); var log = [];");
    const steps = [_][2][]const u8{
        .{ "box.innerHTML", "<i>one</i>" },
        .{ "box.querySelector('i').setAttribute('id', 'x'); box.innerHTML", "<i id=\"x\">one</i>" },
        .{ "box.innerHTML = '<b>two</b>'; box.textContent + box.innerHTML + box.outerHTML", "two<b>two</b><div id=\"box\"><b>two</b></div>" },
        .{ "box.className = 'c'; box.outerHTML", "<div id=\"box\" class=\"c\"><b>two</b></div>" },
        .{ "box.textContent += '<'; box.innerHTML", "two&lt;" },
        .{ "Object.assign(box, { textContent: 'three' }); box.textContent", "three" },
        .{ "box.outerHTML", "<div id=\"box\" class=\"c\">three</div>" },
        .{ "box.textContent = 'four'; box.innerHTML", "four" },
        .{ "box.innerHTML = '<b>old</b>'; box.querySelector('b').outerHTML = '<u>new</u>'; box.innerHTML", "<u>new</u>" },
        .{ "box.textContent = null; box.innerHTML.length", "0" },
        .{ "('innerHTML' in box) + ' ' + (box.innerHTML === box.innerHTML)", "true true" },
    };
    for (steps) |step| {
        errdefer std.debug.print("step: {s}\n", .{step[0]});
        try expectJs(&engine, step[0], step[1]);
    }
}

test "growing text never changes strings that a script kept" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body><input id=\"field\"></body></html>");
    _ = try engine.evalJs(
        \\var field = document.getElementById("field"); var kept = [];
        \\field.addEventListener("input", function() { kept.push(field.value); });
    );
    try testing.expect(try engine.focusNode(nodeById(&engine, "field")));
    try engine.typeText(comptime repeated("0123456789", 10));
    _ = try engine.evalJs("field.value = kept[69]");
    try engine.typeText("X");
    try expectJs(&engine, "kept[70]", comptime repeated("0123456789", 7) ++ "0");
    try expectJs(&engine, "kept[100]", comptime repeated("0123456789", 7) ++ "X");
    try expectJs(&engine, "field.value", comptime repeated("0123456789", 7) ++ "X");
}

test "properties assigned by the page still reach the document, whatever their type" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><head><title>t</title></head><body><input id=\"field\" value=\"7\"><p id=\"p\">x</p></body></html>");
    _ = try engine.evalJs(
        \\var field = document.getElementById("field"); var p = document.getElementById("p");
        \\field.value = 7; p.textContent = 12; p.className = "a"; document.title = 5;
    );
    try expectJs(&engine, "typeof field.value + typeof p.textContent + typeof document.title", "stringstringstring");
    try expectJs(&engine, "p.outerHTML", "<p id=\"p\" class=\"a\">12</p>");
    const title = try engine.titleAlloc(testing.allocator);
    defer testing.allocator.free(title);
    try testing.expectEqualStrings("5", title);
}

test "listeners of one dispatch share the event object, and a kept one is inert afterwards" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs(
        \\var kept = []; var go = document.getElementById("go");
        \\go.addEventListener("click", function(ev) { kept.push(ev); ev.note = "mine"; });
        \\document.body.addEventListener("click", function(ev) { kept.push(ev); });
    );
    _ = try clickId(&engine, "go");
    try expectJs(&engine, "kept.length + ' ' + (kept[0] === kept[1]) + ' ' + kept[1].note", "2 true mine");
    try expectJs(&engine, "kept[0].preventDefault(); kept[0].stopPropagation(); kept[0].defaultPrevented", "false");
}

// ---------------------------------------------------------------------------
// Nested controls
// ---------------------------------------------------------------------------

test "Agent.act never activates a control nested inside the one it names" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>
        \\  body { margin: 0; } div { width: 200px; } button { display: block; width: 200px; height: 40px; background: #dddddd; }
        \\  #half { height: 80px; background: #eeeeee; } #half button { width: 200px; height: 50px; } #labeled label { display: block; height: 40px; background: #eeeeee; }
        \\</style></head><body>
        \\<div id="full" tabindex="0"><button id="delete" type="button">Delete</button></div>
        \\<div id="half" tabindex="0"><button id="remove" type="button">Remove</button></div>
        \\<div id="labeled" tabindex="0"><label for="agree">Agree</label></div><input id="agree" type="checkbox">
        \\<script>
        \\  var hits = "";
        \\  var ids = ["full", "delete", "half", "remove"];
        \\  for (var i = 0; i < ids.length; i++) {
        \\    document.getElementById(ids[i]).addEventListener("click", function(ev) { if (ev.target === ev.currentTarget) hits += ev.target.id + " "; });
        \\  }
        \\</script></body></html>
    );
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    for ([_][]const u8{ "full", "labeled" }) |id| {
        try testing.expect(obs.find(nodeById(&engine, id)).?.get("blocked") != null);
        try testing.expectEqualStrings("covered", obs.find(nodeById(&engine, id)).?.get("blocked").?.string);
        try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, id), click_action, .covered);
    }
    for ([_][]const u8{ "delete", "half", "remove" }) |id| {
        try testing.expect(obs.find(nodeById(&engine, id)).?.get("blocked") == null);
        try observeAndAct(&engine, id, click_action);
    }
    try expectJs(&engine, "hits", "delete half remove ");
    try testing.expect(!dom_runtime_v2.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
}

// ---------------------------------------------------------------------------
// Navigation from inside listeners
// ---------------------------------------------------------------------------

const next_url = "https://form.example/next";
const next_page = "<!doctype html><html><body><p id=\"next\">next</p></body></html>";
const leaving_page =
    \\<!doctype html><html><body><form id="f" action="/next"><input id="name"><button id="go" type="button">Go</button></form>
    \\<script>
    \\  var f = document.getElementById("f"); var after = "";
    \\  function on(id, type, fn) { document.getElementById(id).addEventListener(type, fn); }
    \\</script></body></html>
;

test "a listener that leaves the document finishes before the document is replaced" {
    const cases = [_]struct { script: []const u8, url: []const u8 }{
        .{ .script = "on('go', 'click', function() { f.submit(); after = f.id; console.log('ran ' + after); })", .url = next_url },
        .{ .script = "on('go', 'click', function() { f.requestSubmit(); console.log('ran f'); })", .url = next_url },
        .{ .script = "on('name', 'blur', function() { history.go(0); console.log('ran f'); })", .url = page_url },
        .{ .script = "on('go', 'click', function() { history.back(); console.log('ran f'); })", .url = "https://form.example/first" },
        .{ .script = "on('go', 'click', function() { location.reload(); console.log('ran f'); })", .url = page_url },
        .{ .script = "on('go', 'click', function() { location.assign('/next'); console.log('ran f'); })", .url = next_url },
        .{ .script = "f.addEventListener('submit', function(ev) { ev.preventDefault(); f.submit(); console.log('ran f'); }); on('go', 'click', function() { f.requestSubmit(); })", .url = next_url },
        .{ .script = "on('go', 'click', function() { Promise.resolve().then(function() { f.submit(); console.log('ran f'); }); })", .url = next_url },
    };
    for (cases) |case| {
        var engine = try initEngine();
        defer engine.deinit();
        try engine.addRoute(next_url, next_page);
        try engine.navigateHtml("https://form.example/first", next_page);
        try engine.navigateHtml(page_url, leaving_page);
        _ = try engine.evalJs(case.script);
        try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
        const doc_id = engine.documentId();
        const res = try clickId(&engine, "go");
        errdefer std.debug.print("case: {s}\n", .{case.script});
        try testing.expect(res.navigated);
        try testing.expectEqual(doc_id + 1, engine.documentId());
        try testing.expectEqualStrings(case.url, engine.currentUrl());
        try testing.expectEqualStrings("ran f", engine.consoleRing().get(engine.consoleRing().len() - 1).?.message);
    }
}

test "a listener's navigation survives a link that stays in the document" {
    for ([_][]const u8{ "#", "javascript:void(0)", "/unrouted" }) |href| {
        errdefer std.debug.print("href: {s}\n", .{href});
        var engine = try initEngine();
        defer engine.deinit();
        try engine.addRoute(next_url, next_page);
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><html><body><a id=\"link\" href=\"{s}\">Go</a></body></html>", .{href});
        defer testing.allocator.free(html);
        try engine.navigateHtml(page_url, html);
        _ = try engine.evalJs("document.getElementById('link').addEventListener('click', function() { location.href = '/next'; });");
        const res = try clickId(&engine, "link");
        try testing.expect(res.navigated);
        try testing.expectEqualStrings(next_url, engine.currentUrl());
    }

    // A link that does load a document wins over what its listener asked for.
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.addRoute("https://form.example/linked", next_page);
    try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/linked\">Go</a></body></html>");
    _ = try engine.evalJs("document.getElementById('link').addEventListener('click', function() { location.href = '/next'; });");
    _ = try clickId(&engine, "link");
    try testing.expectEqualStrings("https://form.example/linked", engine.currentUrl());
}

test "a fragment link keeps the document and its typed text and fires hashchange once" {
    for ([_][]const u8{ "#sec", "/signup#sec" }) |href| {
        errdefer std.debug.print("href: {s}\n", .{href});
        var engine = try initEngine();
        defer engine.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><html><body><input id=\"name\"><a id=\"link\" href=\"{s}\">Section</a><p id=\"sec\">s</p></body></html>", .{href});
        defer testing.allocator.free(html);
        const url = "https://form.example/signup";
        try engine.addRoute(url, html);
        try engine.navigateHtml(url, html);
        _ = try engine.evalJs("var hashes = 0; window.addEventListener('hashchange', function() { hashes++; });");
        _ = try clickId(&engine, "name");
        try engine.typeText("Ada");
        const doc_id = engine.documentId();
        const res = try clickId(&engine, "link");
        try testing.expect(!res.navigated);
        try testing.expectEqual(doc_id, engine.documentId());
        try testing.expectEqualStrings(url ++ "#sec", engine.currentUrl());
        try expectJs(&engine, "document.getElementById('name').value + ' ' + hashes + ' ' + location.hash", "Ada 1 #sec");
        // The same link again changes nothing.
        _ = try clickId(&engine, "link");
        try expectJs(&engine, "hashes", "1");
    }
}

test "timers, scripts, and CDP calls may leave the document, and results never outlive it" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);

    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("setTimeout(function() { f.submit(); }, 5); requestAnimationFrame(function() { history.go(0); });");
    _ = try engine.tickTimers(5);
    try testing.expectEqualStrings(next_url, engine.currentUrl());

    try engine.navigateHtml(page_url, leaving_page);
    const gone = try engine.evalJs("f.submit(); 'text from the old heap'");
    try testing.expect(gone == .undefined);
    try testing.expectEqualStrings(next_url, engine.currentUrl());

    try engine.navigateHtml(page_url, leaving_page);
    var called = try cdp(&engine, "{{\"id\":1,\"method\":\"Runtime.callFunctionOn\",\"params\":{{\"functionDeclaration\":\"function() {{ f.submit(); return 'kept'; }}\",\"returnByValue\":true}}}}", .{});
    defer called.deinit();
    try testing.expectEqualStrings("kept", called.value.object.get("result").?.object.get("result").?.object.get("value").?.string);
    try testing.expectEqualStrings(next_url, engine.currentUrl());
}

test "a page that redirects while loading leaves one history entry per page, and a loop ends" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><script>location.href = "/next";</script><script>console.log("second script ran");</script></body></html>
    );
    try testing.expectEqualStrings(next_url, engine.currentUrl());
    try testing.expectEqualStrings("second script ran", engine.consoleRing().get(0).?.message);
    try testing.expectEqual(@as(usize, 2), engine.domSummary().history_len);

    try engine.navigateHtml(page_url, "<!doctype html><html><body><script>location.reload();</script></body></html>");
    try testing.expectEqualStrings(page_url, engine.currentUrl());
}

test "one assignment to location.href asks for one navigation" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("location.href = '/nowhere'");
    try testing.expectEqualStrings("https://form.example/nowhere", engine.lastNavigatedHref().?);
    try expectJs(&engine, "location.href", page_url);
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    try engine.typeText("abc");
    try expectJs(&engine, "document.getElementById('name').value", "abc");
}

test "typing stops at the key whose listener leaves the document" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("on('name', 'keydown', function(ev) { console.log(ev.key); if (ev.key === 'b') f.submit(); })");
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    try engine.typeText("abc");
    try testing.expectEqualStrings(next_url, engine.currentUrl());
    try testing.expectEqualStrings("b", engine.consoleRing().get(engine.consoleRing().len() - 1).?.message);
}

// ---------------------------------------------------------------------------
// Targets that leave the document during a click
// ---------------------------------------------------------------------------

test "an element removed during its click is not clicked and submits nothing" {
    const cases = [_]struct { removed: []const u8, on: []const u8, clicked: bool }{
        .{ .removed = "go", .on = "pointerup", .clicked = false },
        .{ .removed = "go", .on = "mouseup", .clicked = false },
        .{ .removed = "f", .on = "mouseup", .clicked = false },
        .{ .removed = "f", .on = "pointerdown", .clicked = false },
        .{ .removed = "f", .on = "click", .clicked = true },
        .{ .removed = "go", .on = "click", .clicked = true },
    };
    for (cases) |case| {
        var engine = try initEngine();
        defer engine.deinit();
        try engine.navigateHtml(page_url,
            \\<!doctype html><html><body><div id="box"><form id="f" action="/save"><button id="go">Go</button></form></div>
            \\<script>
            \\  var clicks = 0;
            \\  document.getElementById("go").addEventListener("click", function() { clicks++; });
            \\  function removeOn(id, type) {
            \\    var victim = document.getElementById(id);
            \\    var parent = document.getElementById(id === "go" ? "f" : "box");
            \\    document.getElementById("go").addEventListener(type, function() { parent.removeChild(victim); });
            \\  }
            \\</script></body></html>
        );
        const script = try std.fmt.allocPrint(testing.allocator, "removeOn('{s}', '{s}')", .{ case.removed, case.on });
        defer testing.allocator.free(script);
        errdefer std.debug.print("case: {s}\n", .{script});
        _ = try engine.evalJs(script);
        const res = try clickId(&engine, "go");
        try testing.expectEqual(case.clicked, res.clicked);
        try testing.expect(!res.submitted);
        try testing.expect(engine.lastSubmission() == null);
        try expectJs(&engine, "clicks", if (case.clicked) "1" else "0");
    }
}

// ---------------------------------------------------------------------------
// Default actions and their events
// ---------------------------------------------------------------------------

const form_page =
    \\<!doctype html><html><head><style>label, input, button { display: block; height: 20px; background: #eeeeee; } #wrap { height: 50px; }</style></head><body>
    \\<form id="f"><input id="name" value="old"><label id="agree-label" for="agree">Agree</label><input id="agree" type="checkbox">
    \\<label id="wrap"><b id="wrap-text">Wrapped</b><input id="inner" type="checkbox"></label>
    \\<input id="red" type="radio" name="color" checked><input id="blue" type="radio" name="color">
    \\<button id="reset" type="reset">Reset</button></form><textarea id="note"></textarea>
    \\<script>
    \\  var log = ""; var veto = "";
    \\  function checked() {
    \\    var all = document.querySelectorAll(":checked"); var out = "";
    \\    for (var i = 0; i < all.length; i++) out += (i ? "+" : "") + all[i].id;
    \\    return out;
    \\  }
    \\  var types = ["keydown", "keypress", "beforeinput", "input", "change", "blur", "click", "reset", "submit"];
    \\  var ids = ["name", "agree", "inner", "wrap", "red", "blue", "note", "f"];
    \\  for (var i = 0; i < ids.length; i++) for (var j = 0; j < types.length; j++) {
    \\    document.getElementById(ids[i]).addEventListener(types[j], function(ev) {
    \\      if (ev.target.id !== ev.currentTarget.id) return;
    \\      log += ev.type + ":" + ev.target.id + (ev.type === "click" ? "[" + checked() + "]" : "") + " ";
    \\      if (veto === ev.type) ev.preventDefault();
    \\    });
    \\  }
    \\  function take() { var out = log; log = ""; return out; }
    \\</script></body></html>
;

test "checkboxes and radio buttons change before click listeners and revert when cancelled" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, form_page);
    _ = try clickId(&engine, "agree");
    try expectJs(&engine, "take()", "click:agree[agree+red] input:agree change:agree ");
    _ = try clickId(&engine, "blue");
    try expectJs(&engine, "take()", "blur:agree click:blue[agree+blue] input:blue change:blue ");
    // A radio button that is already checked changes nothing.
    _ = try clickId(&engine, "blue");
    try expectJs(&engine, "take()", "click:blue[agree+blue] ");

    _ = try engine.evalJs("veto = 'click'");
    _ = try clickId(&engine, "agree");
    try expectJs(&engine, "take() + checked()", "blur:blue click:agree[blue] agree+blue");
    const res = try clickId(&engine, "red");
    try testing.expect(res.default_prevented);
    try expectJs(&engine, "take() + checked()", "blur:agree click:red[agree+red] agree+blue");
}

test "beforeinput and keypress can stop text, and blur or Enter reports an edit once" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, form_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    for ([_][]const u8{ "beforeinput", "keypress" }) |veto| {
        const script = try std.fmt.allocPrint(testing.allocator, "take(); veto = '{s}'", .{veto});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        try engine.typeText("x");
        try expectJs(&engine, "document.getElementById('name').value", "old");
        try expectJs(&engine, "log.indexOf('input:name ') === 6 || log.indexOf(' input:')", "-1");
    }
    _ = try engine.evalJs("take(); veto = ''");
    try engine.typeText("a\n");
    try expectJs(&engine, "take()", "keydown:name keypress:name beforeinput:name input:name keydown:name keypress:name beforeinput:name change:name submit:f ");
    try testing.expect(try engine.focusNode(nodeById(&engine, "note")));
    try expectJs(&engine, "take()", "blur:name ");
    try engine.typeText("b");
    _ = try clickId(&engine, "agree");
    try expectJs(&engine, "take().split(' ').slice(4, 6).join(' ')", "change:note blur:note");
}

test "a label activates its control exactly once and a reset button resets its form" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, form_page);
    _ = try clickId(&engine, "agree-label");
    try expectJs(&engine, "take()", "click:agree[agree+red] input:agree change:agree ");
    try testing.expectEqual(nodeById(&engine, "agree"), engine.dom().activeElement().?);
    _ = try clickId(&engine, "wrap-text");
    try expectJs(&engine, "take()", "blur:agree click:inner[agree+inner+red] input:inner change:inner ");
    _ = try clickId(&engine, "inner");
    try expectJs(&engine, "take() + checked()", "click:inner[agree+red] input:inner change:inner agree+red");

    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    try engine.typeText("er");
    _ = try clickId(&engine, "blue");
    _ = try engine.evalJs("take(); veto = 'reset'");
    _ = try clickId(&engine, "reset");
    try expectJs(&engine, "take() + document.getElementById('name').value + checked()", "blur:blue reset:f olderagree+blue");
    _ = try engine.evalJs("veto = ''");
    _ = try clickId(&engine, "reset");
    try expectJs(&engine, "take() + document.getElementById('name').value + checked()", "reset:f oldred");
}

// ---------------------------------------------------------------------------
// Revision, gesture state, and trace privacy
// ---------------------------------------------------------------------------

test "history.pushState makes an observation stale" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    _ = try engine.evalJs("history.pushState(null, '', '/elsewhere')");
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "go"), click_action, .stale_revision);
    try observeAndAct(&engine, "go", click_action);
}

test "an agent action between a person's press and release leaves their click intact" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs("var clicks = ''; document.body.addEventListener('click', function(ev) { clicks += ev.target.id + ' '; })");
    const go = try centerOf(&engine, "go");
    try cdpMouse(&engine, "mousePressed", go);
    try observeAndAct(&engine, "agree", click_action);
    try expectJs(&engine, "clicks", "agree ");
    try cdpMouse(&engine, "mouseReleased", go);
    try expectJs(&engine, "clicks", "agree go ");
}

test "typed text in CDP key events stays out of the trace" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    engine.clearTraceLog();
    try cdpOk(&engine, "{{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"char\",\"text\":\"Hunter2\"}}}}", .{});
    try cdpOk(&engine, "{{\"id\":2,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyDown\",\"key\":\"Hunter2\",\"text\":\"Hunter2\"}}}}", .{});
    try cdpKey(&engine, "Tab", "", 0);
    try expectJs(&engine, "document.getElementById('name').value", "Hunter2Hunter2");
    var named = false;
    var i: usize = 0;
    while (engine.traceLog().get(i)) |entry| : (i += 1) {
        try testing.expect(std.mem.indexOf(u8, entry.detail, "Hunter2") == null);
        if (std.mem.eql(u8, entry.detail, "Tab")) named = true;
    }
    try testing.expect(named);
}

// ---------------------------------------------------------------------------
// Interrupted typing, several buttons, and failed navigation
// ---------------------------------------------------------------------------

test "agent typing never spills into another control and reports how much was typed" {
    const cases = [_]struct { event: []const u8, typed: i64, value: []const u8 }{
        .{ .event = "keydown", .typed = 2, .value = "ab" },
        .{ .event = "keypress", .typed = 2, .value = "ab" },
        .{ .event = "beforeinput", .typed = 2, .value = "ab" },
        .{ .event = "input", .typed = 3, .value = "abc" },
        .{ .event = "keyup", .typed = 3, .value = "abc" },
        .{ .event = "never", .typed = 5, .value = "abcde" },
    };
    for (cases) |case| {
        var engine = try initEngine();
        defer engine.deinit();
        try engine.navigateHtml(page_url,
            \\<!doctype html><html><body><input id="name"><textarea id="other"></textarea>
            \\<script>
            \\  var stray = 0;
            \\  function moveOn(type) {
            \\    var count = 0;
            \\    document.getElementById("name").addEventListener(type, function() {
            \\      count++; if (count === 3) document.getElementById("name").setAttribute("disabled", "");
            \\    });
            \\  }
            \\  document.getElementById("other").addEventListener("keydown", function() { stray++; });
            \\</script></body></html>
        );
        const script = try std.fmt.allocPrint(testing.allocator, "moveOn('{s}')", .{case.event});
        defer testing.allocator.free(script);
        errdefer std.debug.print("case: {s}\n", .{script});
        _ = try engine.evalJs(script);
        const other = nodeById(&engine, "other");
        const Mover = struct {
            engine: *BrowserEngine,
            to: NodeId,
            seen: usize = 0,
            fn on(ctx: ?*anyopaque, _: *dom_runtime_v2.Event, doc: *dom_runtime_v2.Dom) void {
                const self: *@This() = @ptrCast(@alignCast(ctx.?));
                self.seen += 1;
                if (self.seen == 3) _ = doc.focusWithEvents(self.to, &self.engine.state.events) catch unreachable;
            }
        };
        var mover = Mover{ .engine = &engine, .to = other };
        _ = try engine.state.events.addEventListener(nodeById(&engine, "name"), case.event, Mover.on, &mover, .{});

        var obs = try Observation.take(&engine);
        defer obs.deinit();
        var parsed = try cdp(
            &engine,
            "{{\"id\":1,\"method\":\"Agent.act\",\"params\":{{\"documentId\":\"{s}\",\"revision\":{d},\"nodeId\":{d},\"action\":\"type\",\"text\":\"abcde\"}}}}",
            .{ obs.documentId(), obs.revision(), nodeById(&engine, "name") },
        );
        defer parsed.deinit();
        try testing.expectEqual(case.typed, parsed.value.object.get("result").?.object.get("typedCharacters").?.integer);
        try expectJs(&engine, "document.getElementById('name').value + '|' + document.getElementById('other').value + '|' + stray", blk: {
            var buf: [32]u8 = undefined;
            break :blk try std.fmt.bufPrint(&buf, "{s}||0", .{case.value});
        });
    }
}

test "typing after a queued navigation goes nowhere, and an unreachable address does not stop it" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    for ([_][]const u8{ "location.href = '/next'", "f.submit()", "history.back()" }) |leave| {
        try engine.navigateHtml(next_url, next_page);
        try engine.navigateHtml(page_url, leaving_page);
        const script = try std.fmt.allocPrint(testing.allocator, "on('name', 'input', function() {{ console.log('typed'); {s}; }})", .{leave});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        engine.clearConsole();
        try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
        const out = try engine.typeTextAs("abc", .human);
        errdefer std.debug.print("case: {s}\n", .{leave});
        try testing.expect(out.navigated);
        try testing.expectEqual(@as(usize, 1), out.typed_characters);
        try testing.expectEqual(@as(usize, 1), engine.consoleRing().len());
        try testing.expectEqualStrings(next_url, engine.currentUrl());
    }

    try engine.navigateHtml(page_url, leaving_page);
    _ = try engine.evalJs("on('name', 'input', function() { location.href = '/nowhere'; })");
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    const out = try engine.typeTextAs("abc", .human);
    try testing.expect(!out.navigated);
    try testing.expectEqual(@as(usize, 3), out.typed_characters);
}

test "every same-document URL change makes an observation stale" {
    const changes = [_]struct { script: []const u8, url: []const u8 }{
        .{ .script = "history.pushState(null, '', '/a')", .url = "https://form.example/a" },
        .{ .script = "history.replaceState(null, '', '/b')", .url = "https://form.example/b" },
        .{ .script = "history.replaceState(null, '', '#c')", .url = page_url ++ "#c" },
        .{ .script = "location.hash = 'd'", .url = page_url ++ "#d" },
        .{ .script = "location.href = '#e'", .url = page_url ++ "#e" },
        .{ .script = "location.replace('#g')", .url = page_url ++ "#g" },
    };
    for (changes) |change| {
        var engine = try initEngine();
        defer engine.deinit();
        errdefer std.debug.print("case: {s}\n", .{change.script});
        try engine.navigateHtml(page_url, logging_page);
        _ = try engine.evalJs("var hashes = 0; window.addEventListener('hashchange', function() { hashes++; })");
        const doc_id = engine.documentId();
        var obs = try Observation.take(&engine);
        defer obs.deinit();
        _ = try engine.evalJs(change.script);
        try testing.expectEqualStrings(change.url, engine.currentUrl());
        try expectJs(&engine, "location.href", change.url);
        try testing.expectEqual(doc_id, engine.documentId());
        try expectJs(&engine, "hashes", if (std.mem.startsWith(u8, change.script, "location")) "1" else "0");
        try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "go"), click_action, .stale_revision);
    }
}

test "a second button changes the pointer without ending or replacing the first press" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs(
        \\order = "";
        \\["pointermove", "auxclick"].forEach(function(t) { document.getElementById("go").addEventListener(t, log); });
        \\["pointermove", "mousedown"].forEach(function(t) { document.getElementById("go").addEventListener(t, function(ev) { order += "(" + ev.button + "/" + ev.buttons + ")"; }); });
    );
    const go = try centerOf(&engine, "go");
    const steps = [_][2][]const u8{
        .{ "mousePressed", "left" }, .{ "mousePressed", "right" }, .{ "mouseReleased", "left" }, .{ "mouseReleased", "right" },
    };
    for (steps) |step| {
        try cdpOk(
            &engine,
            "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"x\":{d:.2},\"y\":{d:.2},\"button\":\"{s}\",\"clickCount\":1}}}}",
            .{ step[0], go[0], go[1], step[1] },
        );
    }
    try expectJs(
        &engine,
        "order",
        "pointerdown,mousedown(0/1),focus,pointermove(2/3),mousedown(2/3),pointermove(0/2),mouseup,click,pointerup,mouseup,auxclick",
    );
}

test "a cancelled pointerdown also drops mousemove until release, and cancelled mousedown is reported" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs(
        \\var go = document.getElementById("go"); order = ""; var veto = "pointerdown";
        \\["pointermove", "mousemove"].forEach(function(t) { go.addEventListener(t, log); });
        \\["pointerdown", "mousedown"].forEach(function(t) { go.addEventListener(t, function(ev) { if (ev.type === veto) ev.preventDefault(); }); });
    );
    const go = try centerOf(&engine, "go");
    const move = "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"mouseMoved\",\"x\":{d:.2},\"y\":{d:.2}}}}}";
    try cdpMouse(&engine, "mousePressed", go);
    try cdpOk(&engine, move, .{ go[0], go[1] });
    try cdpMouse(&engine, "mouseReleased", go);
    try cdpOk(&engine, move, .{ go[0], go[1] });
    try expectJs(&engine, "order", "pointerdown,pointermove,pointerup,click,pointermove,mousemove");

    _ = try engine.evalJs("veto = 'mousedown'");
    const vetoed = try clickId(&engine, "go");
    try testing.expect(vetoed.clicked and vetoed.default_prevented);
    _ = try engine.evalJs("veto = ''");
    const plain = try clickId(&engine, "go");
    try testing.expect(plain.clicked and !plain.default_prevented);
}

test "another key pressed while Space is held does not disarm the control" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    const agree = nodeById(&engine, "agree");
    try testing.expect(try engine.focusNode(agree));
    const key = "{{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"{s}\",\"key\":\"{s}\"}}}}";
    try cdpOk(&engine, key, .{ "rawKeyDown", "Space" });
    try cdpOk(&engine, key, .{ "rawKeyDown", "Shift" });
    try cdpOk(&engine, key, .{ "keyUp", "Shift" });
    try testing.expect(!dom_runtime_v2.forms.isChecked(engine.dom(), agree));
    try cdpOk(&engine, key, .{ "keyUp", "Space" });
    try testing.expect(dom_runtime_v2.forms.isChecked(engine.dom(), agree));
}

test "a navigation that fails after the document changed still changes the document id" {
    var fail_at: usize = 0;
    var failed_after_swap: usize = 0;
    while (true) : (fail_at += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        {
            var engine = try BrowserEngine.init(failing.allocator(), .{ .viewport_width = 160, .viewport_height = 80 });
            defer engine.deinit();
            try engine.navigateHtml(page_url, "<!doctype html><html><body><button id=\"old\">Go</button></body></html>");
            const doc_id = engine.documentId();
            const press = devtools_v2.input.MouseInput{ .kind = .pressed, .x = 10, .y = 10 };
            _ = try engine.dispatchMouseInput(press, .human);
            failing.fail_index = failing.alloc_index + fail_at;
            const result = engine.navigateHtml(next_url, next_page);
            failing.fail_index = std.math.maxInt(usize);
            if (result) |_| {} else |err| try testing.expectEqual(error.OutOfMemory, err);
            const swapped = engine.dom().getElementById("old") == null;
            try testing.expectEqual(swapped, engine.documentId() != doc_id);
            try testing.expectEqual(swapped, engine.state.input_states.of(.human).buttons == 0);
            try testing.expectEqualStrings(if (swapped) next_url else page_url, engine.currentUrl());
            if (swapped and failing.has_induced_failure) failed_after_swap += 1;
        }
        try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
        if (!failing.has_induced_failure) break;
    }
    try testing.expect(failed_after_swap > 0);
}

// ---------------------------------------------------------------------------
// Agreement with Chrome
// ---------------------------------------------------------------------------

/// Appended to a page, this logs the interaction events that reach the document as "type:id".
const logger =
    \\<script>
    \\  var log = "";
    \\  function take() { var l = log; log = ""; return l; }
    \\  ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "mousemove", "keydown", "keypress", "keyup", "beforeinput", "change", "focusin", "focusout", "submit"].forEach(function(type) {
    \\    document.addEventListener(type, function(ev) { log += ev.type + ":" + (ev.target.id || ev.target.tagName) + " "; });
    \\  });
    \\</script></body></html>
;

fn loadLogged(comptime body: []const u8) !BrowserEngine {
    var engine = try initEngine();
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body>" ++ body ++ logger);
    return engine;
}

fn pixelAt(engine: *BrowserEngine, id: []const u8) ![3]u8 {
    const p = try centerOf(engine, id);
    const pixels = try engine.renderRgba(testing.allocator);
    defer testing.allocator.free(pixels);
    const at = (@as(usize, @intFromFloat(p[1])) * 320 + @as(usize, @intFromFloat(p[0]))) * 4;
    return pixels[at..][0..3].*;
}

test "the focused element is painted with its :focus rule, and only that element" {
    var engine = try loadLogged(
        \\<style>button { width: 60px; height: 30px; border: 0; background: #ff0000; } button:focus { background: #0000ff; }</style>
        \\<button id="a"></button><button id="b"></button>
    );
    defer engine.deinit();
    const red = [3]u8{ 255, 0, 0 };
    const blue = [3]u8{ 0, 0, 255 };
    try testing.expectEqual(red, try pixelAt(&engine, "a"));
    try cdpKey(&engine, "Tab", "", 0);
    try testing.expectEqual(blue, try pixelAt(&engine, "a"));
    try testing.expectEqual(red, try pixelAt(&engine, "b"));
    _ = try clickId(&engine, "b");
    try testing.expectEqual(red, try pixelAt(&engine, "a"));
    try testing.expectEqual(blue, try pixelAt(&engine, "b"));
    _ = try engine.click(300, 200);
    try testing.expectEqual(red, try pixelAt(&engine, "b"));
}

test "Enter on a link clicks it instead of making a character" {
    var engine = try loadLogged("<a id=\"link\" href=\"#nowhere\">Go</a><button id=\"go\" type=\"button\">Go</button>");
    defer engine.deinit();
    try testing.expect(try engine.focusNode(nodeById(&engine, "link")));
    _ = try engine.evalJs("take()");
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "take()", "keydown:link click:link keyup:link ");
    // Nor when the character comes as an event of its own.
    for ([_][]const u8{ "rawKeyDown", "char", "keyUp" }) |kind| {
        try cdpOk(&engine, "{{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"{s}\",\"key\":\"Enter\",\"text\":\"\\r\"}}}}", .{kind});
    }
    try expectJs(&engine, "take()", "keydown:link click:link keyup:link ");
    try testing.expect(try engine.focusNode(nodeById(&engine, "go")));
    _ = try engine.evalJs("take()");
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "take()", "keydown:go keypress:go click:go keyup:go ");
}

test "Enter in a single-line field asks beforeinput before it submits" {
    var engine = try loadLogged(
        \\<form id="f"><input id="name"></form><form id="g"><input id="fixed" readonly></form>
        \\<script>
        \\  var veto = false; var seen = "";
        \\  document.getElementById("f").addEventListener("submit", function(ev) { ev.preventDefault(); });
        \\  document.getElementById("g").addEventListener("submit", function(ev) { ev.preventDefault(); });
        \\  document.getElementById("name").addEventListener("beforeinput", function(ev) { seen = ev.inputType + "/" + ev.data; if (veto) ev.preventDefault(); });
        \\</script>
    );
    defer engine.deinit();
    try testing.expect(try engine.focusNode(nodeById(&engine, "name")));
    _ = try engine.evalJs("take()");
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "take()", "keydown:name keypress:name beforeinput:name submit:f keyup:name ");
    try expectJs(&engine, "seen + document.getElementById('name').value", "insertLineBreak/null");
    _ = try engine.evalJs("veto = true");
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "take()", "keydown:name keypress:name beforeinput:name keyup:name ");
    // Nothing can be typed into a read-only field, so nothing is announced.
    try testing.expect(try engine.focusNode(nodeById(&engine, "fixed")));
    _ = try engine.evalJs("take()");
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "take()", "keydown:fixed keypress:fixed submit:g keyup:fixed ");
}

test "a disabled button gets pointer events and mousemove, and pressing it moves the focus away" {
    var engine = try loadLogged(
        \\<style>button { display: block; width: 100px; height: 30px; }</style>
        \\<button id="start">1</button><button>1</button><button id="off" disabled>2</button><button id="next">3</button>
        \\<div id="host" tabindex="0"><button id="held" disabled>4</button></div>
    );
    defer engine.deinit();
    _ = try clickId(&engine, "start");
    _ = try engine.evalJs("take()");
    const off = try centerOf(&engine, "off");
    try cdpMouse(&engine, "mouseMoved", off);
    try cdpClick(&engine, "off");
    try expectJs(&engine, "take()", "mousemove:off pointerdown:off focusout:start pointerup:off ");
    try testing.expectEqual(@as(?NodeId, null), engine.dom().activeElement());
    // Tab goes on from the place that was pressed.
    try cdpKey(&engine, "Tab", "", 0);
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "next")), engine.dom().activeElement());
    try cdpClick(&engine, "held");
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "host")), engine.dom().activeElement());
    // Cancelling pointerdown keeps the focus here too.
    _ = try engine.evalJs("document.getElementById('off').addEventListener('pointerdown', function(ev) { ev.preventDefault(); })");
    try cdpClick(&engine, "off");
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "host")), engine.dom().activeElement());
}

test "checkboxes and radio buttons without a value attribute report on" {
    var engine = try loadLogged("<input id=\"c\" type=\"checkbox\"><input id=\"r\" type=\"radio\"><input id=\"e\" type=\"checkbox\" value=\"\">");
    defer engine.deinit();
    _ = try engine.evalJs("var c = document.getElementById('c'); var r = document.getElementById('r'); var e = document.getElementById('e');");
    try expectJs(&engine, "c.value + '|' + r.value + '|' + e.value", "on|on|");
    _ = try clickId(&engine, "c");
    try expectJs(&engine, "c.value + '|' + c.checked", "on|true");
    try expectJs(&engine, "c.value = 'z'; c.value + '|' + c.getAttribute('value')", "z|z");
}

test "checked follows the control, takes assignments, and exists only on inputs" {
    var engine = try loadLogged(
        \\<input id="c" type="checkbox" checked><input id="r1" type="radio" name="g" checked><input id="r2" type="radio" name="g"><div id="d"></div>
    );
    defer engine.deinit();
    _ = try engine.evalJs("var c = document.getElementById('c'); var r1 = document.getElementById('r1'); var r2 = document.getElementById('r2'); var d = document.getElementById('d');");
    const steps = [_][2][]const u8{
        .{ "c.checked + ' ' + r1.checked + ' ' + r2.checked", "true true false" },
        .{ "c.checked = false; c.checked + ' [' + c.getAttribute('checked') + ']'", "false []" },
        .{ "r2.checked = true; r1.checked + ' ' + r2.checked", "false true" },
        .{ "Object.assign(c, { checked: 1 }) === c", "true" },
        .{ "c.checked", "true" },
        .{ "'' + d.checked", "undefined" },
        .{ "d.checked = 5; d.checked", "5" },
    };
    for (steps) |step| {
        errdefer std.debug.print("step: {s}\n", .{step[0]});
        try expectJs(&engine, step[0], step[1]);
    }
    try testing.expect(dom_runtime_v2.forms.isChecked(engine.dom(), nodeById(&engine, "c")));
    _ = try clickId(&engine, "c");
    try expectJs(&engine, "c.checked", "false");
}

test "document.activeElement is the focused element or the body" {
    var engine = try loadLogged("<input id=\"name\">");
    defer engine.deinit();
    try expectJs(&engine, "document.activeElement === document.body", "true");
    _ = try clickId(&engine, "name");
    try expectJs(&engine, "document.activeElement === document.getElementById('name')", "true");
    try expectJs(&engine, "document.activeElement.id", "name");
    _ = try engine.click(300, 200);
    try expectJs(&engine, "document.activeElement.tagName", "BODY");
}

test "addEventListener takes capture as a flag or an option" {
    var engine = try loadLogged("<div id=\"outer\"><button id=\"go\">Go</button></div>");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var order = ""; var outer = document.getElementById("outer"); var go = document.getElementById("go");
        \\go.addEventListener("click", function() { order += "t"; });
        \\go.addEventListener("click", function() { order += "T"; }, true);
        \\outer.addEventListener("click", function() { order += "b"; }, { capture: false });
        \\outer.addEventListener("click", function() { order += "C"; }, { capture: true });
        \\outer.addEventListener("click", function() { order += "D"; }, true);
    );
    _ = try clickId(&engine, "go");
    try expectJs(&engine, "order", "CDTtb");
}

const fragment_page =
    \\<style>body { margin: 0; } a, input, #there, #gap { display: block; height: 20px; } #gap { height: 400px; } #end { height: 900px; }</style>
    \\<a id="link" href="#">Go</a><input id="before"><div id="gap"></div><h2 id="there" style="margin: 0">There</h2>
    \\<input id="after"><a name="old">Old</a><div id="caf&#233;">x</div><div id="gone" style="display: none"></div><div id="end"></div>
;

test "a fragment link scrolls to its target and takes the focus off the link" {
    const cases = [_]struct { href: []const u8, y: f32, focused: ?[]const u8 = null, next: []const u8 }{
        .{ .href = "#there", .y = 440, .next = "after" },
        .{ .href = "#old", .y = 480, .next = "link" },
        .{ .href = "#caf%C3%A9", .y = 500, .next = "link" },
        .{ .href = "#after", .y = 460, .focused = "after", .next = "link" },
        // The top of the page, a hidden target, and none at all.
        .{ .href = "#", .y = 0, .focused = "link", .next = "before" },
        .{ .href = "#top", .y = 0, .focused = "link", .next = "before" },
        .{ .href = "#ToP", .y = 0, .focused = "link", .next = "before" },
        .{ .href = "#gone", .y = 10, .next = "link" },
        .{ .href = "#missing", .y = 10, .focused = "link", .next = "before" },
    };
    for (cases) |case| {
        errdefer std.debug.print("href: {s}\n", .{case.href});
        var engine = try loadLogged(fragment_page);
        defer engine.deinit();
        const script = try std.fmt.allocPrint(testing.allocator, "document.getElementById('link').setAttribute('href', '{s}')", .{case.href});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        try testing.expect(try engine.scroll(0, 10));
        // Twice, because the same link scrolls again.
        for (0..2) |_| {
            const res = try engine.click(5, 5);
            try testing.expect(res.hit and !res.navigated);
            try testing.expectApproxEqAbs(case.y, engine.state.scroll_y, 0.01);
            const focused: ?NodeId = if (case.focused) |id| nodeById(&engine, id) else null;
            try testing.expectEqual(focused, engine.dom().activeElement());
            _ = try engine.scroll(0, 10 - engine.state.scroll_y);
        }
        try cdpKey(&engine, "Tab", "", 0);
        try testing.expectEqual(@as(?NodeId, nodeById(&engine, case.next)), engine.dom().activeElement());
    }
}

test "a fragment link gives the focus only to a target that is rendered" {
    const cases = [_]struct { style: []const u8, box: []const u8 = "", focused: bool }{
        .{ .style = "display: none", .focused = false },
        .{ .style = "visibility: hidden", .focused = false },
        .{ .style = "", .box = "display: none", .focused = false },
        .{ .style = "", .focused = true },
        .{ .style = "height: 0; padding: 0; border: 0", .focused = true },
    };
    for (cases) |case| {
        errdefer std.debug.print("style: {s} box: {s}\n", .{ case.style, case.box });
        const html = try std.fmt.allocPrint(testing.allocator, "<a id=\"link\" href=\"#name\">Go</a><div style=\"{s}\"><input id=\"name\" style=\"{s}\"></div><input id=\"next\">", .{ case.box, case.style });
        defer testing.allocator.free(html);
        var engine = try initEngine();
        defer engine.deinit();
        try engine.navigateHtml(page_url, html);
        _ = try clickId(&engine, "link");
        try expectJs(&engine, "document.activeElement.id", if (case.focused) "name" else "");
        if (case.focused) try engine.typeText("a") else try testing.expectError(error.NoFocusedInput, engine.typeText("a"));
        try expectJs(&engine, "document.getElementById('name').value", if (case.focused) "a" else "");
        // Tab goes on from the target either way.
        try cdpKey(&engine, "Tab", "", 0);
        try expectJs(&engine, "document.activeElement.id", "next");
    }
}

test "location.hash scrolls like a link, going back returns, and pushState stays put" {
    var engine = try loadLogged(fragment_page);
    defer engine.deinit();
    _ = try clickId(&engine, "before");
    _ = try engine.evalJs("take(); location.hash = 'there'");
    try testing.expectApproxEqAbs(@as(f32, 440), engine.state.scroll_y, 0.01);
    try expectJs(&engine, "take()", "focusout:before ");
    // Shift+Tab goes on backwards from the target.
    try cdpKey(&engine, "Tab", "", 8);
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "before")), engine.dom().activeElement());
    try testing.expect(try engine.back());
    try testing.expectApproxEqAbs(@as(f32, 0), engine.state.scroll_y, 0.01);
    try testing.expect(try engine.forward());
    try testing.expectApproxEqAbs(@as(f32, 440), engine.state.scroll_y, 0.01);
    _ = try engine.evalJs("history.pushState(null, '', '#old')");
    try testing.expectApproxEqAbs(@as(f32, 440), engine.state.scroll_y, 0.01);
}

test "the page scrolls to content that is only absolutely positioned" {
    const cases = [_]struct { body: []const u8, y: f32 }{
        .{ .body = "<div style=\"position: absolute; top: 510px; width: 10px; height: 50px; margin-bottom: 30px\"></div>", .y = 320 },
        .{ .body = "<div style=\"position: fixed; top: 510px; width: 10px; height: 50px\"></div>", .y = 0 },
        .{ .body = "<div style=\"position: absolute; top: 510px; width: 0; height: 50px\"></div>", .y = 0 },
        .{ .body = "<div style=\"height: 20px\"><div style=\"height: 500px\"></div></div>", .y = 260 },
        .{ .body = "<div style=\"height: 20px; overflow: hidden\"><div style=\"height: 500px\"></div></div>", .y = 0 },
    };
    for (cases) |case| {
        errdefer std.debug.print("body: {s}\n", .{case.body});
        var engine = try initEngine();
        defer engine.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><html><body style=\"margin: 0\">{s}</body></html>", .{case.body});
        defer testing.allocator.free(html);
        try engine.navigateHtml(page_url, html);
        _ = try engine.scroll(0, 5000);
        try testing.expectApproxEqAbs(case.y, engine.state.scroll_y, 0.01);
    }
}

test "removing the focused element or its ancestor clears the focus without blur or change events" {
    for ([_][]const u8{ "document.getElementById('box').removeChild(document.getElementById('name'))", "document.body.removeChild(document.getElementById('box'))", "document.body.innerHTML = ''" }) |removal| {
        errdefer std.debug.print("{s}\n", .{removal});
        var engine = try loadLogged("<div id=\"box\"><input id=\"name\"></div>");
        defer engine.deinit();
        _ = try engine.evalJs("var blurs = 0; document.getElementById('name').addEventListener('blur', function() { blurs++; });");
        _ = try clickId(&engine, "name");
        try engine.typeText("a");
        const script = try std.fmt.allocPrint(testing.allocator, "take(); {s}", .{removal});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        try expectJs(&engine, "take() + blurs + document.activeElement.tagName", "0BODY");
    }
}

test "a key that leaves the page is released on the next page for a person and an agent alike" {
    const landing = "<!doctype html><html><body>next" ++ logger;
    const Route = enum { cdp, agent, typing };
    for ([_]Route{ .cdp, .agent, .typing }) |route| {
        errdefer std.debug.print("route: {t}\n", .{route});
        var engine = try initEngine();
        defer engine.deinit();
        try engine.addRoute(next_url, landing);
        try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/next\">Go</a></body></html>");
        switch (route) {
            .agent => try observeAndAct(&engine, "link", "\"action\":\"press\",\"key\":\"Enter\""),
            .cdp => {
                try testing.expect(try engine.focusNode(nodeById(&engine, "link")));
                try cdpKey(&engine, "Enter", "\\r", 0);
            },
            .typing => {
                try testing.expect(try engine.focusNode(nodeById(&engine, "link")));
                try engine.typeText("\nabc");
            },
        }
        try testing.expectEqualStrings(next_url, engine.currentUrl());
        // Nothing else that was meant for the first page arrives.
        try expectJs(&engine, "take()", "keyup:BODY ");
    }
}

test "hashchange names both addresses, also when going back" {
    var engine = try loadLogged(fragment_page);
    defer engine.deinit();
    _ = try engine.evalJs("var seen = ''; window.addEventListener('hashchange', function(ev) { seen = ev.oldURL + ' ' + ev.newURL + ' ' + location.hash; });");
    _ = try engine.evalJs("location.hash = 'there'");
    try expectJs(&engine, "seen", page_url ++ " " ++ page_url ++ "#there #there");
    _ = try engine.scroll(0, -1000);
    _ = try engine.click(5, 5);
    try expectJs(&engine, "seen", page_url ++ "#there " ++ page_url ++ "# ");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen", page_url ++ "# " ++ page_url ++ "#there #there");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen", page_url ++ "#there " ++ page_url ++ " ");
    _ = try engine.evalJs("seen = ''; history.pushState(null, '', '/other')");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen", "");
}

test "hashchange reports the move even when a listener changes the address first" {
    var engine = try loadLogged(fragment_page);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var seen = ""; window.addEventListener("hashchange", function(ev) { seen += ev.oldURL + " " + ev.newURL + " "; });
    );
    _ = try engine.evalJs("location.hash = 'a'");
    _ = try engine.evalJs("location.hash = 'b'");
    _ = try engine.evalJs("seen = ''; window.addEventListener('popstate', function() { history.replaceState(null, '', '#b'); });");
    try testing.expect(try engine.back());
    try expectJs(&engine, "seen + location.hash", page_url ++ "#b " ++ page_url ++ "#a #b");

    // Losing the focus runs a listener between the move and its event.
    _ = try clickId(&engine, "before");
    _ = try engine.evalJs(
        \\seen = "";
        \\document.getElementById("before").addEventListener("blur", function() { history.replaceState(null, "", "#c"); });
        \\location.hash = "there";
    );
    try expectJs(&engine, "seen + location.hash", page_url ++ "#b " ++ page_url ++ "#there #c");
}

test "a navigation to a fragment that fails leaves a history that can still be used" {
    const url = next_url ++ "#after";
    // The script queues a navigation to nowhere, which is followed once the page is in the history.
    const html = fragment_page ++ "<script>location.href = '/missing';</script>";
    for ([_]bool{ false, true }) |streamed| {
        var fail_at: usize = 0;
        var failed_in_history: usize = 0;
        while (true) : (fail_at += 1) {
            errdefer std.debug.print("streamed: {} fail_at: {d}\n", .{ streamed, fail_at });
            var failing = testing.FailingAllocator.init(testing.allocator, .{});
            {
                var engine = try BrowserEngine.init(failing.allocator(), .{ .viewport_width = 160, .viewport_height = 80 });
                defer engine.deinit();
                try engine.navigateHtml(page_url, next_page);
                failing.fail_index = failing.alloc_index + fail_at;
                const result = if (streamed) engine.navigateHtmlStreamed(url, &.{html}) else engine.navigateHtml(url, html);
                failing.fail_index = std.math.maxInt(usize);
                const entries = engine.state.history.items;
                if (result) |_| {} else |err| {
                    try testing.expectEqual(error.OutOfMemory, err);
                    if (entries.len == 2) failed_in_history += 1;
                }
                if (entries.len == 2) {
                    try testing.expectEqualStrings(url, entries[1].url);
                    try testing.expectEqualStrings(html, entries[1].html);
                }
            }
            try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
            if (!failing.has_induced_failure) break;
        }
        try testing.expect(failed_in_history > 0);
    }
}

test "a link to a place on another page keeps the fragment and scrolls there" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, "<!doctype html><html><body><script>var early = location.hash;</script>" ++ fragment_page ++ logger);
    try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/next#after\">Go</a></body></html>");
    const res = try clickId(&engine, "link");
    try testing.expect(res.navigated);
    try testing.expectEqualStrings(next_url ++ "#after", engine.currentUrl());
    try expectJs(&engine, "early", "#after");
    try testing.expectApproxEqAbs(@as(f32, 460), engine.state.scroll_y, 0.01);
    try testing.expectEqual(@as(?NodeId, nodeById(&engine, "after")), engine.dom().activeElement());
}

fn unloaded(engine: *BrowserEngine) !engine_v2.SubmissionRecord {
    const nav = engine.takeUnloadedNavigation();
    try testing.expect(nav != null);
    return nav.?;
}

test "a navigation without a route is left to the host, the last one with its fragment" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.addRoute(next_url, next_page);
    try testing.expectEqual(null, engine.takeUnloadedNavigation());
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><a id="link" href="/away?q=1#there">Away</a><a id="here" href="#here">Here</a><a id="next" href="/next">Next</a>
        \\<form id="f" method="post" action="/send"><input name="a" value="b c"></form></body></html>
    );
    _ = try clickId(&engine, "link");
    {
        var nav = try unloaded(&engine);
        defer nav.deinit(testing.allocator);
        try testing.expectEqualStrings("https://form.example/away?q=1#there", nav.url);
        try testing.expectEqual(.GET, nav.method);
        try testing.expectEqualStrings("", nav.body);
    }
    try testing.expectEqual(null, engine.takeUnloadedNavigation());
    try testing.expectEqualStrings("https://form.example/away?q=1", engine.lastNavigatedHref().?);

    // Moving within the page needs no host.
    _ = try clickId(&engine, "here");
    try testing.expectEqual(null, engine.takeUnloadedNavigation());

    _ = try engine.evalJs("location.href = '/first'; document.getElementById('f').submit();");
    {
        var nav = try unloaded(&engine);
        defer nav.deinit(testing.allocator);
        try testing.expectEqualStrings("https://form.example/send", nav.url);
        try testing.expectEqual(.POST, nav.method);
        try testing.expectEqualStrings("a=b+c", nav.body);
        try testing.expectEqualStrings("application/x-www-form-urlencoded", nav.content_type.?);
    }
    _ = try engine.evalJs("document.getElementById('f').submit(); location.href = '/last';");
    {
        var nav = try unloaded(&engine);
        defer nav.deinit(testing.allocator);
        try testing.expectEqualStrings("https://form.example/last", nav.url);
    }
    // A new document leaves nothing of the old one to load.
    _ = try clickId(&engine, "link");
    _ = try clickId(&engine, "next");
    try testing.expectEqualStrings(next_url, engine.currentUrl());
    try testing.expectEqual(null, engine.takeUnloadedNavigation());

    try engine.navigateHtml("https://form.example/third", next_page);
    try engine.dropPreviousHistoryEntry();
    try testing.expectEqualStrings("https://form.example/third", engine.currentUrl());
    try testing.expect(try engine.back());
    try testing.expectEqualStrings(page_url ++ "#here", engine.currentUrl());
    // Twice, because the first entry has none before it.
    for (0..2) |_| {
        try engine.dropPreviousHistoryEntry();
        try testing.expectEqual(@as(usize, 2), engine.domSummary().history_len);
        try testing.expectEqual(@as(?usize, 0), engine.domSummary().history_index);
    }
}

test "an address with a control character is not followed as it is" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body><a id=\"link\" href=\"/x\">x</a></body></html>");
    const link = nodeById(&engine, "link");
    for ([_][]const u8{
        "https://form.example/z HTTP/1.1\r\nX-Injected: yes\r\nX-Rest:",
        "/a\tb",
        "/a\x01b",
        "mailto:a b",
    }) |href| {
        errdefer std.debug.print("href: {s}\n", .{href});
        try engine.dom().setAttribute(link, "href", href);
        engine.clearConsole();
        _ = try clickId(&engine, "link");
        try testing.expectEqual(null, engine.lastNavigatedHref());
        try testing.expectEqual(null, engine.takeUnloadedNavigation());
        try testing.expectEqualStrings("navigation stopped: invalid URL", engine.consoleRing().get(0).?.message);
        try testing.expectEqualStrings(page_url, engine.currentUrl());
    }
    // A space alone is encoded.
    try engine.dom().setAttribute(link, "href", "/a b");
    _ = try clickId(&engine, "link");
    try testing.expectEqualStrings("https://form.example/a%20b", engine.lastNavigatedHref().?);
}

test "controls that opacity makes invisible are not for agents, while a pointer still hits them" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>button { display: block; height: 20px; } .none { opacity: 0; }</style></head><body>
        \\<button id="own" class="none" type="button">A</button><div class="none"><p><button id="nested" type="button">B</button></p></div>
        \\<div style="opacity: 0.04"><button id="faint" style="opacity: 0.04" type="button">C</button></div>
        \\<button id="filtered" style="filter: opacity(0)" type="button">D</button>
        \\<button id="half" style="opacity: 0.5" type="button">E</button><button id="shown" type="button">F</button>
        \\<script>
        \\  var hits = "";
        \\  document.body.addEventListener("click", function(ev) { hits += ev.target.id + " "; });
        \\</script></body></html>
    );
    const unseen = [_][]const u8{ "own", "nested", "faint", "filtered" };
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try testing.expectEqual(@as(usize, 2), obs.controls().len);
    for (unseen) |id| {
        errdefer std.debug.print("control: {s}\n", .{id});
        try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, id), click_action, .hidden);
        try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, id), "\"action\":\"press\",\"key\":\"Enter\"", .hidden);
    }
    try expectJs(&engine, "hits", "");
    try observeAndAct(&engine, "half", click_action);
    try observeAndAct(&engine, "shown", click_action);
    for (unseen) |id| {
        _ = try clickId(&engine, id);
        try cdpClick(&engine, id);
    }
    try expectJs(&engine, "hits", "half shown own own nested nested faint faint filtered filtered ");
}

const editing_page =
    \\<!doctype html><html><head><style>input, textarea { display: block; height: 30px; }</style></head><body>
    \\<input id="f"><textarea id="t"></textarea><input id="ro" value="keep" readonly><input id="p" type="password">
    \\<script>
    \\  var log = "";
    \\  function note(ev) { log += ev.type + (ev.inputType ? ":" + ev.inputType + ":" + ev.data : "") + " "; }
    \\  function take() { var l = log; log = ""; return l; }
    \\  var ids = ["f", "t", "ro", "p"]; var types = ["keydown", "keypress", "beforeinput", "input", "select", "keyup"];
    \\  for (var i = 0; i < ids.length; i++) for (var j = 0; j < types.length; j++) document.getElementById(ids[i]).addEventListener(types[j], note);
    \\  function el(id) { return document.getElementById(id); }
    \\</script></body></html>
;

const Way = enum { human, cdp, agent };

/// Presses one key, or "Control+" or "Meta+" and a key, the way a person, a CDP client, or an
/// agent does.
fn pressAs(engine: *BrowserEngine, way: Way, id: []const u8, key: []const u8) !void {
    const plus = std.mem.indexOfScalar(u8, key, '+');
    const name = if (plus) |at| key[at + 1 ..] else key;
    const down = devtools_v2.input.KeyInput{
        .kind = .key_down,
        .key = name,
        .text = if (plus == null and name.len == 1) name else "",
        .modifiers = .{ .ctrl = std.mem.startsWith(u8, key, "Control+"), .meta = std.mem.startsWith(u8, key, "Meta+") },
    };
    switch (way) {
        .human => {
            _ = try engine.dispatchKeyInput(down, .human);
            var up = down;
            up.kind = .key_up;
            up.text = "";
            _ = try engine.dispatchKeyInput(up, .human);
        },
        .cdp => try cdpKey(engine, down.key, down.text, @as(u4, @truncate(@as(u8, @bitCast(down.modifiers))))),
        .agent => {
            var buf: [64]u8 = undefined;
            try observeAndAct(engine, id, try std.fmt.bufPrint(&buf, "\"action\":\"press\",\"key\":\"{s}\"", .{key}));
        },
    }
}

test "Backspace, Delete and select-all edit a field with the same events for people, CDP and agents" {
    for (std.enums.values(Way)) |way| {
        errdefer std.debug.print("way: {s}\n", .{@tagName(way)});
        var engine = try initEngine();
        defer engine.deinit();
        try engine.navigateHtml(page_url, editing_page);
        try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
        const steps = [_]struct { set: ?[]const u8 = null, key: []const u8, log: []const u8, value: []const u8 }{
            // Nothing to delete is announced but not reported as a change.
            .{ .key = "Backspace", .log = "keydown beforeinput:deleteContentBackward:null keyup ", .value = "" },
            .{ .key = "Control+A", .log = "keydown keyup ", .value = "" },
            .{ .set = "ab\u{1f600}", .key = "Backspace", .log = "keydown beforeinput:deleteContentBackward:null input:deleteContentBackward:null keyup ", .value = "ab" },
            .{ .key = "Delete", .log = "keydown beforeinput:deleteContentForward:null keyup ", .value = "ab" },
            .{ .key = "Control+A", .log = "keydown select keyup ", .value = "ab" },
            .{ .key = "Backspace", .log = "keydown beforeinput:deleteContentBackward:null input:deleteContentBackward:null keyup ", .value = "" },
            .{ .set = "abc", .key = "Meta+A", .log = "keydown select keyup ", .value = "abc" },
            .{ .key = "Delete", .log = "keydown beforeinput:deleteContentForward:null input:deleteContentForward:null keyup ", .value = "" },
            .{ .set = "abc", .key = "Control+A", .log = "keydown select keyup ", .value = "abc" },
            .{ .key = "z", .log = "keydown keypress beforeinput:insertText:z input:insertText:z keyup ", .value = "z" },
            .{ .key = "y", .log = "keydown keypress beforeinput:insertText:y input:insertText:y keyup ", .value = "zy" },
            .{ .key = "Control+A", .log = "keydown select keyup ", .value = "zy" },
            // A new value from a script moves the caret to its end.
            .{ .set = "new", .key = "q", .log = "keydown keypress beforeinput:insertText:q input:insertText:q keyup ", .value = "newq" },
        };
        for (steps, 0..) |step, i| {
            errdefer std.debug.print("step {d}: {s}\n", .{ i, step.key });
            if (step.set) |value| {
                var buf: [64]u8 = undefined;
                _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "el('f').value = '{s}'", .{value}));
            }
            _ = try engine.evalJs("take()");
            try pressAs(&engine, way, "f", step.key);
            try expectJs(&engine, "take()", step.log);
            try expectJs(&engine, "el('f').value", step.value);
        }
        // Editing keys are one more way to change a value, so leaving the field reports it.
        _ = try engine.evalJs("var changes = 0; el('f').addEventListener('change', function() { changes++; })");
        try pressAs(&engine, way, "f", "Backspace");
        try testing.expect(try engine.focusNode(nodeById(&engine, "t")));
        try expectJs(&engine, "changes", "1");
    }
}

test "deleting respects readonly, disabled, and a cancelled keydown or beforeinput" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "ro")));
    _ = try engine.evalJs("take()");
    // Read-only text can be selected, but no edit is even announced.
    for ([_][]const u8{ "Backspace", "Control+A", "Backspace", "Delete" }) |key| try pressAs(&engine, .human, "ro", key);
    try expectJs(&engine, "take()", "keydown keyup keydown select keyup keydown keyup keydown keyup ");
    try expectJs(&engine, "el('ro').value", "keep");
    // A character is, even though it changes nothing. A line break is not.
    for ([_][]const u8{ "z", "Backspace" }) |key| try pressAs(&engine, .human, "ro", key);
    try expectJs(&engine, "take()", "keydown keypress beforeinput:insertText:z keyup keydown keyup ");
    _ = try engine.evalJs("el('t').setAttribute('readonly', ''); el('t').focus(); take()");
    _ = try engine.typeTextAs("1\n", .human);
    try expectJs(&engine, "take()", "keydown keypress beforeinput:insertText:1 keyup keydown keypress keyup ");
    try expectJs(&engine, "el('t').value + el('ro').value", "keep");

    _ = try engine.evalJs(
        \\el("f").value = "abc"; var stop = "";
        \\el("f").addEventListener("keydown", function(ev) { if (stop === "keydown") ev.preventDefault(); });
        \\el("f").addEventListener("beforeinput", function(ev) { if (stop === "beforeinput") ev.preventDefault(); if (stop === "lock") el("f").readOnly = true, el("f").setAttribute("readonly", ""); if (stop === "disable") el("f").setAttribute("disabled", ""); });
    );
    try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
    for ([_][]const u8{ "keydown", "beforeinput", "lock" }) |stop| {
        errdefer std.debug.print("stop: {s}\n", .{stop});
        var buf: [64]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "stop = '{s}'", .{stop}));
        try pressAs(&engine, .human, "f", "Backspace");
        try expectJs(&engine, "el('f').value", "abc");
    }
    _ = try engine.evalJs("el('f').removeAttribute('readonly'); stop = 'disable'");
    try pressAs(&engine, .human, "f", "Backspace");
    try expectJs(&engine, "el('f').value", "abc");
}

test "the selection ends with a press in the field, survives leaving it, and Tab makes one" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    _ = try engine.evalJs("el('f').value = 'abc'");
    _ = try clickId(&engine, "f");
    try pressAs(&engine, .human, "f", "Control+A");
    _ = try clickId(&engine, "f");
    try engine.typeText("d");
    try expectJs(&engine, "el('f').value", "abcd");

    try pressAs(&engine, .human, "f", "Control+A");
    _ = try clickId(&engine, "t");
    try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
    try engine.typeText("e");
    try expectJs(&engine, "el('f').value", "e");

    // Tab selects a single-line field but not a text area.
    _ = try engine.evalJs("el('t').value = 'note'");
    try pressAs(&engine, .human, "f", "Tab");
    try pressAs(&engine, .human, "t", "Backspace");
    try expectJs(&engine, "el('t').value", "not");
    _ = try engine.dispatchKeyInput(.{ .kind = .raw_key_down, .key = "Tab", .modifiers = .{ .shift = true } }, .human);
    try pressAs(&engine, .human, "f", "Backspace");
    try expectJs(&engine, "el('f').value", "");

    // Text without key events replaces the selection too, and a chord for something else keeps it.
    try engine.typeText("xyz");
    try pressAs(&engine, .human, "f", "Control+A");
    try cdpKey(&engine, "Backspace", "", 2);
    try cdpKey(&engine, "Delete", "", 8);
    try expectJs(&engine, "el('f').value", "xyz");
    _ = try engine.insertText("ok");
    try expectJs(&engine, "el('f').value", "ok");
}

test "any change of the value ends the selection, even when the old value comes back" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><form id="form"><input id="f" value="abc"><button id="reset" type="reset">Reset</button></form>
        \\<script>function el(id) { return document.getElementById(id); }</script></body></html>
    );
    const cases = [_]struct { steps: []const []const u8, value: []const u8 }{
        .{ .steps = &.{ "el('f').value = 'xyz'", "el('f').value = 'abc'" }, .value = "abcd" },
        .{ .steps = &.{"el('f').value = 'xyz'"}, .value = "xyzd" },
        .{ .steps = &.{"el('f').setAttribute('value', 'def')"}, .value = "defd" },
        // As in Chrome, these change nothing.
        .{ .steps = &.{"el('f').value = 'abc'"}, .value = "d" },
        .{ .steps = &.{}, .value = "d" },
    };
    for (cases, 0..) |case, i| {
        errdefer std.debug.print("case {d}\n", .{i});
        _ = try engine.evalJs("el('f').setAttribute('value', 'abc')");
        _ = try clickId(&engine, "reset");
        try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
        try pressAs(&engine, .human, "f", "Control+A");
        for (case.steps) |step| _ = try engine.evalJs(step);
        try engine.typeText("d");
        try expectJs(&engine, "el('f').value", case.value);
    }

    // A reset is a change only when it brings back another value.
    for ([_][2][]const u8{ .{ "xyz", "abcd" }, .{ "abc", "d" } }) |case| {
        _ = try engine.evalJs("el('f').setAttribute('value', 'abc')");
        var buf: [64]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "el('f').value = '{s}'", .{case[0]}));
        try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
        try pressAs(&engine, .human, "f", "Control+A");
        _ = try clickId(&engine, "reset");
        try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
        try engine.typeText("d");
        try expectJs(&engine, "el('f').value", case[1]);
    }
}

test "selecting all makes an agent's observation stale" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    _ = try clickId(&engine, "f");
    try engine.typeText("abc");
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try pressAs(&engine, .human, "f", "Control+A");
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "f"), "\"action\":\"type\",\"text\":\"x\"", .stale_revision);
}

test "control characters are never typed" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
    try engine.typeText("abc");
    _ = try engine.evalJs("take()");
    // Some clients send the character of Backspace along with the key.
    try cdpKey(&engine, "Backspace", "\\b", 0);
    try cdpOk(&engine, "{{\"id\":1,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"char\",\"text\":\"\\u007f\"}}}}", .{});
    try expectJs(&engine, "take()", "keydown beforeinput:deleteContentBackward:null input:deleteContentBackward:null keyup ");
    try expectJs(&engine, "el('f').value", "ab");
}

test "maxlength cuts typed text in UTF-16 units and leaves script values alone" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
    _ = try engine.evalJs("el('f').setAttribute('maxlength', '3'); el('t').setAttribute('maxlength', '3')");
    try engine.typeText("abc");
    _ = try engine.evalJs("take()");
    for (std.enums.values(Way)) |way| {
        errdefer std.debug.print("way: {s}\n", .{@tagName(way)});
        try pressAs(&engine, way, "f", "d");
        try expectJs(&engine, "take()", "keydown keypress beforeinput:insertText:d keyup ");
        try expectJs(&engine, "el('f').value", "abc");
    }
    const steps = [_]struct { value: []const u8, text: []const u8, log: []const u8, result: []const u8 }{
        // A character that needs two units is not split.
        .{ .value = "", .text = "ab\u{1f600}", .log = "beforeinput:insertText:ab\u{1f600} input:insertText:ab ", .result = "ab" },
        .{ .value = "\u{1f600}", .text = "\u{e9}z", .log = "beforeinput:insertText:\u{e9}z input:insertText:\u{e9} ", .result = "\u{1f600}\u{e9}" },
        .{ .value = "from a script", .text = "x", .log = "beforeinput:insertText:x ", .result = "from a script" },
    };
    for (steps, 0..) |step, i| {
        errdefer std.debug.print("step {d}\n", .{i});
        var buf: [64]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "el('f').value = '{s}'", .{step.value}));
        _ = try engine.insertText(step.text);
        try expectJs(&engine, "take()", step.log);
        try expectJs(&engine, "el('f').value", step.result);
    }
    // Selected text makes room.
    try pressAs(&engine, .human, "f", "Control+A");
    _ = try engine.insertText("12345");
    try expectJs(&engine, "el('f').value", "123");

    try testing.expect(try engine.focusNode(nodeById(&engine, "t")));
    try engine.typeText("ab\n\nc");
    try expectJs(&engine, "el('t').value", "ab\n");

    const limits = [_][2][]const u8{
        .{ " 2", "ab" }, .{ "2x", "ab" }, .{ "+2", "ab" }, .{ "0", "" }, .{ "-1", "abcd" }, .{ "", "abcd" }, .{ "x", "abcd" }, .{ "99999999999999999999999", "abcd" },
    };
    try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
    for (limits) |limit| {
        errdefer std.debug.print("maxlength: {s}\n", .{limit[0]});
        var buf: [96]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "el('f').value = ''; el('f').setAttribute('maxlength', '{s}')", .{limit[0]}));
        try engine.typeText("abcd");
        try expectJs(&engine, "el('f').value", limit[1]);
    }
    _ = try engine.evalJs("el('f').value = ''; el('f').setAttribute('maxlength', '2'); el('f').setAttribute('type', 'number')");
    try engine.typeText("1234");
    try expectJs(&engine, "el('f').value", "1234");
}

test "length limits block a form only for what was typed" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><form id="f" action="/save"><input id="long" name="a" maxlength="3" value="longer"><input id="short" name="b" minlength="3"><button id="go">Go</button></form></body></html>
    );
    try testing.expect(try engine.focusNode(nodeById(&engine, "short")));
    // Two characters, but seven bytes and three UTF-16 units.
    try engine.typeText("\u{20ac}\u{1f600}");
    const res = try clickId(&engine, "go");
    try testing.expect(res.submitted);
}

test "length limits apply only to a value that the user changed last" {
    const Step = union(enum) { script: []const u8, press: []const u8, type: []const u8, reset };
    const cases = [_]struct { attrs: []const u8, default: []const u8, steps: []const Step, submits: bool }{
        .{ .attrs = "minlength=2", .default = "\u{e9}", .steps = &.{}, .submits = true },
        .{ .attrs = "minlength=2", .default = "\u{e9}", .steps = &.{ .{ .press = "Backspace" }, .{ .type = "\u{e9}" } }, .submits = false },
        .{ .attrs = "minlength=2", .default = "", .steps = &.{ .{ .type = "a" }, .{ .script = "b" } }, .submits = true },
        .{ .attrs = "minlength=2", .default = "\u{e9}", .steps = &.{ .{ .type = "a" }, .{ .press = "Backspace" }, .reset }, .submits = true },
        .{ .attrs = "maxlength=3", .default = "toolong", .steps = &.{}, .submits = true },
        // A key that changes nothing is no edit.
        .{ .attrs = "maxlength=3", .default = "toolong", .steps = &.{.{ .type = "x" }}, .submits = true },
        .{ .attrs = "maxlength=3", .default = "toolong", .steps = &.{.{ .press = "Backspace" }}, .submits = false },
        .{ .attrs = "maxlength=3", .default = "four", .steps = &.{.{ .press = "Backspace" }}, .submits = true },
        .{ .attrs = "maxlength=3", .default = "", .steps = &.{ .{ .script = "toolong" }, .{ .press = "Backspace" } }, .submits = false },
        .{ .attrs = "maxlength=3", .default = "toolong", .steps = &.{ .{ .press = "Backspace" }, .{ .script = "script" } }, .submits = true },
        .{ .attrs = "maxlength=3", .default = "toolong", .steps = &.{ .{ .press = "Backspace" }, .reset }, .submits = true },
        .{ .attrs = "type=number minlength=3 maxlength=1", .default = "", .steps = &.{.{ .type = "12" }}, .submits = true },
    };
    for (cases, 0..) |case, i| for ([_]bool{ false, true }) |area| {
        if (area and std.mem.startsWith(u8, case.attrs, "type")) continue;
        errdefer std.debug.print("case {d}, textarea: {}\n", .{ i, area });
        var engine = try initEngine();
        defer engine.deinit();
        var buf: [512]u8 = undefined;
        const html = if (area)
            try std.fmt.bufPrint(&buf, "<!doctype html><html><body><form action='/save'><textarea id=f name=a {s}>{s}</textarea><button id=go>Go</button><button id=reset type=reset>Reset</button></form></body></html>", .{ case.attrs, case.default })
        else
            try std.fmt.bufPrint(&buf, "<!doctype html><html><body><form action='/save'><input id=f name=a {s} value='{s}'><button id=go>Go</button><button id=reset type=reset>Reset</button></form></body></html>", .{ case.attrs, case.default });
        try engine.navigateHtml(page_url, html);
        for (case.steps) |step| {
            try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
            switch (step) {
                .script => |value| {
                    var script: [96]u8 = undefined;
                    _ = try engine.evalJs(try std.fmt.bufPrint(&script, "document.getElementById('f').value = '{s}'", .{value}));
                },
                .press => |key| try pressAs(&engine, .human, "f", key),
                .type => |text| try engine.typeText(text),
                .reset => _ = try clickId(&engine, "reset"),
            }
        }
        const res = try clickId(&engine, "go");
        try testing.expectEqual(case.submits, res.submitted);
    };
}

test "a line break that does not fit is not counted as typed" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    _ = try engine.evalJs("el('t').setAttribute('maxlength', '1'); el('f').setAttribute('maxlength', '1')");
    try testing.expect(try engine.focusNode(nodeById(&engine, "t")));
    const cut = try engine.typeTextAs("a\n", .human);
    try expectJs(&engine, "el('t').value", "a");
    try testing.expectEqual(@as(usize, 1), cut.typed_characters);
    _ = try engine.evalJs("el('t').value = ''");
    const broken = try engine.typeTextAs("\nb", .human);
    try expectJs(&engine, "el('t').value", "\n");
    try testing.expectEqual(@as(usize, 1), broken.typed_characters);
    // Enter in a single-line field still takes effect without a character.
    try testing.expect(try engine.focusNode(nodeById(&engine, "f")));
    const entered = try engine.typeTextAs("a\n", .human);
    try testing.expectEqual(@as(usize, 2), entered.typed_characters);
}

test "the screen, the accessibility tree and the observation never show a password" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, editing_page);
    try testing.expect(try engine.focusNode(nodeById(&engine, "p")));
    try engine.typeText("hunt\u{e9}r");
    const typed = try PageHashes.take(&engine);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(testing.allocator);
    const page = try engine.ensureLayout();
    for (page.render_list.commands.items) |cmd| try text.appendSlice(testing.allocator, cmd.text);
    try testing.expect(std.mem.indexOf(u8, text.items, "hunt") == null);
    try testing.expectEqual(@as(usize, 6), std.mem.count(u8, text.items, "\u{2022}"));

    for ([_][]const u8{ "Agent.observe", "Accessibility.getFullAXTree" }) |method| {
        const request = try std.fmt.allocPrint(testing.allocator, "{{\"id\":1,\"method\":\"{s}\"}}", .{method});
        defer testing.allocator.free(request);
        const response = try engine.devtoolsDispatch(testing.allocator, request);
        defer testing.allocator.free(response);
        try testing.expect(std.mem.indexOf(u8, response, "\"result\"") != null);
        try testing.expect(std.mem.indexOf(u8, response, "hunt") == null);
    }
    // Another password of that length looks the same, a longer one does not.
    _ = try engine.evalJs("el('p').value = '      '");
    try testing.expectEqualSlices(u8, &typed.pixels, &(try PageHashes.take(&engine)).pixels);
    try engine.typeText("7");
    try testing.expect(!std.mem.eql(u8, &typed.pixels, &(try PageHashes.take(&engine)).pixels));
}

test "a press lands on the box under it, painted or not" {
    var engine = try initEngine();
    defer engine.deinit();
    const html =
        \\<!doctype html><html><head><style>
        \\  body { margin: 0; } #link { display: block; height: 40px; } .row { height: 30px; }
        \\  #through { pointer-events: none; } #gone { visibility: hidden; } #clear { opacity: 0; }
        \\  #round { width: 100px; border-radius: 15px; }
        \\  #behind { position: absolute; z-index: -1; left: 0; top: 160px; width: 100px; height: 30px; background: #ff0000; }
        \\</style></head><body>
        \\<a id="link" href="#x">t</a><div id="empty" class="row"></div><div id="through" class="row"></div><div id="gone" class="row"></div>
        \\<div id="clear" class="row"></div><div id="cover" class="row"><div id="behind"></div></div><div id="round" class="row"></div>
        \\<script>
        \\  var hits = "";
        \\  document.addEventListener("click", function(ev) { hits += (ev.target.id || ev.target.tagName) + " "; });
        \\</script></body></html>
    ;
    try engine.navigateHtml(page_url, html);
    const points = [_][2]f32{ .{ 250, 30 }, .{ 250, 55 }, .{ 250, 85 }, .{ 250, 115 }, .{ 250, 145 }, .{ 50, 175 }, .{ 50, 205 }, .{ 1, 191 } };
    const expected = "link empty BODY BODY clear cover round BODY ";
    for (points) |p| _ = try engine.click(p[0], p[1]);
    try expectJs(&engine, "hits", expected);
    try testing.expectEqualStrings("https://form.example/page#x", engine.currentUrl());
    _ = try engine.evalJs("hits = ''");
    for (points) |p| {
        try cdpMouse(&engine, "mousePressed", p);
        try cdpMouse(&engine, "mouseReleased", p);
    }
    try expectJs(&engine, "hits", expected);
}

test "an agent uses an unpainted control where it shows and respects an unpainted cover" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>
        \\  body { margin: 0; } button { display: block; width: 100px; height: 40px; }
        \\  #plain { background: transparent; border: none; } #over { position: absolute; left: 0; top: 40px; width: 100px; height: 40px; }
        \\</style></head><body><button id="plain" type="button">Go</button><button id="under" type="button">Pay</button><div id="over"></div>
        \\<script>var hits = ""; document.body.addEventListener("click", function(ev) { hits += ev.target.id + " "; });</script></body></html>
    );
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "under"), click_action, .covered);
    try observeAndAct(&engine, "plain", click_action);
    try expectJs(&engine, "hits", "plain ");
}
