const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const input_support_mod = @import("input_support.zig");

const testing = std.testing;
const clickId = input_support_mod.clickId;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const loadLogged = input_support_mod.loadLogged;
const logging_page = input_support_mod.logging_page;
const nodeById = input_support_mod.nodeById;
const page_url = input_support_mod.page_url;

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
    const used: f64 = @floatFromInt(heap.object_count -| before);
    const value = try dom_runtime_mod.forms.getValue(engine.dom(), testing.allocator, nodeById(&engine, "field"));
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
    const objects_per_key = @as(f64, @floatFromInt(heap.object_count -| objects)) / keys;
    const bytes_per_key = @as(f64, @floatFromInt(heap.string_bytes -| bytes)) / keys;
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
        .{ "box.textContent = '\u{e9}'.repeat(40); box.textContent += '\u{1F600}'; box.textContent.length + ' ' + box.textContent[40].charCodeAt(0)", "42 55357" },
        .{ "box.textContent += 'x'; box.textContent.slice(-3)", "\u{1F600}x" },
        .{ "box.textContent = '\\ud83d'; box.textContent.charCodeAt(0)", "55357" },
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
    try testing.expect(dom_runtime_mod.forms.isChecked(engine.dom(), nodeById(&engine, "c")));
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
