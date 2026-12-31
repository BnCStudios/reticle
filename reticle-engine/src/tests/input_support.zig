const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime_mod = @import("dom_runtime");
const devtools_mod = @import("devtools");

const BrowserEngine = engine_mod.BrowserEngine;
const NodeId = dom_runtime_mod.NodeId;
const testing = std.testing;

pub const page_url = "https://form.example/page";

pub fn initEngine() !BrowserEngine {
    return BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240 });
}

pub fn expectJs(engine: *BrowserEngine, expression: []const u8, expected: []const u8) !void {
    const val = try engine.evalJs(expression);
    const text = try val.formatAlloc(testing.allocator);
    defer testing.allocator.free(text);
    const actual = if (val == .string) val.string.bytes else text;
    try testing.expectEqualStrings(expected, actual);
}

pub fn nodeById(engine: *BrowserEngine, id: []const u8) NodeId {
    return engine.dom().getElementById(id).?;
}

pub fn centerOf(engine: *BrowserEngine, id: []const u8) ![2]f32 {
    const r = (try engine.elementRectById(id)).?;
    return .{ r.x + r.w / 2, r.y + r.h / 2 };
}

pub fn clickId(engine: *BrowserEngine, id: []const u8) !engine_mod.ClickResult {
    const p = try centerOf(engine, id);
    return engine.click(p[0], p[1]);
}

/// Sends one CDP request and returns the parsed response.
pub fn cdp(engine: *BrowserEngine, comptime fmt: []const u8, args: anytype) !std.json.Parsed(std.json.Value) {
    const request = try std.fmt.allocPrint(testing.allocator, fmt, args);
    defer testing.allocator.free(request);
    const response = try engine.devtoolsDispatch(testing.allocator, request);
    defer testing.allocator.free(response);
    return std.json.parseFromSlice(std.json.Value, testing.allocator, response, .{ .allocate = .alloc_always });
}

pub fn cdpOk(engine: *BrowserEngine, comptime fmt: []const u8, args: anytype) !void {
    var parsed = try cdp(engine, fmt, args);
    defer parsed.deinit();
    if (parsed.value.object.get("error")) |e| {
        std.debug.print("unexpected CDP error: {s}\n", .{e.object.get("message").?.string});
        return error.UnexpectedCdpError;
    }
}

pub fn cdpMouse(engine: *BrowserEngine, kind: []const u8, p: [2]f32) !void {
    try cdpOk(
        engine,
        "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"x\":{d:.2},\"y\":{d:.2},\"button\":\"left\",\"clickCount\":1}}}}",
        .{ kind, p[0], p[1] },
    );
}

pub fn cdpClick(engine: *BrowserEngine, id: []const u8) !void {
    const p = try centerOf(engine, id);
    try cdpMouse(engine, "mousePressed", p);
    try cdpMouse(engine, "mouseReleased", p);
}

/// Presses and releases one key. `text` is the JSON-escaped text the key produces.
pub fn cdpKey(engine: *BrowserEngine, key: []const u8, text: []const u8, modifiers: u8) !void {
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

pub const Observation = struct {
    parsed: std.json.Parsed(std.json.Value),
    /// What it calls node 0.
    first_node: u64,

    pub fn take(engine: *BrowserEngine) !Observation {
        var parsed = try cdp(engine, "{{\"id\":10,\"method\":\"Agent.observe\"}}", .{});
        errdefer parsed.deinit();
        try testing.expect(parsed.value.object.get("result") != null);
        return .{ .parsed = parsed, .first_node = engine.state.devtools.first_node };
    }

    pub fn deinit(self: *Observation) void {
        self.parsed.deinit();
    }

    pub fn result(self: *const Observation) std.json.ObjectMap {
        return self.parsed.value.object.get("result").?.object;
    }

    pub fn documentId(self: *const Observation) []const u8 {
        return self.result().get("documentId").?.string;
    }

    pub fn revision(self: *const Observation) i64 {
        return self.result().get("revision").?.integer;
    }

    pub fn controls(self: *const Observation) []std.json.Value {
        return self.result().get("controls").?.array.items;
    }

    pub fn find(self: *const Observation, node: NodeId) ?std.json.ObjectMap {
        for (self.controls()) |c| {
            if (c.object.get("nodeId").?.integer == self.first_node + node) return c.object;
        }
        return null;
    }
};

/// `actOn` for a node of the displayed document.
pub fn actWith(engine: *BrowserEngine, document_id: []const u8, revision: i64, node: NodeId, action: []const u8) !?[]u8 {
    return actOn(engine, document_id, revision, engine.state.devtools.numberOf(node), action);
}

/// Sends `Agent.act` with `number` as it is. `action` is the JSON fragment naming the action. Returns
/// the refusal message, or null when the action was performed. The caller frees the message.
pub fn actOn(engine: *BrowserEngine, document_id: []const u8, revision: i64, number: u64, action: []const u8) !?[]u8 {
    var parsed = try cdp(
        engine,
        "{{\"id\":11,\"method\":\"Agent.act\",\"params\":{{\"documentId\":\"{s}\",\"revision\":{d},\"nodeId\":{d},{s}}}}}",
        .{ document_id, revision, number, action },
    );
    defer parsed.deinit();
    if (parsed.value.object.get("error")) |e| {
        try testing.expectEqual(devtools_mod.json_rpc.ErrorCode.server_error, e.object.get("code").?.integer);
        return try testing.allocator.dupe(u8, e.object.get("message").?.string);
    }
    try testing.expect(parsed.value.object.get("result").?.object.get("performed").?.bool);
    return null;
}

/// Observes, then acts on the element with this id.
pub fn observeAndAct(engine: *BrowserEngine, id: []const u8, action: []const u8) !void {
    var obs = try Observation.take(engine);
    defer obs.deinit();
    if (try actWith(engine, obs.documentId(), obs.revision(), nodeById(engine, id), action)) |message| {
        defer testing.allocator.free(message);
        std.debug.print("unexpected refusal: {s}\n", .{message});
        return error.UnexpectedRefusal;
    }
}

const Hash = [std.crypto.hash.sha2.Sha256.digest_length]u8;

pub const PageHashes = struct {
    dom: Hash,
    pixels: Hash,

    /// The DOM hash covers structure, attributes, live form values, and the focused element.
    pub fn take(engine: *BrowserEngine) !PageHashes {
        const Sha256 = std.crypto.hash.sha2.Sha256;
        const html = try engine_mod.serializeDomForRender(testing.allocator, engine.dom());
        defer testing.allocator.free(html);
        var h = Sha256.init(.{});
        h.update(html);
        h.update(std.mem.asBytes(&std.mem.nativeToLittle(u32, engine.dom().activeElement() orelse dom_runtime_mod.none)));
        var out: PageHashes = undefined;
        h.final(&out.dom);
        const pixels = try engine.renderRgba(testing.allocator);
        defer testing.allocator.free(pixels);
        Sha256.hash(pixels, &out.pixels, .{});
        return out;
    }

    pub fn expectEqual(expected: PageHashes, actual: PageHashes) !void {
        try testing.expectEqualSlices(u8, &expected.dom, &actual.dom);
        try testing.expectEqualSlices(u8, &expected.pixels, &actual.pixels);
    }
};

pub const logging_page =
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

pub const click_action = "\"action\":\"click\"";

pub const next_url = "https://form.example/next";
pub const next_page = "<!doctype html><html><body><p id=\"next\">next</p></body></html>";

/// Appended to a page, this logs the interaction events that reach the document as "type:id".
pub const logger =
    \\<script>
    \\  var log = "";
    \\  function take() { var l = log; log = ""; return l; }
    \\  ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "mousemove", "keydown", "keypress", "keyup", "beforeinput", "change", "focusin", "focusout", "submit"].forEach(function(type) {
    \\    document.addEventListener(type, function(ev) { log += ev.type + ":" + (ev.target.id || ev.target.tagName) + " "; });
    \\  });
    \\</script></body></html>
;

pub fn loadLogged(comptime body: []const u8) !BrowserEngine {
    var engine = try initEngine();
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><html><body>" ++ body ++ logger);
    return engine;
}

pub const editing_page =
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

pub const Way = enum { human, cdp, agent };

/// Presses one key, or "Control+" or "Meta+" and a key, the way a person, a CDP client, or an
/// agent does.
pub fn pressAs(engine: *BrowserEngine, way: Way, id: []const u8, key: []const u8) !void {
    const plus = std.mem.indexOfScalar(u8, key, '+');
    const name = if (plus) |at| key[at + 1 ..] else key;
    const down = devtools_mod.input.KeyInput{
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
