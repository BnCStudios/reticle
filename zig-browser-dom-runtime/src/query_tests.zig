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
