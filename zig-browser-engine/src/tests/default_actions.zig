const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const cdpKey = input_support_mod.cdpKey;
const centerOf = input_support_mod.centerOf;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const loadLogged = input_support_mod.loadLogged;
const nodeById = input_support_mod.nodeById;
const page_url = input_support_mod.page_url;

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
    try expectJs(&engine, "take() + document.getElementById('name').value + checked()", "blur:blue reset:f eroldagree+blue");
    _ = try engine.evalJs("veto = ''");
    _ = try clickId(&engine, "reset");
    try expectJs(&engine, "take() + document.getElementById('name').value + checked()", "reset:f oldred");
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

test "removing the focused element or its ancestor tells it of its change and of losing the focus" {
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
        try expectJs(&engine, "take() + blurs + document.activeElement.tagName", "change:name focusout:name 1BODY");
    }
}
