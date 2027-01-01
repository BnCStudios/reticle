const std = @import("std");
const rt = @import("dom_runtime");

test "form state, checkbox/radio toggling, and GET/POST submissions" {
    const html =
        \\<html><body>
        \\  <form id="f1" method="get" action="/search">
        \\    <input id="q" name="q" value="init"/>
        \\    <input id="cb" type="checkbox" name="opt" value="yes"/>
        \\    <input id="r1" type="radio" name="mode" value="a" checked/>
        \\    <input id="r2" type="radio" name="mode" value="b"/>
        \\    <input id="dis" name="ignored" value="x" disabled/>
        \\    <select id="sel" name="lang">
        \\      <option value="en">English</option>
        \\      <option value="zig">Zig</option>
        \\    </select>
        \\  </form>
        \\  <form id="f2" method="post" action="submit">
        \\    <textarea id="ta" name="msg">hello world</textarea>
        \\  </form>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const q = doc.getElementById("q").?;
    const cb = doc.getElementById("cb").?;
    const r1 = doc.getElementById("r1").?;
    const r2 = doc.getElementById("r2").?;
    const sel = doc.getElementById("sel").?;

    try rt.forms.setValue(&doc, q, "zig browser");
    try std.testing.expect(rt.forms.toggleControl(&doc, cb));
    try std.testing.expect(rt.forms.toggleControl(&doc, r2));
    try std.testing.expect(!rt.forms.isChecked(&doc, r1));
    try std.testing.expect(rt.forms.isChecked(&doc, r2));
    try std.testing.expect(rt.forms.setSelectedIndex(&doc, sel, 1));

    var get_req = try rt.forms.buildSubmission(
        std.testing.allocator,
        &doc,
        doc.getElementById("f1").?,
        null,
        "https://example.com/dir/page.html",
        null,
    );
    defer get_req.deinit(std.testing.allocator);
    try std.testing.expectEqual(rt.forms.FormMethod.GET, get_req.method);
    try std.testing.expectEqualStrings("https://example.com/search?q=zig+browser&opt=yes&mode=b&lang=zig", get_req.url);

    var post_req = try rt.forms.buildSubmission(
        std.testing.allocator,
        &doc,
        doc.getElementById("f2").?,
        null,
        "https://example.com/dir/page.html",
        null,
    );
    defer post_req.deinit(std.testing.allocator);
    try std.testing.expectEqual(rt.forms.FormMethod.POST, post_req.method);
    try std.testing.expectEqualStrings("https://example.com/dir/submit", post_req.url);
    try std.testing.expectEqualStrings("msg=hello+world", post_req.body);
    try std.testing.expectEqualStrings("application/x-www-form-urlencoded", post_req.content_type.?);
}

test "a select includes its own options and those of its groups in tree order" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<select id="s"><optgroup></optgroup>text<optgroup><option>1</option><!-- no --><option>2</option></optgroup>
        \\<optgroup disabled><option>3</option></optgroup><option>4</option><optgroup><option selected>5</option></optgroup></select><select id="e"><optgroup></optgroup></select>
    , .{});
    defer doc.deinit();
    const select = doc.getElementById("s").?;
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(std.testing.allocator);
    var option = rt.forms.nextOption(&doc, select, null);
    while (option) |id| : (option = rt.forms.nextOption(&doc, select, id)) {
        const text = try doc.getTextContent(std.testing.allocator, id);
        defer std.testing.allocator.free(text);
        try seen.print(std.testing.allocator, "{s}{s} ", .{ text, if (rt.forms.isDisabled(&doc, id)) "-" else "" });
    }
    try std.testing.expectEqualStrings("1 2 3- 4 5 ", seen.items);
    try std.testing.expectEqual(4, rt.forms.getSelectedIndex(&doc, select));
    try std.testing.expect(rt.forms.setSelectedIndex(&doc, select, 1));
    try std.testing.expectEqual(1, rt.forms.getSelectedIndex(&doc, select));
    try std.testing.expect(!rt.forms.setSelectedIndex(&doc, select, 5));
    try std.testing.expectEqual(null, rt.forms.getSelectedIndex(&doc, doc.getElementById("e").?));
}

test "a wrapper preserves the selected option and the submitted value" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a, "<form action=/x><select name=q><div><option value=1>A<option value=2 selected>B</div></select></form>", .{});
    defer doc.deinit();
    const form = (try doc.querySelector(a, "form")).?;
    const select = (try doc.querySelector(a, "select")).?;
    const first = rt.forms.nextOption(&doc, select, null).?;
    const second = rt.forms.nextOption(&doc, select, first).?;
    try std.testing.expectEqual(null, rt.forms.nextOption(&doc, select, second));
    try std.testing.expectEqual(select, rt.forms.selectOf(&doc, second));
    try std.testing.expectEqual(1, rt.forms.getSelectedIndex(&doc, select));
    var req = try rt.forms.buildSubmission(a, &doc, form, null, "https://example.com/a", null);
    defer req.deinit(a);
    try std.testing.expectEqualStrings("https://example.com/x?q=2", req.url);
}

test "a select skips copies, nested groups and options owned by other controls" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<form id=f><select id=s name=q multiple><button><selectedcontent id=copy></button>
        \\<div><optgroup><span id=wrap><option selected value=1>A</option></span></optgroup></div>
        \\<datalist><option selected value=no>ignored</option></datalist><option selected value=2>B</option></select></form>
    , .{});
    defer doc.deinit();
    const select = doc.getElementById("s").?;
    const copy = doc.get(doc.getElementById("copy").?).?.first_child;
    try std.testing.expect(copy != rt.none);
    try std.testing.expectEqual(null, rt.forms.selectOf(&doc, copy));
    const wrap = doc.getElementById("wrap").?;
    const first = doc.get(wrap).?.first_child;
    try std.testing.expectEqual(select, rt.forms.selectOf(&doc, first));
    for ([_][]const u8{ "optgroup", "hr", "select" }) |tag| {
        const boundary = try doc.createElement(tag);
        const option = try doc.createElement("option");
        try doc.appendChild(wrap, boundary);
        try doc.appendChild(boundary, option);
        const owner: ?rt.NodeId = if (std.mem.eql(u8, tag, "select")) boundary else null;
        try std.testing.expectEqual(owner, rt.forms.selectOf(&doc, option));
    }
    try doc.appendChild(first, try doc.createElement("option"));
    try doc.appendChild(wrap, try doc.createElementNs(rt.names.svg, "option"));
    try std.testing.expectEqual(first, rt.forms.nextOption(&doc, select, null));
    const second = rt.forms.nextOption(&doc, select, first).?;
    try std.testing.expectEqual(null, rt.forms.nextOption(&doc, select, second));
    try expectSubmitted(&doc, "q=1&q=2");
    try doc.setAttribute(doc.get(wrap).?.parent, "disabled", "");
    try std.testing.expect(rt.forms.isDisabled(&doc, first));
    try expectSubmitted(&doc, "q=2");
}

test "a select with multiple keeps and submits each chosen option that is not disabled" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<form id="f"><select id="s" name="s" multiple><option selected>a  b</option><option value="2">c</option><option selected disabled>d</option></select>
        \\<select name="one"><option selected disabled>none</option><option>e</option></select></form>
    , .{});
    defer doc.deinit();
    const select = doc.getElementById("s").?;
    const first = rt.forms.nextOption(&doc, select, null).?;
    const second = rt.forms.nextOption(&doc, select, first).?;
    rt.forms.chooseOption(&doc, second, true);
    try std.testing.expect(rt.forms.isOptionChosen(&doc, first) and rt.forms.isOptionChosen(&doc, second));
    try expectSubmitted(&doc, "s=a+b&s=2");
    try std.testing.expect(rt.forms.setSelectedIndex(&doc, select, 1));
    try std.testing.expect(!rt.forms.isOptionChosen(&doc, first));
    try expectSubmitted(&doc, "s=2");
    rt.forms.chooseNothing(&doc, select);
    try std.testing.expectEqual(null, rt.forms.getSelectedIndex(&doc, select));
    try expectSubmitted(&doc, "");
}

fn expectSubmitted(doc: *rt.Dom, expected: []const u8) !void {
    var req = try rt.forms.buildSubmission(std.testing.allocator, doc, doc.getElementById("f").?, null, "https://example.com/a", null);
    defer req.deinit(std.testing.allocator);
    const query = std.mem.indexOfScalar(u8, req.url, '?') orelse req.url.len - 1;
    try std.testing.expectEqualStrings(expected, req.url[query + 1 ..]);
}

test "an edited field fires change before blur only when its value differs, and reset restores defaults" {
    const allocator = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(allocator,
        \\<body><form id="f"><input id="t" value="one"><input id="c" type="checkbox" checked>
        \\<input id="r1" type="radio" name="g" checked><input id="r2" type="radio" name="g"></form>
        \\<input id="r3" type="radio" name="g" checked></body>
    , .{});
    defer doc.deinit();
    var dispatcher = rt.EventDispatcher.init(allocator, 16);
    defer dispatcher.deinit();
    const Log = struct {
        buf: [64]u8 = undefined,
        len: usize = 0,
        fn on(ctx: ?*anyopaque, ev: *rt.Event, _: *rt.Dom) void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const part = std.fmt.bufPrint(self.buf[self.len..], "{s} ", .{ev.type_name}) catch return;
            self.len += part.len;
        }
    };
    var log = Log{};
    const t = doc.getElementById("t").?;
    for ([_][]const u8{ "change", "blur" }) |name| _ = try dispatcher.addEventListener(t, name, Log.on, &log, .{});

    try std.testing.expect(doc.focus(t));
    try rt.forms.editValue(&doc, t, "two");
    try rt.forms.editValue(&doc, t, "three");
    _ = try doc.blurWithEvents(&dispatcher);
    try std.testing.expectEqualStrings("change blur ", log.buf[0..log.len]);

    log.len = 0;
    try std.testing.expect(doc.focus(t));
    try rt.forms.editValue(&doc, t, "four");
    try rt.forms.editValue(&doc, t, "three");
    _ = try doc.blurWithEvents(&dispatcher);
    try std.testing.expectEqualStrings("blur ", log.buf[0..log.len]);

    const c = doc.getElementById("c").?;
    const r1 = doc.getElementById("r1").?;
    const r2 = doc.getElementById("r2").?;
    const r3 = doc.getElementById("r3").?;
    const taken_back = rt.forms.Toggle.apply(&doc, r2);
    try std.testing.expect(rt.forms.isChecked(&doc, r2) and !rt.forms.isChecked(&doc, r1));
    taken_back.revert(&doc);
    try std.testing.expect(!rt.forms.isChecked(&doc, r2) and rt.forms.isChecked(&doc, r1));

    _ = rt.forms.Toggle.apply(&doc, r2);
    _ = rt.forms.Toggle.apply(&doc, c);
    _ = rt.forms.toggleControl(&doc, r3);
    try std.testing.expect(rt.forms.isChecked(&doc, r2));
    try rt.forms.editValue(&doc, t, "five");
    rt.forms.resetForm(&doc, doc.getElementById("f").?);
    const value = try rt.forms.getValue(&doc, allocator, t);
    defer allocator.free(value);
    try std.testing.expectEqualStrings("one", value);
    try std.testing.expect(rt.forms.isChecked(&doc, c) and rt.forms.isChecked(&doc, r1));
    try std.testing.expect(!rt.forms.isChecked(&doc, r2) and rt.forms.isChecked(&doc, r3));
}

test "a checkbox or radio button's value is its attribute or on" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body><form id="f" action="/s"><input id="c" type="checkbox" name="c" checked><input id="r" type="RADIO" name="r">
        \\<input id="r2" type="radio" name="r" checked><input id="t" name="t"></form></body></html>
    , .{});
    defer doc.deinit();
    const Case = struct { id: []const u8, value: []const u8 };
    for ([_]Case{ .{ .id = "c", .value = "on" }, .{ .id = "r", .value = "on" }, .{ .id = "t", .value = "" } }) |case| {
        const value = try rt.forms.getValue(&doc, std.testing.allocator, doc.getElementById(case.id).?);
        defer std.testing.allocator.free(value);
        try std.testing.expectEqualStrings(case.value, value);
    }
    try rt.forms.setValue(&doc, doc.getElementById("c").?, "yes");
    try std.testing.expectEqualStrings("yes", doc.getAttribute(doc.getElementById("c").?, "value").?);
    rt.forms.assignChecked(&doc, doc.getElementById("r").?, true);
    try std.testing.expect(!rt.forms.isChecked(&doc, doc.getElementById("r2").?));

    var request = try rt.forms.buildSubmission(std.testing.allocator, &doc, doc.getElementById("f").?, null, "https://example.com/", null);
    defer request.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("https://example.com/s?c=yes&r=on&t=", request.url);
}

test "a new value moves the caret, and the value knows whether the user changed it last" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body><form id="f"><input id="i" value="one"><textarea id="a">one</textarea></form></body></html>
    , .{});
    defer doc.deinit();
    const form = doc.getElementById("f").?;
    for ([_][]const u8{ "i", "a" }) |id| {
        errdefer std.debug.print("field: {s}\n", .{id});
        const field = doc.getElementById(id).?;
        const state = &doc.getMut(field).?.form_state;
        const Step = struct { act: enum { script, user, reset }, value: []const u8 = "", caret: ?u32, edited: bool };
        for ([_]Step{
            .{ .act = .reset, .caret = null, .edited = false },
            .{ .act = .script, .value = "one", .caret = null, .edited = false },
            .{ .act = .reset, .caret = null, .edited = false },
            .{ .act = .script, .value = "two", .caret = 3, .edited = false },
            .{ .act = .script, .value = "one", .caret = 3, .edited = false },
            .{ .act = .user, .value = "on", .caret = null, .edited = true },
            .{ .act = .script, .value = "on", .caret = null, .edited = false },
            .{ .act = .user, .value = "o", .caret = null, .edited = true },
            .{ .act = .reset, .caret = 3, .edited = false },
        }, 0..) |step, i| {
            errdefer std.debug.print("step {d}\n", .{i});
            const selected: rt.text_edit.Selection = .{ .start = 0, .end = 1 };
            state.text.selection = selected;
            switch (step.act) {
                .script => try rt.forms.setValue(&doc, field, step.value),
                .user => try rt.forms.editValue(&doc, field, step.value),
                .reset => rt.forms.resetForm(&doc, form),
            }
            const expected: rt.text_edit.Selection = if (step.caret) |at| .caret(at) else selected;
            try std.testing.expectEqual(expected, state.text.selection);
            try std.testing.expectEqual(step.edited, state.user_edited);
        }
    }
}

test "the form that an element belongs to" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<body><form id=f><p id=p></p><input id=i><img id=g><input id=other form=h><input id=none form=p><input id=missing form=x></form>" ++
        "<form id=h></form><button id=b form=f></button><input id=out>", .{});
    defer doc.deinit();
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "p", null },       .{ "i", "f" }, .{ "g", "f" },    .{ "other", "h" }, .{ "none", null },
        .{ "missing", null }, .{ "b", "f" }, .{ "out", null }, .{ "f", null },
    }) |case| {
        errdefer std.debug.print("element: {s}\n", .{case[0]});
        const wanted = if (case[1]) |id| doc.getElementById(id) else null;
        try std.testing.expectEqual(wanted, rt.forms.formOwner(&doc, doc.getElementById(case[0]).?));
    }
}

test "a disabled fieldset disables what is in it, but not in its first legend" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a,
        \\<fieldset id="a" disabled><p></p><legend><input id="b"><button id="c" disabled></button></legend><legend><input id="d"></legend>
        \\<fieldset id="e"><legend><textarea id="f"></textarea></legend></fieldset><select id="g"><optgroup id="h" disabled><option id="i"></option></optgroup>
        \\<option id="j"></option></select><a id="k" href="x" disabled></a></fieldset><fieldset id="l"><input id="m"></fieldset>
    , .{});
    defer doc.deinit();
    for ([_][2][]const u8{ .{ ":disabled", "acdefghi" }, .{ ":enabled", "bjlm" }, .{ "fieldset:disabled + fieldset > :enabled", "m" } }) |case| {
        const found = try doc.querySelectorAll(a, case[0]);
        defer a.free(found);
        var ids: std.ArrayList(u8) = .empty;
        defer ids.deinit(a);
        for (found) |id| try ids.appendSlice(a, doc.getAttribute(id, "id").?);
        try std.testing.expectEqualStrings(case[1], ids.items);
    }
    try std.testing.expect(!doc.isFocusable(doc.getElementById("d").?) and doc.isFocusable(doc.getElementById("b").?) and doc.isFocusable(doc.getElementById("k").?));
    try std.testing.expect(doc.removeAttribute(doc.getElementById("a").?, "disabled"));
    try std.testing.expect(!rt.forms.isDisabled(&doc, doc.getElementById("d").?));
}
