const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;

fn expectValue(doc: *const rt.Dom, id: rt.NodeId, expected: []const u8) !void {
    const got = try rt.forms.getValue(doc, testing.allocator, id);
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(expected, got);
}

test "each type of input takes only its own kind of value from a script" {
    const cases = [_]struct { type: []const u8, given: []const u8, value: []const u8 }{
        .{ .type = "text", .given = " a\nb\r\n", .value = " ab" },
        .{ .type = "email", .given = " a\n@b ", .value = "a@b" },
        .{ .type = "url", .given = " x ", .value = "x" },
        .{ .type = "search", .given = " x ", .value = " x " },
        .{ .type = "number", .given = "1e2", .value = "1e2" },
        .{ .type = "number", .given = "-.5", .value = "-.5" },
        .{ .type = "number", .given = "007", .value = "007" },
        .{ .type = "number", .given = " 12 ", .value = "" },
        .{ .type = "number", .given = "5.", .value = "" },
        .{ .type = "number", .given = "+5", .value = "" },
        .{ .type = "number", .given = "1e", .value = "" },
        .{ .type = "number", .given = "1e999", .value = "" },
        .{ .type = "number", .given = "Infinity", .value = "" },
        .{ .type = "number", .given = "1_0", .value = "" },
        .{ .type = "date", .given = "2020-02-29", .value = "2020-02-29" },
        .{ .type = "date", .given = "2019-02-29", .value = "" },
        .{ .type = "date", .given = "2020-1-1", .value = "" },
        .{ .type = "date", .given = "275760-09-14", .value = "" },
        .{ .type = "month", .given = "2020-12", .value = "2020-12" },
        .{ .type = "month", .given = "2020-13", .value = "" },
        .{ .type = "week", .given = "2020-W53", .value = "2020-W53" },
        .{ .type = "week", .given = "2021-W53", .value = "" },
        .{ .type = "week", .given = "0000-W01", .value = "" },
        .{ .type = "time", .given = "10:20:30.5", .value = "10:20:30.5" },
        .{ .type = "time", .given = "24:00", .value = "" },
        .{ .type = "time", .given = "10:20:30.", .value = "" },
        .{ .type = "datetime-local", .given = "2020-01-01 10:20:00", .value = "2020-01-01T10:20" },
        .{ .type = "datetime-local", .given = "2020-01-01T10:20:05.5", .value = "2020-01-01T10:20:05.500" },
        .{ .type = "datetime-local", .given = "2020-01-01", .value = "" },
        .{ .type = "color", .given = "#ABCDEF", .value = "#abcdef" },
        .{ .type = "color", .given = "red", .value = "#ff0000" },
        .{ .type = "color", .given = "7", .value = "#000000" },
        .{ .type = "range", .given = "33.7", .value = "34" },
        .{ .type = "range", .given = "1e2", .value = "100" },
        .{ .type = "range", .given = "x", .value = "50" },
        .{ .type = "file", .given = "/etc/passwd", .value = "" },
        .{ .type = "hidden", .given = "a\nb", .value = "a\nb" },
        .{ .type = "no such type", .given = "a\nb", .value = "ab" },
    };
    var doc = try rt.Dom.loadHtml(testing.allocator, "<input id='f'>", .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    for (cases) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case.type, case.given });
        try doc.setAttribute(f, "type", case.type);
        try rt.forms.setValue(&doc, f, case.given);
        try expectValue(&doc, f, case.value);
    }
}

test "a control shows its attribute only as far as its type allows it" {
    var doc = try rt.Dom.loadHtml(testing.allocator,
        \\<input id="n" type="number" value="abc"><input id="r" type="range" min="10" max="20" value="200">
        \\<input id="c" type="color"><input id="s" type="submit" value="Go"><button id="b" value="v"></button>
    , .{});
    defer doc.deinit();
    try expectValue(&doc, doc.getElementById("n").?, "");
    try expectValue(&doc, doc.getElementById("r").?, "20");
    try expectValue(&doc, doc.getElementById("c").?, "#000000");
    const s = doc.getElementById("s").?;
    try rt.forms.setValue(&doc, s, "Send");
    try testing.expectEqualStrings("Send", doc.getAttribute(s, "value").?);
    const b = doc.getElementById("b").?;
    try rt.forms.setValue(&doc, b, "w");
    try testing.expectEqualStrings("w", doc.getAttribute(b, "value").?);
}

test "a new type cleans the value and keeps it where that type does" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<input id='f' value='first'>", .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    const steps = [_]struct { type: []const u8, set: ?[]const u8 = null, value: []const u8, attribute: []const u8 = "first", caret: u32 }{
        .{ .type = "text", .set = "7a", .value = "7a", .caret = 2 },
        .{ .type = "number", .value = "", .caret = 0 },
        .{ .type = "text", .value = "", .caret = 0 },
        .{ .type = "text", .set = " 7 ", .value = " 7 ", .caret = 3 },
        .{ .type = "search", .value = " 7 ", .caret = 3 },
        .{ .type = "url", .value = "7", .caret = 1 },
        .{ .type = "number", .value = "7", .caret = 1 },
        // A type that has no selection for scripts loses it.
        .{ .type = "password", .value = "7", .caret = 0 },
        .{ .type = "hidden", .value = "7", .attribute = "7", .caret = 0 },
        .{ .type = "text", .value = "7", .attribute = "7", .caret = 0 },
    };
    for (steps, 0..) |step, i| {
        errdefer std.debug.print("step {d}\n", .{i});
        try doc.setAttribute(f, "type", step.type);
        if (step.set) |text| try rt.forms.setValue(&doc, f, text);
        try expectValue(&doc, f, step.value);
        try testing.expectEqualStrings(step.attribute, doc.getAttribute(f, "value").?);
        try testing.expectEqual(step.caret, doc.get(f).?.form_state.text.selection.start);
    }
    try rt.forms.setValue(&doc, f, "q\nr");
    try testing.expect(doc.removeAttribute(f, "type"));
    try expectValue(&doc, f, "qr");
}

test "what is typed into a number field is its value once it is a number" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<input id='f' type='number'>", .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    for ([_][2][]const u8{ .{ "5.", "5" }, .{ "+.5", ".5" }, .{ "1.e5", "1.e5" }, .{ "-", "" }, .{ "5-", "" }, .{ ".", "" }, .{ "1e", "" } }) |case| {
        try rt.forms.editValue(&doc, f, case[0]);
        try expectValue(&doc, f, case[1]);
        const text = try rt.forms.getText(&doc, testing.allocator, f);
        defer testing.allocator.free(text);
        try testing.expectEqualStrings(case[0], text);
    }
}

test "a script chooses an option by its value" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<form id='g' action='/x'><select id='s' name='s'><option value='a'>A<option>B</select></form>", .{});
    defer doc.deinit();
    const s = doc.getElementById("s").?;
    try expectValue(&doc, s, "a");
    try rt.forms.setValue(&doc, s, "B");
    try expectValue(&doc, s, "B");
    try rt.forms.setValue(&doc, s, "no such");
    try expectValue(&doc, s, "");
    var request = try rt.forms.buildSubmission(testing.allocator, &doc, doc.getElementById("g").?, null, "https://example.com/", null);
    defer request.deinit(testing.allocator);
    try testing.expectEqualStrings("https://example.com/x", request.url);
}

test "a value that came from the attribute stays as a type left it, until the attribute changes" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<input id='f' value='abc'>", .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    try doc.setAttribute(f, "type", "color");
    try expectValue(&doc, f, "#000000");
    try doc.setAttribute(f, "type", "text");
    try expectValue(&doc, f, "#000000");
    try testing.expectEqualStrings("abc", doc.getAttribute(f, "value").?);
    try doc.setAttribute(f, "value", "zz");
    try expectValue(&doc, f, "zz");
    try doc.setAttribute(f, "type", "number");
    try rt.forms.setValue(&doc, f, "7");
    try doc.setAttribute(f, "value", "8");
    try expectValue(&doc, f, "7");
}

test "a type left an old default, which any change of the attribute ends, also to nothing" {
    for ([_]?[]const u8{ "", null }) |to| for ([_][]const u8{ "", "abc" }) |from| {
        var doc = try rt.Dom.loadHtml(testing.allocator, "<input id='f' type='range'>", .{});
        defer doc.deinit();
        const f = doc.getElementById("f").?;
        try doc.setAttribute(f, "value", from);
        try doc.setAttribute(f, "type", "text");
        try expectValue(&doc, f, "50");
        if (to) |value| try doc.setAttribute(f, "value", value) else _ = doc.removeAttribute(f, "value");
        try expectValue(&doc, f, "");
    };
}

test "a slider moves into new limits and stays there" {
    const Change = struct { []const u8, ?[]const u8, []const u8 };
    const cases = [_]struct { html: []const u8, assigned: ?[]const u8 = null, changes: []const Change }{
        .{ .html = "", .assigned = "50", .changes = &.{ .{ "max", "40", "40" }, .{ "max", "100", "40" } } },
        .{ .html = "", .assigned = "50", .changes = &.{ .{ "min", "60", "60" }, .{ "min", "0", "60" } } },
        .{ .html = "", .assigned = "50", .changes = &.{ .{ "step", "20", "60" }, .{ "step", "1", "60" } } },
        .{ .html = "", .assigned = "33", .changes = &.{ .{ "step", "10", "30" }, .{ "min", "5", "35" } } },
        .{ .html = "", .assigned = "50", .changes = &.{ .{ "value", "20", "50" }, .{ "max", "30", "30" } } },
        .{ .html = "value=50", .changes = &.{ .{ "max", "40", "40" }, .{ "max", "100", "40" }, .{ "min", "70", "70" }, .{ "min", null, "70" } } },
        .{ .html = "", .changes = &.{ .{ "max", "200", "50" }, .{ "min", "100", "100" }, .{ "max", "400", "100" } } },
        .{ .html = "", .changes = &.{ .{ "max", "40", "40" }, .{ "value", "7", "7" }, .{ "value", "90", "40" } } },
        .{ .html = "value=150", .changes = &.{.{ "max", "200", "100" }} },
        .{ .html = "value=150 max=200", .changes = &.{.{ "title", "x", "150" }} },
    };
    for (cases, 0..) |case, i| {
        const html = try std.fmt.allocPrint(testing.allocator, "<form id=m><input id=f type=range {s}></form>", .{case.html});
        defer testing.allocator.free(html);
        var doc = try rt.Dom.loadHtml(testing.allocator, html, .{});
        defer doc.deinit();
        const f = doc.getElementById("f").?;
        if (case.assigned) |value| try rt.forms.setValue(&doc, f, value);
        for (case.changes) |change| {
            errdefer std.debug.print("case {d}: {s}={?s}\n", .{ i, change[0], change[1] });
            if (change[1]) |value| try doc.setAttribute(f, change[0], value) else _ = doc.removeAttribute(f, change[0]);
            try expectValue(&doc, f, change[2]);
        }
    }
    var doc = try rt.Dom.loadHtml(testing.allocator, "<form id=m><input id=f type=range value=50><input id=n type=number value=50></form>", .{});
    defer doc.deinit();
    const f = doc.getElementById("f").?;
    try doc.setAttribute(f, "max", "40");
    try doc.setAttribute(f, "max", "100");
    rt.forms.resetForm(&doc, doc.getElementById("m").?);
    try expectValue(&doc, f, "50");
    const n = doc.getElementById("n").?;
    try doc.setAttribute(n, "max", "40");
    try expectValue(&doc, n, "50");
}
