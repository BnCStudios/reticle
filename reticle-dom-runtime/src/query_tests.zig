const std = @import("std");
const rt = @import("dom_runtime");

test "Selector & traversal ergonomics: matches, closest, scoped querySelectorIn/AllIn, quoted commas" {
    const html =
        \\<html><body>
        \\  <section id="s1" class="card featured" data-tags="a,b">
        \\    <ul class="items">
        \\      <li id="l1" class="row">One</li>
        \\      <li id="l2" class="row active">Two</li>
        \\      <li id="l3" class="row">Three</li>
        \\    </ul>
        \\  </section>
        \\  <section id="s2" class="card">
        \\    <ul class="items">
        \\      <li id="l4" class="row">Four</li>
        \\    </ul>
        \\  </section>
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const s1 = doc.getElementById("s1").?;
    const s2 = doc.getElementById("s2").?;
    const l1 = doc.getElementById("l1").?;
    const l2 = doc.getElementById("l2").?;
    const l3 = doc.getElementById("l3").?;
    const l4 = doc.getElementById("l4").?;

    // matches() with compound, attribute with quoted comma, :not(), :nth-child()
    try std.testing.expect(try doc.matches(std.testing.allocator, s1, "section.card[data-tags=\"a,b\"]"));
    try std.testing.expect(!(try doc.matches(std.testing.allocator, s2, "section.card[data-tags=\"a,b\"]")));
    try std.testing.expect(try doc.matches(std.testing.allocator, l2, "ul.items > li.row.active:nth-child(2)"));
    try std.testing.expect(try doc.matches(std.testing.allocator, l1, "li:first-child:not(.active)"));
    try std.testing.expect(try doc.matches(std.testing.allocator, l3, "li:last-child"));

    // closest() walks self -> ancestors
    try std.testing.expectEqual(@as(?rt.NodeId, l2), try doc.closest(std.testing.allocator, l2, "li.active"));
    try std.testing.expectEqual(@as(?rt.NodeId, s1), try doc.closest(std.testing.allocator, l2, "section.featured"));
    try std.testing.expectEqual(@as(?rt.NodeId, null), try doc.closest(std.testing.allocator, l4, "section.featured"));

    // Scoped querySelectorIn / querySelectorAllIn on Element
    const s1_rows = try doc.querySelectorAllIn(std.testing.allocator, s1, "li.row");
    defer std.testing.allocator.free(s1_rows);
    try std.testing.expectEqual(@as(usize, 3), s1_rows.len);
    try std.testing.expectEqual(l1, s1_rows[0]);
    try std.testing.expectEqual(@as(?rt.NodeId, l4), try doc.querySelectorIn(std.testing.allocator, s2, "li.row"));

    // Scoped querySelectorAllIn on DocumentFragment
    const frag = try doc.createDocumentFragment();
    const fp = try doc.createElement("p");
    try doc.setAttribute(fp, "class", "note");
    const fspan = try doc.createElement("span");
    try doc.setAttribute(fspan, "class", "hi");
    try doc.appendChild(fp, fspan);
    try doc.appendChild(frag, fp);

    const frag_hits = try doc.querySelectorAllIn(std.testing.allocator, frag, "p.note > span.hi");
    defer std.testing.allocator.free(frag_hits);
    try std.testing.expectEqual(@as(usize, 1), frag_hits.len);
    try std.testing.expectEqual(fspan, frag_hits[0]);

    // Invalid selector syntax fails closed
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, ""));
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, "div, "));
    // What is open at the end is closed there.
    try std.testing.expect(!try doc.matches(std.testing.allocator, l1, "div[data-x=\"unterminated]"));
    try std.testing.expect(!try doc.matches(std.testing.allocator, l1, "div:not(.a"));
}

test "matches and closest look at the same elements whether or not siblings matter" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator,
        \\<html><body class="top"><div id="a" class="x"><i></i><div id="b"><p id="c" class="y z" data-k="a+b">t</p><p id="d"></p></div></div></body></html>
    , .{});
    defer doc.deinit();
    const a = doc.getElementById("a").?;
    const b = doc.getElementById("b").?;
    const c = doc.getElementById("c").?;
    const d = doc.getElementById("d").?;
    const Case = struct { rt.NodeId, []const u8, ?rt.NodeId };
    for ([_]Case{
        .{ c, "p", c },                   .{ c, ".x p.y", c },          .{ c, ".x > p", null },        .{ c, "#b > p", c },
        .{ c, "div", b },                 .{ c, "div.x", a },           .{ c, "body > div", a },       .{ c, "body.top", doc.body_id },
        .{ c, "html body", doc.body_id }, .{ c, "ul, #a", a },          .{ c, "[data-k='a+b']", c },   .{ d, "p + p", d },
        .{ c, "i + div", b },             .{ c, "p:first-child", c },   .{ d, "p:first-child", null }, .{ c, ":scope", c },
        .{ c, ":scope > p", null },       .{ c, ":root", doc.html_id }, .{ c, "table", null },         .{ d, "div:not(.x)", b },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[1]});
        const found = try doc.closest(std.testing.allocator, case[0], case[1]);
        try std.testing.expectEqual(case[2], found);
        try std.testing.expectEqual(found != null and found.? == case[0], try doc.matches(std.testing.allocator, case[0], case[1]));
    }
    try std.testing.expectError(error.InvalidSelector, doc.closest(std.testing.allocator, c, "p >"));
    const detached = try doc.createElement("i");
    try std.testing.expect(try doc.matches(std.testing.allocator, detached, "i"));
    try std.testing.expect(try doc.matches(std.testing.allocator, detached, "i:first-child"));
}

test ":scope is the element whose tree is searched" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<html><body><div id=a><p id=b><b id=c></b></p></div><p></p></body></html>", .{});
    defer doc.deinit();
    const a = doc.getElementById("a").?;
    try std.testing.expectEqual(doc.getElementById("b"), try doc.querySelectorIn(std.testing.allocator, a, ":scope > p"));
    try std.testing.expectEqual(null, try doc.querySelectorIn(std.testing.allocator, a, ":scope > b"));
    try std.testing.expectEqual(doc.body_id, try doc.querySelector(std.testing.allocator, ":scope > body"));
}

test "a search finds the same whether it describes the whole tree or only ancestors" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a,
        \\<html><body class="top"><div id="a" class="x y"><i></i><div id="b" data-k="1"><p id="c" class="y z">t<b id="d" class="x"></b></p><p id="e"></p></div>
        \\<input id="f" checked><input id="g" disabled></div><p id="h" class="x"><b id="i"></b></p><b id="j"></b></body></html>
    , .{});
    defer doc.deinit();
    const Case = struct { []const u8, []const u8, []const u8 };
    // Where, for what, and the ids of all that is found.
    for ([_]Case{
        .{ "", "p", "ceh" },        .{ "", ".x b", "di" },               .{ "", ".x > b", "i" },                  .{ "", "#b p, b", "cdeij" },
        .{ "", "[data-k] b", "d" }, .{ "", "[data-k='1'] > .y.z", "c" }, .{ "", ".top .x.y .x", "d" },            .{ "", ":checked, :disabled", "fg" },
        .{ "a", "p", "ce" },        .{ "a", ".top p", "ce" },            .{ "a", "#a > div", "b" },               .{ "a", ":scope > div", "b" },
        .{ "b", ".x", "d" },        .{ "b", ":not(.x)", "ce" },          .{ "b", ":is(#a, #h) b", "d" },          .{ "b", ":scope", "" },
        .{ "c", "p", "" },          .{ "c", "p > b", "d" },              .{ "d", "b", "" },                       .{ "h", ":root b", "i" },
        .{ "", "table", "" },       .{ "", "p:first-child", "c" },       .{ "", ":not(p + p)[id]", "abcdfghij" }, .{ "a", "i + div", "b" },
        .{ "b", "p + p", "e" },     .{ "a", "p ~ p", "e" },              .{ "h", "b:only-child", "i" },           .{ "a", "div:has(> p)", "b" },
    }) |case| {
        const where, const selector, const want = case;
        errdefer std.debug.print("'{s}' in '{s}'\n", .{ selector, where });
        const scope = if (where.len == 0) doc.root else doc.getElementById(where).?;
        // Siblings in a list make the whole of it look at the whole tree.
        const whole = try std.mem.concat(a, u8, &.{ selector, ", none + none" });
        defer a.free(whole);
        for ([_][]const u8{ selector, whole }) |text| {
            const found = try doc.querySelectorAllIn(a, scope, text);
            defer a.free(found);
            var ids: std.ArrayList(u8) = .empty;
            defer ids.deinit(a);
            for (found) |id| try ids.appendSlice(a, doc.getAttribute(id, "id") orelse "?");
            try std.testing.expectEqualStrings(want, ids.items);
            try std.testing.expectEqual(if (found.len > 0) found[0] else null, try doc.querySelectorIn(a, scope, text));
        }
    }
    // Outside of the document too, and with what is out of its tree left out.
    const c = doc.getElementById("c").?;
    const d = doc.getElementById("d").?;
    _ = try doc.removeChild(doc.getElementById("b").?, c);
    for ([_][]const u8{ "b", "p > b", "p > b:last-child" }) |selector| {
        try std.testing.expectEqual(d, try doc.querySelectorIn(a, c, selector));
        const left = try doc.querySelectorAll(a, selector);
        defer a.free(left);
        try std.testing.expect(std.mem.indexOfScalar(rt.NodeId, left, d) == null);
    }
}

test "a search ends at the limit of its results" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a, "<html><body><i></i><p><i></i><i></i></p><i></i></body></html>", .{ .max_selector_results = 2 });
    defer doc.deinit();
    for ([_][]const u8{ "i", "i, none + none" }) |selector| {
        const found = try doc.querySelectorAll(a, selector);
        defer a.free(found);
        try std.testing.expectEqual(2, found.len);
    }
}

test "the text of an element is that of its text nodes at every depth" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a, "<html><body><div id=x>a<!--no--><b>b<i>c</i><u></u></b><p>d</p>e</div></body></html>", .{});
    defer doc.deinit();
    const x = doc.getElementById("x").?;
    const all = try doc.getTextContent(a, x);
    defer a.free(all);
    try std.testing.expectEqualStrings("abcde", all);
    for ([_][]const u8{ "a", "no" }, [_]rt.NodeId{ doc.get(x).?.first_child, doc.get(doc.get(x).?.first_child).?.next_sibling }) |want, id| {
        const own = try doc.getTextContent(a, id);
        defer a.free(own);
        try std.testing.expectEqualStrings(want, own);
    }
}

test "positional queries never scan predecessors" {
    const Element = @import("css").Element;
    const allocator = std.testing.allocator;
    var total: usize = 0;
    for ([_]usize{ 1000, 2000, 4000, 8000 }) |count| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const aa = arena.allocator();
        const html = try aa.alloc(u8, count * 9);
        for (0..count) |i| @memcpy(html[i * 9 ..][0..9], "<li></li>");
        var doc = try rt.Dom.loadHtml(aa, html, .{});
        defer doc.deinit();
        Element.predecessor_visits = 0;
        const found = try doc.querySelectorAll(aa, "li:nth-child(2),li:nth-of-type(2),li:nth-child(2 of li)");
        try std.testing.expectEqual(1, found.len);
        total += Element.predecessor_visits;
    }
    try std.testing.expectEqual(0, total);
}

test "nested positions, filtered ranks and scoped visits" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a, "<ul><li class=x></li>text<b></b><li id=m></li><li class=x></li></ul><p></p>", .{});
    defer doc.deinit();
    const m = doc.getElementById("m").?;
    try std.testing.expect(try doc.matches(a, m, "li:is(:nth-child(3)):nth-last-child(2):nth-of-type(2)"));
    try std.testing.expect(!try doc.matches(a, m, "li:nth-child(2 of .x)"));
    const last = (try doc.querySelector(a, "li:nth-child(2 of .x)")).?;
    try std.testing.expect(try doc.matches(a, last, ":nth-child(4)"));
    var visited: usize = 0;
    const ids = try doc.findBySelector(a, doc.root, "ul", 1, &visited);
    defer a.free(ids);
    try std.testing.expectEqual(1, ids.len);
    try std.testing.expect(visited < doc.nodes.count);
}
