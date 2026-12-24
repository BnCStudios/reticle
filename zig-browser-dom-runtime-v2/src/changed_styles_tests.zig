const std = @import("std");
const rt = @import("dom_runtime_v2");

/// Checks which styles changed, by their `id`, and forgets them.
pub fn expectChangedStyles(dom: *rt.Dom, expected: []const u8) !void {
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(std.testing.allocator);
    while (dom.firstChangedStyle()) |id| : (dom.dropChangedStyle()) {
        try seen.appendSlice(std.testing.allocator, dom.getAttribute(id, "id") orelse "?");
    }
    try std.testing.expectEqualStrings(expected, seen.items);
}

test "every way to insert a style or to change its content is noted once" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<head><style id=\"p\">x</style></head><body><i></i></body>", .{});
    defer dom.deinit();
    const body = dom.body_id;
    const p = dom.getElementById("p").?;
    try expectChangedStyles(&dom, "");

    const a = try dom.createElement("style");
    try dom.setAttribute(a, "id", "a");
    const b = try dom.createElement("style");
    try dom.setAttribute(b, "id", "b");
    try expectChangedStyles(&dom, "");
    try dom.appendChild(body, a);
    try dom.appendChild(body, try dom.createElement("div"));
    try expectChangedStyles(&dom, "a");
    try dom.appendChild(body, a);
    try expectChangedStyles(&dom, "a");
    try dom.insertBefore(body, b, a);
    try expectChangedStyles(&dom, "b");
    _ = try dom.replaceChild(body, a, b);
    try expectChangedStyles(&dom, "a");

    // In a subtree, a fragment and a shadow tree.
    const box = try dom.createElement("div");
    try dom.appendChild(box, a);
    try dom.appendChild(box, b);
    try expectChangedStyles(&dom, "ab");
    try dom.appendChild(body, box);
    try expectChangedStyles(&dom, "ab");
    const fragment = try dom.createDocumentFragment();
    try dom.appendChild(fragment, b);
    try dom.appendChild(fragment, a);
    try expectChangedStyles(&dom, "ba");
    try dom.insertBefore(body, fragment, box);
    try expectChangedStyles(&dom, "ba");
    try dom.appendChild(fragment, a);
    try expectChangedStyles(&dom, "a");
    _ = try dom.replaceChild(body, fragment, box);
    try expectChangedStyles(&dom, "a");
    const host = try dom.createElement("div");
    try dom.appendChild(try dom.attachShadow(host, .open), b);
    try expectChangedStyles(&dom, "b");
    try dom.appendChild(body, host);
    try expectChangedStyles(&dom, "b");

    // Its content.
    try dom.setTextContent(p, "x");
    try expectChangedStyles(&dom, "");
    {
        // The same text is a change only for an observer.
        var observer = rt.MutationObserver.init(std.testing.allocator, struct {
            fn run(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}
        }.run, null);
        defer observer.deinit();
        try observer.observe(&dom, p, .{ .child_list = true });
        try dom.setTextContent(p, "x");
        try expectChangedStyles(&dom, "p");
        try std.testing.expectEqual(@as(usize, 1), observer.pendingCount());
    }
    try dom.setTextContent(p, "y");
    try expectChangedStyles(&dom, "p");
    try dom.setTextContent(dom.get(p).?.first_child, "z");
    try expectChangedStyles(&dom, "p");
    try dom.appendChild(p, try dom.createTextNode("w"));
    try expectChangedStyles(&dom, "p");
    _ = try dom.removeChild(p, dom.get(p).?.first_child);
    try expectChangedStyles(&dom, "p");
    try dom.setTextContent(p, "");
    try expectChangedStyles(&dom, "p");
    try dom.setTextContent(p, "v");
    try expectChangedStyles(&dom, "p");
    try dom.setInnerHTML(p, "u");
    try expectChangedStyles(&dom, "p");
    for (0..2) |_| {
        try dom.setAttribute(p, "type", "text/css");
        try expectChangedStyles(&dom, "p");
    }
    _ = dom.removeAttribute(p, "type");
    try expectChangedStyles(&dom, "p");
    try dom.setAttribute(p, "nonce", "n");
    try expectChangedStyles(&dom, "");

    // Markup, and moving or removing other nodes.
    try dom.setInnerHTML(body, "<b></b><style id=\"c\"></style><div><style id=\"d\">x</style></div><style id=\"f\">x</style>");
    try expectChangedStyles(&dom, "cdf");
    try dom.insertAdjacentHTML(body, .beforeend, "<p><style id=\"e\">x</style></p>");
    try expectChangedStyles(&dom, "e");
    try dom.appendChild(body, dom.get(body).?.last_child);
    try expectChangedStyles(&dom, "e");
    _ = try dom.removeChild(body, dom.get(body).?.last_child);
    try expectChangedStyles(&dom, "");
}
