const std = @import("std");
const input_support_mod = @import("input_support.zig");

const testing = std.testing;
const Way = input_support_mod.Way;
const cdpKey = input_support_mod.cdpKey;
const cdpOk = input_support_mod.cdpOk;
const clickId = input_support_mod.clickId;
const editing_page = input_support_mod.editing_page;
const expectJs = input_support_mod.expectJs;
const initEngine = input_support_mod.initEngine;
const nodeById = input_support_mod.nodeById;
const page_url = input_support_mod.page_url;
const pressAs = input_support_mod.pressAs;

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
    try cdpKey(&engine, "d", "", 2);
    try cdpKey(&engine, "Enter", "", 2);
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
        .{ .steps = &.{"el('f').setAttribute('value', 'def')"}, .value = "ddef" },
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
                .press => |key| for ([_][]const u8{ "End", key }) |name| try pressAs(&engine, .human, "f", name),
                .type => |text| {
                    try pressAs(&engine, .human, "f", "End");
                    try engine.typeText(text);
                },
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
