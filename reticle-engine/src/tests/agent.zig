const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime_mod = @import("dom_runtime");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const NodeId = dom_runtime_mod.NodeId;
const testing = std.testing;
const Observation = input_support_mod.Observation;
const PageHashes = input_support_mod.PageHashes;
const actOn = input_support_mod.actOn;
const actWith = input_support_mod.actWith;
const cdp = input_support_mod.cdp;
const cdpClick = input_support_mod.cdpClick;
const cdpKey = input_support_mod.cdpKey;
const cdpMouse = input_support_mod.cdpMouse;
const cdpOk = input_support_mod.cdpOk;
const centerOf = input_support_mod.centerOf;
const clickId = input_support_mod.clickId;
const click_action = input_support_mod.click_action;
const editing_page = input_support_mod.editing_page;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const logging_page = input_support_mod.logging_page;
const nodeById = input_support_mod.nodeById;
const observeAndAct = input_support_mod.observeAndAct;
const page_url = input_support_mod.page_url;
const pressAs = input_support_mod.pressAs;

/// `expectRefusalOf` for a node of the displayed document.
fn expectRefusal(
    engine: *BrowserEngine,
    document_id: []const u8,
    revision: i64,
    node: NodeId,
    action: []const u8,
    expected: engine_mod.agent.Refusal,
) !void {
    return expectRefusalOf(engine, document_id, revision, engine.state.devtools.numberOf(node), action, expected);
}

/// Asserts that `Agent.act` refuses `number` with `expected`, traces that and leaves the page exactly as it was.
fn expectRefusalOf(
    engine: *BrowserEngine,
    document_id: []const u8,
    revision: i64,
    number: u64,
    action: []const u8,
    expected: engine_mod.agent.Refusal,
) !void {
    const before = try PageHashes.take(engine);
    const generation = engine.dom().generation;
    const revision_before = try engine.documentRevision();
    engine.clearTraceLog();
    const message = try actOn(engine, document_id, revision, number, action);
    defer if (message) |text| testing.allocator.free(text);
    try testing.expectEqualStrings(expected.message(), message orelse "the action was not refused");
    // The first entry is for the message itself.
    const traced = engine.traceLog().get(1) orelse return error.NotTraced;
    try testing.expectEqualStrings("Agent.refused", traced.name);
    try testing.expectEqualStrings(@tagName(expected), traced.detail);
    try testing.expectEqual(generation, engine.dom().generation);
    try testing.expectEqual(revision_before, try engine.documentRevision());
    try PageHashes.expectEqual(before, try PageHashes.take(engine));
}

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
        var parsed = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.getBoxModel\",\"params\":{{\"nodeId\":{d}}}}}", .{engine.state.devtools.numberOf(node)});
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
    const old_number: u64 = @intCast(old.find(old_node).?.get("nodeId").?.integer);

    // The same page again: revisions repeat, but documentId and nodeId do not.
    try engine.navigateHtml(page_url, html);
    var fresh = try Observation.take(&engine);
    defer fresh.deinit();
    try testing.expectEqual(old_node, nodeById(&engine, "go"));
    try testing.expectEqual(old.revision(), fresh.revision());
    const fresh_number: u64 = @intCast(fresh.find(old_node).?.get("nodeId").?.integer);
    try testing.expect(old_number < engine.state.devtools.first_node);
    // A client sends back what it was told, unchanged.
    try expectRefusalOf(&engine, old.documentId(), old.revision(), old_number, click_action, .stale_document);
    try expectRefusalOf(&engine, fresh.documentId(), fresh.revision(), old_number, click_action, .unknown_control);
    try expectJs(&engine, "hits", "0");

    try testing.expect(try engine.reload());
    try testing.expect(fresh_number < engine.state.devtools.first_node);
    try expectRefusalOf(&engine, fresh.documentId(), fresh.revision(), fresh_number, click_action, .stale_document);
    for ([_][]const u8{ "0", "-1" }) |number| {
        var answer = try cdp(&engine, "{{\"id\":1,\"method\":\"Agent.act\",\"params\":{{\"documentId\":\"{s}\",\"revision\":{d},\"nodeId\":{s},{s}}}}}", .{ fresh.documentId(), fresh.revision(), number, click_action });
        defer answer.deinit();
        const refused = answer.value.object.get("error").?.object;
        try testing.expectEqual(-32602, refused.get("code").?.integer);
        try testing.expectEqualStrings("Invalid nodeId", refused.get("message").?.string);
    }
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
    try testing.expect(dom_runtime_mod.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
    try testing.expectEqual(@as(u64, 0), engine.humanGestureCount());
    try testing.expect(!engine.hasHumanActivation());

    var inputs: usize = 0;
    var i: usize = 0;
    while (engine.traceLog().get(i)) |entry| : (i += 1) {
        try testing.expect(std.mem.indexOf(u8, entry.detail, "s3cret") == null);
        if (entry.category != .input) continue;
        inputs += 1;
        try testing.expectEqual(dom_runtime_mod.EventOrigin.agent, entry.origin);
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

test "Agent.act never activates a control nested inside the one it names" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><head><style>
        \\  body { margin: 0; } div { width: 200px; } button { display: block; width: 200px; height: 40px; background: #dddddd; }
        \\  #half { height: 80px; background: #eeeeee; } #half button { width: 200px; height: 50px; } #labeled label, #metered label { display: block; height: 40px; background: #eeeeee; }
        \\</style></head><body>
        \\<div id="full" tabindex="0"><button id="delete" type="button">Delete</button></div>
        \\<div id="half" tabindex="0"><button id="remove" type="button">Remove</button></div>
        \\<div id="labeled" tabindex="0"><label for="agree">Agree</label></div><input id="agree" type="checkbox">
        \\<div id="metered" tabindex="0"><label onclick="if (event.target === this) hits += 'metered '">Level<meter></meter></label></div>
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
    for ([_][]const u8{ "delete", "half", "remove", "metered" }) |id| {
        const blocked = obs.find(nodeById(&engine, id)).?.get("blocked");
        try testing.expectEqualStrings("", if (blocked) |why| why.string else "");
        try observeAndAct(&engine, id, click_action);
    }
    try expectJs(&engine, "hits", "delete half remove metered ");
    try testing.expect(!dom_runtime_mod.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
}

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
            fn on(ctx: ?*anyopaque, _: *dom_runtime_mod.Event, doc: *dom_runtime_mod.Dom) void {
                const self: *@This() = @ptrCast(@alignCast(ctx.?));
                self.seen += 1;
                if (self.seen == 3) _ = doc.focusWithEvents(self.to, self.engine.state.events) catch unreachable;
            }
        };
        var mover = Mover{ .engine = &engine, .to = other };
        _ = try engine.state.events.addEventListener(nodeById(&engine, "name"), case.event, Mover.on, &mover, .{});

        var obs = try Observation.take(&engine);
        defer obs.deinit();
        var parsed = try cdp(
            &engine,
            "{{\"id\":1,\"method\":\"Agent.act\",\"params\":{{\"documentId\":\"{s}\",\"revision\":{d},\"nodeId\":{d},\"action\":\"type\",\"text\":\"abcde\"}}}}",
            .{ obs.documentId(), obs.revision(), engine.state.devtools.numberOf(nodeById(&engine, "name")) },
        );
        defer parsed.deinit();
        try testing.expectEqual(case.typed, parsed.value.object.get("result").?.object.get("typedCharacters").?.integer);
        try expectJs(&engine, "document.getElementById('name').value + '|' + document.getElementById('other').value + '|' + stray", blk: {
            var buf: [32]u8 = undefined;
            break :blk try std.fmt.bufPrint(&buf, "{s}||0", .{case.value});
        });
    }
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

test "an agent fills a field in place of its text" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><input id="f" value="old text"><textarea id="t">two&#10;lines</textarea><input id="r" value="kept" readonly>
        \\<script>var log = ""; for (const id of ["f", "t", "r"]) for (const type of ["input", "change"])
        \\  document.getElementById(id).addEventListener(type, function(ev) { log += id + ":" + type + ":" + ev.isTrusted + " "; });</script></body></html>
    );
    try observeAndAct(&engine, "f", "\"action\":\"fill\",\"text\":\"n\u{e9}w\"");
    try expectJs(&engine, "document.getElementById('f').value", "n\u{e9}w");
    try observeAndAct(&engine, "t", "\"action\":\"fill\",\"text\":\"\"");
    try expectJs(&engine, "document.getElementById('t').value", "");
    try expectJs(&engine, "log", "f:input:true f:input:true f:input:true f:change:true t:input:true ");
    // A field that is empty already stays so.
    try observeAndAct(&engine, "t", "\"action\":\"fill\",\"text\":\"\"");
    try expectJs(&engine, "log", "f:input:true f:input:true f:input:true f:change:true t:input:true ");

    var obs = try Observation.take(&engine);
    defer obs.deinit();
    try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "r"), "\"action\":\"fill\",\"text\":\"x\"", .not_editable);
}

test "an agent chooses an option by its value or its label" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><select id="s"><option value="a">First</option><option value="b"> Second </option>
        \\<option value="c" disabled>Third</option><option>a b</option></select><button id="other">Other</button>
        \\<script>var log = ""; for (const type of ["focus", "input", "change"])
        \\  document.getElementById("s").addEventListener(type, function(ev) { log += type + ":" + this.value + ":" + ev.isTrusted + " "; });</script></body></html>
    );
    try observeAndAct(&engine, "s", "\"action\":\"select\",\"option\":\"Second\"");
    try expectJs(&engine, "log", "focus:a:true input:b:true change:b:true ");
    try observeAndAct(&engine, "s", "\"action\":\"select\",\"option\":\"b\"");
    try expectJs(&engine, "log", "focus:a:true input:b:true change:b:true ");
    try observeAndAct(&engine, "s", "\"action\":\"select\",\"option\":\"a b\"");
    try expectJs(&engine, "document.getElementById('s').value + ' ' + log.slice(-16)", "a b change:a b:true ");

    var obs = try Observation.take(&engine);
    defer obs.deinit();
    const document_id = obs.documentId();
    try expectRefusal(&engine, document_id, obs.revision(), nodeById(&engine, "s"), "\"action\":\"select\",\"option\":\"c\"", .no_such_option);
    try expectRefusal(&engine, document_id, obs.revision(), nodeById(&engine, "s"), "\"action\":\"select\",\"option\":\"d\"", .no_such_option);
    try expectRefusal(&engine, document_id, obs.revision(), nodeById(&engine, "other"), "\"action\":\"select\",\"option\":\"a\"", .no_such_option);
}

test "an agent chooses an option in a group" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><html><body><select id="s"><option value="a">First</option>
        \\<optgroup label="G"><option value="b">Second</option><option value="c" disabled>Third</option></optgroup>
        \\<optgroup label="H" disabled><option value="d">Fourth</option></optgroup><option value="e">Fifth</option></select></body></html>
    );
    try observeAndAct(&engine, "s", "\"action\":\"select\",\"option\":\"Second\"");
    try expectJs(&engine, "document.getElementById('s').value", "b");
    try observeAndAct(&engine, "s", "\"action\":\"select\",\"option\":\"e\"");
    try expectJs(&engine, "document.getElementById('s').value", "e");
    var obs = try Observation.take(&engine);
    defer obs.deinit();
    inline for (.{ "c", "d", "Fourth" }) |option| {
        try expectRefusal(&engine, obs.documentId(), obs.revision(), nodeById(&engine, "s"), "\"action\":\"select\",\"option\":\"" ++ option ++ "\"", .no_such_option);
    }
}
