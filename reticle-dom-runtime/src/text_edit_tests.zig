const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;
const text_edit = rt.text_edit;
const Selection = text_edit.Selection;

const html = "<html><body><input id=\"f\" value=\"\"><input id=\"g\" value=\"other\"></body></html>";

fn valueOf(doc: *rt.Dom, field: rt.NodeId) ![]u8 {
    return rt.forms.getValue(doc, testing.allocator, field);
}

fn expectValue(doc: *rt.Dom, field: rt.NodeId, expected: []const u8) !void {
    const value = try valueOf(doc, field);
    defer testing.allocator.free(value);
    try testing.expectEqualStrings(expected, value);
}

fn replace(doc: *rt.Dom, field: rt.NodeId, from: u32, to: u32, text: []const u8, kind: text_edit.EditKind) !void {
    const value = try valueOf(doc, field);
    defer testing.allocator.free(value);
    try text_edit.replace(doc, field, value, .between(from, to), text, kind, .none);
}

fn undo(doc: *rt.Dom, field: rt.NodeId, again: bool) !bool {
    const value = try valueOf(doc, field);
    defer testing.allocator.free(value);
    return text_edit.undo(doc, field, value, again, .none);
}

test "edits that follow each other are undone together, and only within the limits" {
    var doc = try rt.Dom.loadHtml(testing.allocator, html, .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    try testing.expect(!text_edit.canUndo(&doc, f) and !try undo(&doc, f, false));

    // Backspace, then other text over what is left, and Delete behind it.
    try replace(&doc, f, 0, 0, "h\u{e9}llo", .single);
    try replace(&doc, f, 4, 5, "", .delete_backward);
    try replace(&doc, f, 3, 4, "", .delete_backward);
    try replace(&doc, f, 3, 3, "\u{1f600}", .typing);
    try replace(&doc, f, 0, 5, "xy", .typing);
    try expectValue(&doc, f, "xy");
    try testing.expect(try undo(&doc, f, false));
    try expectValue(&doc, f, "h\u{e9}llo");
    try testing.expectEqual(Selection.caret(5), doc.get(f).?.form_state.text.selection);
    try testing.expect(try undo(&doc, f, true));
    try expectValue(&doc, f, "xy");
    try testing.expectEqual(Selection.caret(2), doc.get(f).?.form_state.text.selection);

    // A step that a script pulled the ground from under is dropped, and so is everything else.
    _ = try rt.forms.storeValue(&doc, f, "q");
    try testing.expect(!try undo(&doc, f, false));
    try testing.expect(!text_edit.canUndo(&doc, f));

    const History = text_edit.History;
    for (0..History.max_steps + 5) |_| try replace(&doc, f, 0, 0, "a", .single);
    try testing.expectEqual(@as(usize, History.max_steps), doc.get(f).?.form_state.text.history.?.steps.items.len);
    const big = try testing.allocator.alloc(u8, History.max_bytes / 2 + 1);
    defer testing.allocator.free(big);
    @memset(big, 'b');
    for (0..3) |_| try replace(&doc, f, 0, 0, big, .single);
    try testing.expect(doc.get(f).?.form_state.text.history.?.bytes <= History.max_bytes);
    var steps: usize = 0;
    while (try undo(&doc, f, false)) steps += 1;
    try testing.expectEqual(@as(usize, 1), steps);
}

/// Backspace is `<` and Delete is `>` in `keys`.
const Undoing = struct { value: []const u8, caret: u32, keys: []const u8, undone: []const []const u8 };

test "steps end at the same places as in Chrome 158" {
    for ([_]Undoing{
        .{ .value = "", .caret = 0, .keys = "abcdefghij", .undone = &.{""} },
        .{ .value = "", .caret = 0, .keys = "ab\ncd\nef", .undone = &.{ "ab\ncd\ne", "ab\nc", "" } },
        .{ .value = "", .caret = 0, .keys = "a\nb\nc\nd", .undone = &.{ "a\nb\nc", "a\nb", "" } },
        .{ .value = "", .caret = 0, .keys = "\n\n\n\n", .undone = &.{""} },
        .{ .value = "xy", .caret = 1, .keys = "ab\ncd", .undone = &.{"xy"} },
        .{ .value = "abcd", .caret = 1, .keys = "\n1\n<<<", .undone = &.{ "a\nbcd", "a\n1\nbcd", "abcd" } },
        .{ .value = "ab\ncd", .caret = 2, .keys = ">x\n<y", .undone = &.{ "abx\ncd", "ab\ncd" } },
        .{ .value = "a\nb\nc\nd", .caret = 7, .keys = "<<<<<<<", .undone = &.{ "a", "a\nb", "a\nb\nc", "a\nb\nc\nd" } },
        .{ .value = "abc\ndef\nghi", .caret = 11, .keys = "<<<<<<<<<<<", .undone = &.{ "abc\n", "abc\ndef\n", "abc\ndef\nghi" } },
        .{ .value = "ab\n\n\ncd", .caret = 7, .keys = "<<<<<<<", .undone = &.{ "ab\n", "ab\n\n\n", "ab\n\n\ncd" } },
        .{ .value = "a\nb\nc\nd", .caret = 0, .keys = ">>>>>>>", .undone = &.{ "d", "c\nd", "b\nc\nd", "a\nb\nc\nd" } },
        .{ .value = "ab\ncd\n\nef", .caret = 0, .keys = ">>>>>>>>>", .undone = &.{ "ef", "\n\nef", "\ncd\n\nef", "ab\ncd\n\nef" } },
    }) |case| {
        errdefer std.debug.print("{f}, keys {f}\n", .{ std.zig.fmtString(case.value), std.zig.fmtString(case.keys) });
        var doc = try rt.Dom.loadHtml(testing.allocator, "<html><body><textarea id=\"f\"></textarea></body></html>", .{});
        defer doc.deinit();
        const f = doc.getElementById("f").?;
        try rt.forms.setValue(&doc, f, case.value);
        var caret = case.caret;
        for (case.keys) |key| {
            switch (key) {
                '<' => try replace(&doc, f, caret - 1, caret, "", .delete_backward),
                '>' => try replace(&doc, f, caret, caret + 1, "", .delete_forward),
                else => try replace(&doc, f, caret, caret, &.{key}, .typing),
            }
            caret = doc.get(f).?.form_state.text.selection.start;
        }
        for (case.undone) |value| {
            try testing.expect(try undo(&doc, f, false));
            try expectValue(&doc, f, value);
        }
        try testing.expect(!try undo(&doc, f, false));
    }
}

test "events about a selection wait and are fired in the order of a frame" {
    var doc = try rt.Dom.loadHtml(testing.allocator, html, .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    const g = doc.getElementById("g").?;
    try text_edit.selectFromScript(&doc, g, "other", .{ .start = 1, .end = 3 });
    try text_edit.selectFromScript(&doc, g, "other", .{ .start = 1, .end = 99, .backward = true });
    try text_edit.selectFromScript(&doc, g, "other", .{ .start = 1, .end = 5, .backward = true });
    try rt.forms.setValue(&doc, f, "new");
    try text_edit.announce(&doc, f, .input_select, .human);
    try testing.expectEqual(Selection{ .start = 1, .end = 5, .backward = true }, text_edit.selectionIn(&doc, g, "other"));
    // A value that became shorter elsewhere cannot leave the selection outside.
    try testing.expectEqual(Selection{ .start = 1, .end = 2, .backward = true }, text_edit.selectionIn(&doc, g, "ot"));

    const batch: text_edit.Batch = .begin(&doc, null);
    const Expected = struct { rt.NodeId, []const u8 };
    for ([_]Expected{ .{ f, "select" }, .{ g, "selectionchange" }, .{ f, "selectionchange" }, .{ g, "select" }, .{ g, "select" } }) |expected| {
        const next = batch.next().?;
        try testing.expectEqual(expected[0], next.field);
        try testing.expectEqualStrings(expected[1], next.kind.typeName());
    }
    try testing.expectEqual(null, batch.next());
}

test "what changes while a batch is fired waits for the next one" {
    var doc = try rt.Dom.loadHtml(testing.allocator, html, .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    const g = doc.getElementById("g").?;
    for ([_]rt.NodeId{ f, g }) |field| for ([_]text_edit.EventKind{ .script_select, .selection_change }) |kind| try text_edit.announce(&doc, field, kind, .none);

    const changes: text_edit.Batch = .begin(&doc, .selection_change);
    try testing.expectEqual(f, changes.next().?.field);
    // `g` is still to be told of its first change.
    for ([_]rt.NodeId{ g, f, g }) |field| try text_edit.announce(&doc, field, .selection_change, .human);
    const old = changes.next().?;
    try testing.expectEqual(g, old.field);
    try testing.expectEqual(.none, old.origin);
    try testing.expectEqual(null, changes.next());

    const Expected = struct { rt.NodeId, text_edit.EventKind };
    const all: text_edit.Batch = .begin(&doc, null);
    for ([_]Expected{ .{ g, .selection_change }, .{ f, .selection_change }, .{ f, .script_select }, .{ g, .script_select } }) |expected| {
        const next = all.next().?;
        try testing.expectEqual(expected[0], next.field);
        try testing.expectEqual(expected[1], next.kind);
        // It comes before the `select` events that wait, but not in this batch.
        try text_edit.announce(&doc, f, .selection_change, .none);
    }
    try testing.expectEqual(null, all.next());
    try testing.expectEqual(1, doc.text_events.items.len);
}

test "running out of memory in an edit leaves the field usable" {
    var fail_at: usize = 0;
    while (true) : (fail_at += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var doc = try rt.Dom.loadHtml(failing.allocator(), html, .{});
        defer doc.deinit();
        const f = doc.getElementById("f").?;
        try text_edit.replace(&doc, f, "", .{}, "ab", .typing, .none);
        failing.fail_index = failing.alloc_index + fail_at;
        const edited = if (text_edit.replace(&doc, f, "ab", .caret(2), "c", .typing, .none)) true else |err| blk: {
            try testing.expectEqual(error.OutOfMemory, err);
            break :blk false;
        };
        const failed = failing.has_induced_failure;
        failing.fail_index = std.math.maxInt(usize);
        try expectValue(&doc, f, if (edited) "abc" else "ab");
        try replace(&doc, f, 0, 0, "x", .single);
        try testing.expect(try undo(&doc, f, false));
        try expectValue(&doc, f, if (edited) "abc" else "ab");
        if (!failed) break;
    }
    try testing.expect(fail_at > 3);
}

test "an end of a selection inside a surrogate pair counts as after it, as in Chrome 158" {
    for ([_]struct { value: []const u8, range: [2]u32, selected: []const u8, typed: []const u8 }{
        .{ .value = "\u{1f600}ab", .range = .{ 0, 1 }, .selected = "\u{1f600}", .typed = "Xab" },
        .{ .value = "\u{1f600}ab", .range = .{ 1, 1 }, .selected = "", .typed = "\u{1f600}Xab" },
        .{ .value = "\u{1f600}ab", .range = .{ 1, 2 }, .selected = "", .typed = "\u{1f600}Xab" },
        .{ .value = "\u{1f600}ab", .range = .{ 1, 3 }, .selected = "a", .typed = "\u{1f600}Xb" },
        .{ .value = "ab\u{1f600}", .range = .{ 1, 3 }, .selected = "b\u{1f600}", .typed = "aX" },
        .{ .value = "ab\u{1f600}", .range = .{ 3, 4 }, .selected = "", .typed = "ab\u{1f600}X" },
        .{ .value = "a\u{1f600}\u{1f600}b", .range = .{ 2, 3 }, .selected = "", .typed = "a\u{1f600}X\u{1f600}b" },
        .{ .value = "a\u{1f600}\u{1f600}b", .range = .{ 2, 4 }, .selected = "\u{1f600}", .typed = "a\u{1f600}Xb" },
        .{ .value = "a\u{1f600}\u{1f600}b", .range = .{ 1, 4 }, .selected = "\u{1f600}\u{1f600}", .typed = "aXb" },
    }) |case| {
        errdefer std.debug.print("{s} {any}\n", .{ case.value, case.range });
        const range: Selection = .{ .start = case.range[0], .end = case.range[1] };
        try testing.expectEqualStrings(case.selected, range.slice(case.value));
        try testing.expectEqual(case.selected.len == 0, range.whole(case.value).isEmpty());
        var doc = try rt.Dom.loadHtml(testing.allocator, "<html><body><input id=\"f\"></body></html>", .{});
        defer doc.deinit();
        const f = doc.getElementById("f").?;
        try rt.forms.setValue(&doc, f, case.value);
        try replace(&doc, f, range.start, range.end, "X", .typing);
        try expectValue(&doc, f, case.typed);
        try testing.expect(try undo(&doc, f, false));
        try expectValue(&doc, f, case.value);
    }
}

test "emptying a field whose caret is at its start already is no change of the selection" {
    var doc = try rt.Dom.loadHtml(testing.allocator, html, .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    try text_edit.focused(&doc, f);
    const Case = struct { []const u8, u32, []const u8, bool };
    for ([_]Case{ .{ "text", 0, "", false }, .{ "text", 2, "", true }, .{ "text", 0, "new", true }, .{ "", 0, "new", true } }) |case| {
        const value, const caret, const next, const tells = case;
        try rt.forms.setValue(&doc, f, value);
        _ = try text_edit.select(&doc, f, value, .{ .start = caret, .end = caret }, .none);
        doc.text_events.clearRetainingCapacity();
        try rt.forms.setValue(&doc, f, next);
        try testing.expectEqual(tells, doc.text_events.items.len > 0);
    }
}
