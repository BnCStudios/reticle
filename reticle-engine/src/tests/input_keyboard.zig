const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const cdp = input_support_mod.cdp;
const cdpKey = input_support_mod.cdpKey;
const cdpOk = input_support_mod.cdpOk;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const loadLogged = input_support_mod.loadLogged;
const logging_page = input_support_mod.logging_page;
const nodeById = input_support_mod.nodeById;
const observeAndAct = input_support_mod.observeAndAct;
const page_url = input_support_mod.page_url;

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
    try testing.expect(!dom_runtime_mod.forms.isChecked(engine.dom(), agree));
    try cdpOk(&engine, "{{\"id\":2,\"method\":\"Input.dispatchKeyEvent\",\"params\":{{\"type\":\"keyUp\",\"code\":\"Space\"}}}}", .{});
    try testing.expect(dom_runtime_mod.forms.isChecked(engine.dom(), agree));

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

test "Enter skips the select's own button when choosing a form submitter" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url,
        \\<!doctype html><form id=f><input id=q>
        \\<select><button id=picker><selectedcontent></selectedcontent></button><option>A</option></select>
        \\<button id=send>Send</button></form>
        \\<script>
        \\  var form = document.getElementById('f'), picker = document.getElementById('picker'), submitted = '';
        \\  form.addEventListener('submit', function(e) { e.preventDefault(); submitted = e.submitter.id; });
        \\  function submitPicker() { try { form.requestSubmit(picker); return submitted; } catch (e) { return e.name; } }
        \\</script>
    );
    try testing.expect(try engine.focusNode(nodeById(&engine, "q")));
    try cdpKey(&engine, "Enter", "\\r", 0);
    try expectJs(&engine, "submitted", "send");
    try expectJs(&engine, "picker.type + ',' + document.getElementById('send').type", "button,submit");
    try expectJs(&engine, "submitPicker()", "TypeError");
    try expectJs(&engine, "picker.setAttribute('type', 'other'); submitPicker()", "TypeError");
    try expectJs(&engine, "picker.type", "button");
    try expectJs(&engine, "picker.setAttribute('type', 'SuBmIt'); submitPicker()", "picker");
    try expectJs(&engine, "picker.type", "submit");
    try expectJs(&engine, "picker.type = 'ReSeT'; picker.type", "reset");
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
    try testing.expect(!dom_runtime_mod.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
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
        // As in Chrome, a node that is not there is no malformed parameter.
        const code = if (std.mem.indexOf(u8, request, "DOM.focus") != null) "-32000" else "-32602";
        try testing.expect(std.mem.indexOf(u8, response, code) != null);
    }
    var parsed = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{engine.state.devtools.numberOf(nodeById(&engine, "p"))});
    defer parsed.deinit();
    try testing.expectEqualStrings("Element is not focusable", parsed.value.object.get("error").?.object.get("message").?.string);
    try testing.expectError(error.NoFocusedInput, engine.typeText("x"));
}

test "DOM.focus accepts an objectId and fires focus events" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    var resolved = try cdp(&engine, "{{\"id\":1,\"method\":\"DOM.resolveNode\",\"params\":{{\"nodeId\":{d}}}}}", .{engine.state.devtools.numberOf(nodeById(&engine, "name"))});
    defer resolved.deinit();
    const object_id = resolved.value.object.get("result").?.object.get("object").?.object.get("objectId").?.string;
    try cdpOk(&engine, "{{\"id\":2,\"method\":\"DOM.focus\",\"params\":{{\"objectId\":\"{s}\"}}}}", .{object_id});
    try testing.expectEqual(nodeById(&engine, "name"), engine.dom().activeElement().?);
    try expectJs(&engine, "order", "focus");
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
    try testing.expect(!dom_runtime_mod.forms.isChecked(engine.dom(), agree));
    try cdpOk(&engine, key, .{ "keyUp", "Space" });
    try testing.expect(dom_runtime_mod.forms.isChecked(engine.dom(), agree));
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
