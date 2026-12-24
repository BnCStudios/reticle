const std = @import("std");
const rt = @import("dom_runtime_v2");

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
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, "div[data-x=\"unterminated]"));
    try std.testing.expectError(error.InvalidSelector, doc.matches(std.testing.allocator, l1, "div:not(.a"));
}
