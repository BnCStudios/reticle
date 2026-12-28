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

const label_page =
    \\<!doctype html><style>label { display: block; height: 30px; background: #eeeeee; }</style><input id=field><div id=box></div><script>
    \\const box = document.getElementById('box'), get = id => document.getElementById(id); let heard = {};
    \\// A click that goes round comes to an end here.
    \\addEventListener('click', e => { const id = e.target.id; heard[id] = (heard[id] || 0) + 1; if (heard[id] > 5) e.preventDefault(); }, true);
    \\const take = () => { const all = Object.keys(heard).sort().map(id => id + heard[id]).join(); heard = {}; return all; };
    \\const show = html => { box.innerHTML = html; heard = {}; return ''; };</script>
;

test "a label does not pass on a click that its control has got" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, label_page);
    // As html/semantics/forms/the-label-element/clicking-noninteractive-labelable-content.html of WPT.
    try expectJs(&engine,
        \\const wrong = []; for (const tag of ['meter', 'output', 'progress']) for (const [before, after, more] of [['', '', ''], ['<div>', '</div>', ''], ['<button id=b type=button></button>', '', 'b1,']]) {
        \\  show('<label id=l>' + before + '<' + tag + ' id=m></' + tag + '>' + after + '</label>'); get('m').click(); const own = take();
        \\  const span = document.createElement('span'); span.id = 's'; get('m').append(span); span.click(); const inner = take();
        \\  if (own !== more + 'm1' || inner !== more + 's1') wrong.push(tag + before + ': ' + own + ' ' + inner);
        \\} wrong.join(' | ')
    , "");
    // On the label itself the click reaches the control once, from script and from the user.
    for ([_][]const u8{ "<label id=l>text <meter id=m></meter></label>", "<label id=l for=m>text</label><output id=m></output>", "<label id=l>text <b><progress id=m></progress></b></label>" }) |markup| {
        const script = try std.fmt.allocPrint(testing.allocator, "show('{s}'); get('field').focus(); get('l').click(); take() + ' ' + document.activeElement.id", .{markup});
        defer testing.allocator.free(script);
        // What cannot have the focus does not take it from another element.
        try expectJs(&engine, script, "l1,m1 field");
        const row = (try engine.elementRectById("l")).?;
        _ = try engine.click(row.x + 3, row.y + 5);
        try expectJs(&engine, "take()", "l1,m1");
    }
}

test "clicks of labels that name each other's controls do not go round" {
    var engine = try initEngine();
    defer engine.deinit();
    try engine.navigateHtml(page_url, label_page);
    const circle = "show('<label id=a for=m1>a <meter id=m2></meter></label><label id=b for=m2>b <meter id=m1></meter></label>')";
    try expectJs(&engine, circle, "");
    for ([_][2][]const u8{ .{ "a", "a1,m11,m21" }, .{ "b", "b1,m11,m21" }, .{ "m1", "m12,m21" }, .{ "m2", "m11,m22" } }) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "get('{s}').click(); take()", .{case[0]});
        defer testing.allocator.free(script);
        try expectJs(&engine, script, case[1]);
        _ = try clickId(&engine, case[0]);
        try expectJs(&engine, "take()", case[1]);
    }
    // Also when a listener clicks the label again. The next click is passed on as ever.
    try expectJs(&engine, "show('<label id=a for=m>a</label><meter id=m></meter>'); get('m').onclick = () => get('a').dispatchEvent(new MouseEvent('click', { bubbles: true })); get('a').click(); take()", "a2,m1");
    try expectJs(&engine, "get('m').onclick = null; get('a').click(); take()", "a1,m1");
    // Without a circle a page can still make a long way.
    const chain = "show(Array.from({ length: N }, (_, i) => `<label id=l${i} for=c${i + 1}><meter id=c${i}></meter></label>`).join('')); ";
    const heard = "Object.keys(take().split(',')).length + ''";
    try expectJs(&engine, "var N = 10; " ++ chain ++ "get('l0').click(); " ++ heard, "10");
    try expectJs(&engine, "N = 5000; " ++ chain ++ "try { get('l0').click(); } catch (e) {} " ++ heard, "33");
    try testing.expectError(error.DispatchDepthExceeded, clickId(&engine, "l0"));
    try expectJs(&engine, "take(); show('<label id=a for=m>a</label><meter id=m></meter>'); get('a').click(); take()", "a1,m1");
}
