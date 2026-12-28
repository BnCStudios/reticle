const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;

test "nodes that nothing leads to are freed, and their numbers find nothing" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body><p id=\"p\">text</p></body>", .{ .max_nodes = 40 });
    defer doc.deinit();
    const before = doc.nodes.count;
    const kept = try doc.createElement("section");
    const leaf = try doc.createElement("div");
    try doc.appendChild(kept, leaf);
    const shadow = try doc.attachShadow(leaf, .closed);
    const inner = try doc.createElement("b");
    try doc.appendChild(shadow, inner);
    const all = doc.nodes.count;
    var last = inner;
    for (0..100) |_| {
        const row = try doc.createElement("div");
        try testing.expect(row > last);
        last = row;
        try doc.setInnerHTML(row, "<b title=x>row</b><i></i>");
        // From inside a shadow tree to the whole tree around it.
        doc.keepTree(inner);
        try testing.expect(doc.freeUnkept() >= 4);
        try testing.expectEqual(all, doc.nodes.count);
        try testing.expect(doc.get(row) == null);
        try testing.expectError(error.InvalidNode, doc.setAttribute(row, "a", "b"));
        try testing.expectError(error.InvalidNode, doc.setTextContent(row, "b"));
    }
    try testing.expectEqualStrings("section", doc.get(kept).?.tag);
    try testing.expectEqual(kept, doc.get(leaf).?.parent);
    try testing.expectEqual(4, doc.freeUnkept());
    try testing.expectEqual(before, doc.nodes.count);
    const html = try doc.getInnerHTML(testing.allocator, doc.body_id);
    defer testing.allocator.free(html);
    try testing.expectEqualStrings("<p id=\"p\">text</p>", html);
}

test "what native code, a holder or an observer still has is not freed" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{});
    defer doc.deinit();

    const older = try doc.createElement("a");
    const outer = doc.holdNodes();
    _ = try doc.createElement("b");
    try testing.expectEqual(1, doc.freeUnkept());
    try testing.expect(doc.get(older) != null);
    doc.nodes.held_below = outer;
    try testing.expectEqual(1, doc.freeUnkept());

    const Held = struct { names: []const u8, list: []const struct { node: ?rt.NodeId }, one: rt.NodeId };
    const listed = try doc.createElement("a");
    const single = try doc.createElement("a");
    doc.keepNodesIn(Held{ .names = "names", .list = &.{ .{ .node = null }, .{ .node = listed } }, .one = single });
    try testing.expectEqual(0, doc.freeUnkept());
    try testing.expectEqual(2, doc.freeUnkept());

    var observer = rt.MutationObserver.init(testing.allocator, struct {
        fn callback(_: ?*anyopaque, _: []const rt.MutationRecord, _: *rt.MutationObserver) void {}
    }.callback, null);
    defer observer.deinit();
    try observer.observe(&doc, doc.body_id, .{ .child_list = true });
    const removed = try doc.createElement("i");
    try doc.appendChild(doc.body_id, removed);
    _ = try doc.removeChild(doc.body_id, removed);
    _ = try doc.createElement("u");
    try testing.expectEqual(1, doc.freeUnkept());
    try testing.expectEqualStrings("i", doc.get(removed).?.tag);
}

test "elements with a changed style go out of the list of those when they are freed" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{});
    defer doc.deinit();
    var stay: [3]rt.NodeId = undefined;
    for (&stay, 0..) |*id, i| {
        for (0..i) |_| try doc.setAttribute(try doc.createElement("p"), "style", "color: red");
        id.* = try doc.createElement("p");
        try doc.appendChild(doc.body_id, id.*);
        try doc.setAttribute(id.*, "style", "color: red");
    }
    try doc.setAttribute(try doc.createElement("p"), "style", "color: red");
    try testing.expectEqual(4, doc.freeUnkept());
    for (stay) |id| {
        try testing.expectEqual(id, doc.firstChangedStyle().?);
        doc.dropChangedStyle();
    }
    try testing.expectEqual(null, doc.firstChangedStyle());
    try doc.setAttribute(try doc.createElement("p"), "style", "color: red");
    try testing.expectEqual(1, doc.freeUnkept());
    try testing.expectEqual(null, doc.firstChangedStyle());
}

test "many nodes or long texts make it time to look for unused ones" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{ .max_nodes = 1000 });
    defer doc.deinit();
    _ = doc.freeUnkept();
    try testing.expect(!doc.needsFreeing());
    while (!doc.needsFreeing()) _ = try doc.createElement("p");
    try testing.expect(doc.nodes.count < 600);
    _ = doc.freeUnkept();
    try testing.expect(!doc.needsFreeing());

    const text = try testing.allocator.alloc(u8, 1 << 20);
    defer testing.allocator.free(text);
    @memset(text, 'a');
    var made: usize = 0;
    while (!doc.needsFreeing()) : (made += 1) {
        const row = try doc.createElement("p");
        if (made % 2 == 0) try doc.setTextContent(row, text) else try doc.setAttribute(row, "title", text);
    }
    try testing.expectEqual(32, made);
}

test "a full document is worth another look for unused nodes" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{ .max_nodes = 100 });
    defer doc.deinit();
    const outer = doc.holdNodes();
    while (doc.createElement("p")) |_| doc.nodes.held_below = doc.nodes.made else |err| try testing.expectEqual(error.NodeLimitExceeded, err);
    try testing.expectEqual(0, doc.freeUnkept());
    try testing.expect(doc.isWorthFreeing());
    doc.nodes.held_below = outer;
    try testing.expect(doc.freeUnkept() > 50);
    try testing.expect(!doc.isWorthFreeing());
}

test "scripts that have yet to run stay with their trees" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{});
    defer doc.deinit();
    _ = doc.freeUnkept();
    var scripts: [3]rt.NodeId = undefined;
    for (&scripts) |*id| {
        id.* = try doc.createElement("script");
        try doc.appendChild(doc.body_id, id.*);
        _ = try doc.removeChild(doc.body_id, id.*);
        try doc.appendChild(try doc.createElement("p"), id.*);
    }
    try testing.expectEqual(0, doc.freeUnkept());
    for (scripts) |id| try testing.expectEqual(id, doc.takeChangedScript().?);
    try testing.expectEqual(null, doc.takeChangedScript());
    try testing.expectEqual(6, doc.freeUnkept());
}

test "elements that have yet to load a file stay with their trees" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<body></body>", .{});
    defer doc.deinit();
    _ = doc.freeUnkept();
    var images: [3]rt.NodeId = undefined;
    for (&images) |*id| {
        id.* = try doc.createElement("img");
        try doc.setAttribute(id.*, "src", "x");
        try doc.appendChild(try doc.createElement("p"), id.*);
    }
    try testing.expectEqual(0, doc.freeUnkept());
    for (images) |id| try testing.expectEqual(id, doc.takeChangedFile().?.id);
    try testing.expectEqual(null, doc.takeChangedFile());
    try testing.expectEqual(6, doc.freeUnkept());
}
