const std = @import("std");
const rt = @import("dom_runtime");

/// Checks which scripts changed, by their `id`, and forgets them.
fn expectChanged(dom: *rt.Dom, expected: []const u8) !void {
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(std.testing.allocator);
    while (dom.takeChangedScript()) |id| try seen.appendSlice(std.testing.allocator, dom.getAttribute(id, "id") orelse "?");
    try std.testing.expectEqualStrings(expected, seen.items);
}

fn make(dom: *rt.Dom, id: []const u8) !rt.NodeId {
    const made = try dom.createElement("script");
    try dom.setAttribute(made, "id", id);
    return made;
}

test "a script is noted once when it is inserted or gets text or an address" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><i></i></body>", .{});
    defer dom.deinit();
    const a = try make(&dom, "a");
    const b = try make(&dom, "b");
    try expectChanged(&dom, "");
    try dom.appendChild(dom.body_id, b);
    try dom.appendChild(dom.body_id, a);
    try dom.setTextContent(b, "x");
    try expectChanged(&dom, "ba");
    try dom.appendChild(a, try dom.createTextNode("x"));
    try dom.setAttribute(b, "src", "y");
    try dom.setAttribute(a, "type", "z");
    try expectChanged(&dom, "ab");
    try dom.setAttribute(b, "src", "z");
    try expectChanged(&dom, "b");
    try dom.setAttribute(a, "type", "y");
    _ = dom.removeAttribute(a, "type");
    try expectChanged(&dom, "");
    dom.getMut(a).?.script.is_started = true;
    try dom.appendChild(dom.body_id, a);
    try expectChanged(&dom, "");

    _ = try dom.removeChild(b, blk: {
        const text = try dom.createTextNode("w");
        try dom.appendChild(b, text);
        try expectChanged(&dom, "b");
        break :blk text;
    });
    try expectChanged(&dom, "");

    const svg = try dom.createElementNs("http://www.w3.org/2000/svg", "script");
    try dom.setAttribute(svg, "id", "s");
    try dom.setAttribute(svg, "href", "y");
    try expectChanged(&dom, "s");
    const other = try dom.createElementNs("urn:x", "script");
    try dom.appendChild(dom.body_id, other);
    try expectChanged(&dom, "");
}

test "the parser's scripts, those of markup and copies know what they are" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><script id=p>x</script><div id=d></div></body>", .{});
    defer dom.deinit();
    const p = dom.getElementById("p").?;
    try std.testing.expect(dom.get(p).?.script.is_parsed and dom.get(p).?.script.is_ordered and !dom.get(p).?.script.is_started);
    try dom.setTextContent(p, "y");
    try expectChanged(&dom, "");

    try dom.setInnerHTML(dom.getElementById("d").?, "<b></b><script id=m>x</script>");
    const m = dom.getElementById("m").?;
    try std.testing.expect(dom.get(m).?.script.is_started);
    try expectChanged(&dom, "");
    try std.testing.expect(dom.get(try dom.cloneNode(m, true)).?.script.is_started);

    const a = try make(&dom, "a");
    const copy = try dom.cloneNode(a, true);
    try std.testing.expect(!dom.get(copy).?.script.is_started and !dom.get(copy).?.script.is_ordered);
    try dom.setAttribute(a, "async", "");
    try std.testing.expect(dom.get(a).?.script.is_ordered);
}

test "the nonce of an element is that of its attribute until script gives it another" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><script id=p nonce=a></script></body>", .{});
    defer dom.deinit();
    const p = dom.getElementById("p").?;
    try std.testing.expectEqualStrings("a", dom.getNonce(p).?);
    for ([_][]const u8{ "b", "c" }) |own| try dom.setNonce(p, own);
    try dom.setAttribute(p, "id", "q");
    try std.testing.expectEqualStrings("c", dom.getNonce(p).?);
    try std.testing.expectEqualStrings("a", dom.getAttribute(p, "nonce").?);
    try std.testing.expectEqualStrings("c", dom.getNonce(try dom.cloneNode(p, true)).?);
    try dom.setAttribute(p, "nonce", "d");
    try std.testing.expectEqualStrings("d", dom.getNonce(p).?);
    try dom.setNonce(p, "e");
    _ = dom.removeAttribute(p, "nonce");
    try std.testing.expectEqual(null, dom.getNonce(p));
}
