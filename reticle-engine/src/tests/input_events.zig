const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const input_support_mod = @import("input_support.zig");

const NodeId = dom_runtime_mod.NodeId;
const testing = std.testing;
const cdpClick = input_support_mod.cdpClick;
const cdpKey = input_support_mod.cdpKey;
const cdpMouse = input_support_mod.cdpMouse;
const cdpOk = input_support_mod.cdpOk;
const centerOf = input_support_mod.centerOf;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const loadLogged = input_support_mod.loadLogged;
const logging_page = input_support_mod.logging_page;
const nodeById = input_support_mod.nodeById;
const observeAndAct = input_support_mod.observeAndAct;
const page_url = input_support_mod.page_url;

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
    try testing.expectEqual(@as(i64, 51), y);
    try cdpOk(&engine, press, .{ "mousePressed", x, y });
    try expectJs(&engine, "seen", "mousedown 100 51 100 51 0 1 1 true true false false  true");
    try cdpOk(&engine, press, .{ "mouseReleased", x, y });
    try expectJs(&engine, "seen", "click 100 51 100 51 0 0 1 true true false false mouse true");

    try cdpOk(&engine, "{{\"id\":2,\"method\":\"DOM.focus\",\"params\":{{\"nodeId\":{d}}}}}", .{engine.state.devtools.numberOf(nodeById(&engine, "name"))});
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
    try testing.expect(!dom_runtime_mod.forms.isChecked(engine.dom(), nodeById(&engine, "agree")));
    try expectJs(&engine, "order", "pointerdown,mousedown,focus,pointerup,mouseup");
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

test "the right button asks for a menu, whatever the listeners of the press say" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, logging_page);
    _ = try engine.evalJs(
        \\order = "";
        \\document.addEventListener("contextmenu", function(ev) { order += "(" + [ev.button, ev.buttons, ev instanceof PointerEvent, ev.cancelable, ev.isTrusted, ev.target.id].join("/") + ")"; });
        \\document.addEventListener("mousedown", function(ev) { ev.preventDefault(); });
    );
    const go = try centerOf(&engine, "go");
    const message = "{{\"id\":1,\"method\":\"Input.dispatchMouseEvent\",\"params\":{{\"type\":\"{s}\",\"x\":{d:.2},\"y\":{d:.2},\"button\":\"{s}\",\"clickCount\":1}}}}";
    try cdpOk(&engine, message, .{ "mousePressed", go[0], go[1], "right" });
    try expectJs(&engine, "order", "pointerdown,mousedown(2/2/true/true/true/go)");
    try cdpOk(&engine, message, .{ "mouseReleased", go[0], go[1], "right" });
    _ = try engine.evalJs("order = ''; document.getElementById('go').addEventListener('pointerdown', function(ev) { ev.preventDefault(); })");
    try cdpOk(&engine, message, .{ "mousePressed", go[0], go[1], "right" });
    try expectJs(&engine, "order", "pointerdown(2/2/true/true/true/go)");
    try cdpOk(&engine, message, .{ "mouseReleased", go[0], go[1], "right" });
    _ = try engine.evalJs("order = ''; document.getElementById('go').disabled = true");
    try cdpOk(&engine, message, .{ "mousePressed", go[0], go[1], "right" });
    try cdpOk(&engine, message, .{ "mouseReleased", go[0], go[1], "right" });
    try cdpOk(&engine, message, .{ "mousePressed", go[0], go[1], "middle" });
    const heard = try engine.evalJs("order");
    try testing.expect(std.mem.indexOf(u8, heard.string.bytes, "(") == null);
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
