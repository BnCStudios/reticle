//! Focus that a script moves, or that goes to the first invalid field.

const std = @import("std");
const engine_v2 = @import("engine_v2");
const devtools_v2 = @import("devtools_v2");

const BrowserEngine = engine_v2.BrowserEngine;
const testing = std.testing;

/// `take()` returns the focus events since the last call. A `!` marks one that is not trusted.
const page =
    \\<!doctype html><html><body>
    \\<form id="f" action="/next"><input id="a"><input id="r1" required style="display: none"><input id="r2" required><input id="r3" required><button id="go">Go</button></form>
    \\<input id="none" style="display: none"><input id="unseen" style="visibility: hidden"><input id="off" disabled><input id="secret" type="hidden">
    \\<div id="plain">x</div><div id="stop" tabindex="-1">x</div><input id="flat" style="width: 0; height: 0; border: 0; padding: 0">
    \\<script>
    \\  var log = "";
    \\  function el(id) { return document.getElementById(id); }
    \\  function take() { var l = log; log = ""; return l; }
    \\  function note(ev) { log += (ev.isTrusted ? "" : "!") + ev.type + "#" + ev.target.id + " "; }
    \\  ["a", "r1", "r2", "r3", "go", "none", "unseen", "off", "secret", "plain", "stop", "flat"].forEach(function(id) {
    \\    ["change", "focus", "blur", "invalid"].forEach(function(type) { el(id).addEventListener(type, note); });
    \\  });
    \\  ["focusin", "focusout"].forEach(function(type) { document.addEventListener(type, note); });
    \\  function active() { return document.activeElement.id || "body"; }
    \\</script></body></html>
;

fn openPage() !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240 });
    errdefer engine.deinit();
    try engine.navigateHtml("https://form.example/page", page);
    return engine;
}

fn expectJs(engine: *BrowserEngine, expression: []const u8, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs(expression)).string.bytes);
}

fn click(engine: *BrowserEngine, id: []const u8) !void {
    const r = (try engine.elementRectById(id)).?;
    _ = try engine.click(r.x + r.w / 2, r.y + r.h / 2);
}

test "script focus and blur fire the events that a user's focus does" {
    var engine = try openPage();
    defer engine.deinit();
    try expectJs(&engine, "el('a').focus(); take()", "focus#a focusin#a ");
    try expectJs(&engine, "el('a').focus(); take()", "");
    try engine.typeText("x");
    try expectJs(&engine, "el('r2').focus(); take()", "change#a blur#a focusout#a focus#r2 focusin#r2 ");
    // Only the element that has the focus can lose it.
    try expectJs(&engine, "el('a').blur(); take() + active()", "r2");
    try expectJs(&engine, "el('r2').blur(); take()", "blur#r2 focusout#r2 ");
    try testing.expect(engine.dom().activeElement() == null);

    // A person's click gives the same events in the same order.
    _ = try engine.evalJs("el('a').focus(); take()");
    try click(&engine, "r3");
    try expectJs(&engine, "take()", "blur#a focusout#a focus#r3 focusin#r3 ");
    try expectJs(&engine, "el('a').focus(); el('r3').focus(); take()", "blur#r3 focusout#r3 focus#a focusin#a blur#a focusout#a focus#r3 focusin#r3 ");
    // Typing goes where the script put the focus.
    try engine.typeText("yz");
    try expectJs(&engine, "el('r3').value", "yz");
}

test "script focus ignores what cannot take focus" {
    var engine = try openPage();
    defer engine.deinit();
    _ = try engine.evalJs("el('a').focus(); take()");
    try expectJs(&engine, "['none', 'unseen', 'off', 'secret', 'plain'].forEach(function(id) { el(id).focus(); }); take() + active()", "a");
    try expectJs(&engine, "document.createElement('input').focus(); take() + active()", "a");
    // What the script just changed counts.
    try expectJs(&engine, "el('r2').setAttribute('style', 'display: none'); el('r2').focus(); take() + active()", "a");
    try expectJs(&engine, "el('none').setAttribute('style', ''); el('none').focus(); take()", "blur#a focusout#a focus#none focusin#none ");
    try expectJs(&engine, "el('stop').focus(); el('flat').focus(); take() + active()", "blur#none focusout#none focus#stop focusin#stop blur#stop focusout#stop focus#flat focusin#flat flat");
}

test "a listener that moves the focus ends the move it was told about" {
    var engine = try openPage();
    defer engine.deinit();
    // Nothing has the focus while the old element is told.
    _ = try engine.evalJs("el('a').addEventListener('blur', function() { log += '(' + active() + ') '; }); el('a').focus(); el('r2').focus();");
    try expectJs(&engine, "take()", "focus#a focusin#a blur#a (body) focusout#a focus#r2 focusin#r2 ");
    _ = try engine.evalJs("var to = 'flat'; el('r2').addEventListener('blur', function() { if (to) el(to).focus(); })");
    try expectJs(&engine, "el('a').focus(); take() + active()", "blur#r2 focus#flat focusin#flat focusout#r2 flat");
    _ = try engine.evalJs("to = ''; el('r3').addEventListener('focus', function() { el('r3').blur(); }); el('stop').addEventListener('focus', function() { el('r2').focus(); }); take()");
    try expectJs(&engine, "el('r3').focus(); take() + active()", "blur#flat focusout#flat focus#r3 blur#r3 focusout#r3 body");
    try expectJs(&engine, "el('stop').focus(); take() + active()", "focus#stop blur#stop focusout#stop focus#r2 focusin#r2 r2");
    // What cannot take the focus any more when its turn comes does not get it.
    _ = try engine.evalJs("el('r2').addEventListener('blur', function() { el('go').setAttribute('disabled', ''); })");
    try expectJs(&engine, "el('go').focus(); take() + active()", "blur#r2 focusout#r2 body");
}

test "listeners that keep moving the focus come to an end" {
    var engine = try openPage();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var calls = 0;
        \\el("a").addEventListener("focus", function() { calls++; el("r2").focus(); });
        \\el("r2").addEventListener("focus", function() { calls++; el("a").focus(); });
        \\el("a").focus();
    );
    try testing.expectEqual(@as(f64, 8), (try engine.evalJs("calls")).number);
    // The bound is for nested calls only.
    try expectJs(&engine, "el('r3').focus(); active()", "r3");
    try expectJs(&engine, "take(); el('r3').blur(); take()", "blur#r3 focusout#r3 ");
}

test "an engine failure in a listener of script focus is not hidden" {
    var engine = try openPage();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\el("r2").addEventListener("focus", function() { (function deep() { return deep() + 1; })(); });
        \\el("go").setAttribute("type", "button");
        \\el("go").addEventListener("click", function() { try { el("r2").focus(); } catch (e) {} });
        \\el("a").addEventListener("blur", function() { (function deep() { return deep() + 1; })(); });
        \\el("stop").addEventListener("click", function() { el("a").focus(); try { el("a").blur(); } catch (e) {} });
    );
    try testing.expectError(error.CallDepthExceeded, click(&engine, "go"));
    try testing.expectError(error.CallDepthExceeded, click(&engine, "stop"));
}

test "a submit that validation blocks focuses the first invalid field that can take focus" {
    var engine = try openPage();
    defer engine.deinit();
    const invalid = "invalid#r1 invalid#r2 invalid#r3 ";
    try click(&engine, "go");
    try expectJs(&engine, "take()", "focus#go focusin#go " ++ invalid ++ "blur#go focusout#go focus#r2 focusin#r2 ");
    try testing.expect(engine.state.last_submission == null);
    // Typing continues in the field.
    try engine.typeText("x");
    try expectJs(&engine, "el('r2').value", "x");

    _ = try engine.evalJs("el('r2').value = ''; el('a').focus(); take()");
    try expectJs(&engine, "el('f').requestSubmit(); take()", invalid ++ "blur#a focusout#a focus#r2 focusin#r2 ");

    // A listener that cancels `invalid` shows the problem itself.
    _ = try engine.evalJs("var cancel = 'r2'; ['r2', 'r3'].forEach(function(id) { el(id).addEventListener('invalid', function(e) { if (cancel.includes(id)) e.preventDefault(); }); }); el('a').focus(); take()");
    try expectJs(&engine, "el('f').requestSubmit(); take()", invalid ++ "blur#a focusout#a focus#r3 focusin#r3 ");
    _ = try engine.evalJs("cancel = 'r2 r3'; el('a').focus(); take()");
    try expectJs(&engine, "el('f').requestSubmit(); take() + active()", invalid ++ "a");
    try testing.expect(engine.state.last_submission == null);
}

test "reportValidity focuses an invalid field and checkValidity does not" {
    var engine = try openPage();
    defer engine.deinit();
    const invalid = "invalid#r1 invalid#r2 invalid#r3 ";
    _ = try engine.evalJs("el('a').focus(); take()");
    try expectJs(&engine, "el('f').checkValidity() + ' ' + take() + active()", "false " ++ invalid ++ "a");
    try expectJs(&engine, "el('r3').checkValidity() + ' ' + take() + active()", "false invalid#r3 a");
    try expectJs(&engine, "el('r3').reportValidity() + ' ' + take()", "false invalid#r3 blur#a focusout#a focus#r3 focusin#r3 ");
    try expectJs(&engine, "el('f').reportValidity() + ' ' + take()", "false " ++ invalid ++ "blur#r3 focusout#r3 focus#r2 focusin#r2 ");
    _ = try engine.evalJs("el('a').focus(); el('r3').addEventListener('invalid', function(e) { e.preventDefault(); }); take()");
    try expectJs(&engine, "el('r3').reportValidity() + ' ' + take() + active()", "false invalid#r3 a");
    try expectJs(&engine, "el('a').reportValidity() + ' ' + take() + active()", "true a");
}

/// How the focus gets from `a` to `r2`.
const Way = enum { script, node, tab, click, submit, report };

fn moveToR2(engine: *BrowserEngine, way: Way) !void {
    switch (way) {
        .script => _ = try engine.evalJs("el('r2').focus()"),
        .node => _ = try engine.focusNode(engine.dom().getElementById("r2").?),
        .tab => _ = try engine.dispatchKeyInput(devtools_v2.input.keyDownFor("Tab").?, .human),
        .click => try click(engine, "r2"),
        .submit => _ = try engine.evalJs("el('f').requestSubmit()"),
        .report => _ = try engine.evalJs("el('r2').reportValidity()"),
    }
}

test "an element that a listener hides does not get the focus" {
    const hide = [_][]const u8{
        "el('r2').setAttribute('style', 'display: none')",
        "el('r2').setAttribute('style', 'visibility: hidden')",
        "el('f').setAttribute('style', 'display: none')",
        "el('sheet').textContent = '#r2 { display: none }'",
    };
    for (std.enums.values(Way)) |way| for (hide) |code| for ([_][]const u8{ "change", "blur", "focusout" }) |event| {
        errdefer std.debug.print("{t}, {s} on {s}\n", .{ way, code, event });
        var engine = try openPage();
        defer engine.deinit();
        var buf: [512]u8 = undefined;
        _ = try engine.evalJs(try std.fmt.bufPrint(&buf,
            \\var sheet = document.createElement("style"); sheet.id = "sheet"; document.body.appendChild(sheet);
            \\el("a").addEventListener("{s}", function() {{ {s}; }}); el("a").focus();
        , .{ event, code }));
        try engine.typeText("x");
        _ = try engine.evalJs("take()");
        try moveToR2(&engine, way);
        const invalid = switch (way) {
            .submit => "invalid#r1 invalid#r2 invalid#r3 ",
            .report => "invalid#r2 ",
            else => "",
        };
        try testing.expectEqualStrings(invalid, (try engine.evalJs("var all = take(); all.slice(0, all.indexOf('change'))")).string.bytes);
        try expectJs(&engine, "all.slice(all.indexOf('change')) + active()", "change#a blur#a focusout#a body");
        try testing.expect(engine.dom().activeElement() == null);
    };
}

test "a press or a label does not focus what is hidden" {
    var engine = try openPage();
    defer engine.deinit();
    _ = try engine.evalJs(
        \\document.body.insertAdjacentHTML("beforeend", "<div id='box' tabindex='0'><button id='inner'>In</button></div><label id='lab' for='check'>Label</label><input id='check' type='checkbox' style='display: none'>");
        \\el("inner").addEventListener("mousedown", function() { el("inner").setAttribute("style", "display: none"); });
        \\el("a").focus(); take();
    );
    // The press goes on to the nearest element that can still take the focus.
    try click(&engine, "inner");
    try expectJs(&engine, "active()", "box");
    try click(&engine, "lab");
    try expectJs(&engine, "el('check').checked + ' ' + active()", "true body");
}
