const std = @import("std");
const rt = @import("dom_runtime");

/// Checks which styles changed, by their `id`, and forgets them.
pub fn expectChangedStyles(dom: *rt.Dom, expected: []const u8) !void {
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(std.testing.allocator);
    while (dom.firstChangedStyle()) |id| : (dom.dropChangedStyle()) {
        if (!dom.get(id).?.style_changed.sheet) continue;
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

/// Whether a look at the changed styles finds this style attribute, and no other.
fn expectChangedAttribute(dom: *rt.Dom, expected: ?rt.NodeId) !void {
    var seen: ?rt.NodeId = null;
    while (dom.firstChangedStyle()) |id| : (dom.dropChangedStyle()) {
        if (!dom.get(id).?.style_changed.attribute) continue;
        try std.testing.expectEqual(null, seen);
        seen = id;
    }
    try std.testing.expectEqual(expected, seen);
}

test "every new style attribute is noted until it is allowed or set to something else" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body style='a:b'></body>", .{});
    defer dom.deinit();
    const body = dom.body_id;
    try expectChangedAttribute(&dom, null);
    try dom.setAttribute(body, "style", "c:d");
    try dom.setAttribute(body, "style", "c:e");
    try expectChangedAttribute(&dom, body);
    try dom.setAttribute(body, "title", "t");
    try expectChangedAttribute(&dom, null);

    try dom.setAttribute(body, "style", "c:f");
    dom.allowStyleAttribute(body);
    try dom.setAttribute(body, "style", "c:g");
    try expectChangedAttribute(&dom, body);
    try dom.setAttribute(body, "style", "c:f");
    dom.allowStyleAttribute(body);
    try expectChangedAttribute(&dom, null);

    try dom.setInnerHTML(body, "<p><i style='x:y'></i></p>");
    const i = dom.get(dom.get(body).?.first_child).?.first_child;
    try expectChangedAttribute(&dom, i);
    try std.testing.expectEqualStrings("x:y", dom.styleText(i).?);
    try dom.setAttribute(i, "style", "x:z");
    try dom.setStyleText(i, "");
    try expectChangedAttribute(&dom, null);
    try std.testing.expectEqualStrings("", dom.styleText(i).?);
    try std.testing.expectEqualStrings("x:z", dom.getAttribute(i, "style").?);

    // A copy sets the same, and a move is no change.
    const copy = try dom.cloneNode(i, true);
    try expectChangedAttribute(&dom, null);
    try std.testing.expectEqualStrings("", dom.styleText(copy).?);
    try dom.appendChild(body, i);
    try expectChangedAttribute(&dom, null);
    // The same text again is no change either.
    try dom.setAttribute(i, "style", "x:z");
    try std.testing.expectEqualStrings("", dom.styleText(i).?);
    try dom.setAttribute(i, "style", "x:y");
    try std.testing.expectEqualStrings("x:y", dom.styleText(i).?);
    try dom.setStyleText(i, "");
    _ = dom.removeAttribute(i, "style");
    try std.testing.expectEqual(null, dom.styleText(i));

    // Both kinds of changes of one element.
    const style = try dom.createElement("style");
    try dom.setAttribute(style, "style", "a:b");
    try dom.appendChild(body, style);
    try std.testing.expectEqual(i, dom.firstChangedStyle().?);
    dom.dropChangedStyle();
    try std.testing.expectEqual(style, dom.firstChangedStyle().?);
    try std.testing.expect(dom.get(style).?.style_changed.sheet and dom.get(style).?.style_changed.attribute);
    dom.dropChangedStyle();
    try std.testing.expectEqual(null, dom.firstChangedStyle());
}
