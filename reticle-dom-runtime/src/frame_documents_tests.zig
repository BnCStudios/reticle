const std = @import("std");
const html = @import("html");
const rt = @import("dom_runtime");

const testing = std.testing;

const Pair = struct {
    page: rt.Dom,
    frame: rt.Dom,

    /// `self` has to stay where it is.
    fn open(self: *Pair, page: []const u8, frame: []const u8) !void {
        self.page = try .loadHtml(testing.allocator, page, .{ .max_nodes = 400, .max_depth = 40 });
        errdefer self.page.deinit();
        var parsed = try html.parse(testing.allocator, frame, self.page.limits.htmlLimits());
        defer parsed.deinit();
        try self.page.openFrame(&self.frame, .{ .html = &parsed });
    }

    fn deinit(self: *Pair) void {
        self.frame.deinit();
        self.page.deinit();
    }
};

fn expectDocument(doc: *const rt.Dom, wanted: rt.NodeId, nodes: []const rt.NodeId) !void {
    for (nodes) |id| try testing.expectEqual(wanted, doc.documentOf(id));
}

test "the document of a frame has nodes of the same table and all else for itself" {
    var both: Pair = undefined;
    try both.open("<p id=a>page<template><b>x</b></template>", "<title>t</title><div id=a><template><i></i></template></div><script id=s></script>");
    defer both.deinit();
    const page, const frame = .{ &both.page, &both.frame };
    try testing.expect(page.nodes == frame.nodes and page.root != frame.root and page.window_id != frame.window_id);
    const a = frame.getElementById("a").?;
    try testing.expectEqualStrings("div", frame.get(a).?.tag);
    try testing.expectEqualStrings("p", page.get(page.getElementById("a").?).?.tag);
    try expectDocument(page, frame.root, &.{ a, frame.head_id, frame.body_id, frame.html_id, frame.root });
    try expectDocument(frame, page.root, &.{ page.body_id, page.root });
    try testing.expect(frame.isConnected(a) and !page.isConnected(a) and !page.isInert(a) and page.isInDocument(a));
    try testing.expectEqual(frame, page.viewOf(frame.root).?);
    try testing.expectEqual(page, frame.viewOf(page.root).?);

    // The contents of its templates have a document of their own.
    const content = frame.get(frame.get(a).?.first_child).?.content;
    try testing.expect(frame.isInert(frame.get(content).?.first_child));
    try testing.expect(frame.documentOf(content) != page.documentOf(page.get(page.get(page.getElementById("a").?).?.last_child).?.content));

    // What it makes is its own.
    const made = try frame.createElement("template");
    try expectDocument(frame, frame.root, &.{ made, try frame.createTextNode("t"), try frame.createComment("c"), try frame.createDocumentFragment() });
    try expectDocument(page, page.root, &.{try page.createElement("p")});
    try testing.expect(frame.get(frame.getElementById("s").?).?.script.is_parsed);
}

test "a node that goes to the document of another window leaves its own" {
    var both: Pair = undefined;
    try both.open("<p id=to></p><input id=field>", "<div id=a><style></style><img src=x><script>1</script></div>");
    defer both.deinit();
    const page, const frame = .{ &both.page, &both.frame };
    while (page.takeChangedFile()) |_| {}
    const a, const to = .{ frame.getElementById("a").?, page.getElementById("to").? };
    const image = frame.get(frame.get(a).?.first_child).?.next_sibling;
    const button = try frame.createElement("button");
    try frame.appendChild(a, button);
    try testing.expect(frame.focus(button));
    try testing.expectEqual(button, frame.active_element);
    try frame.setAttribute(image, "src", "y");

    const changes = .{ page.generation, frame.generation };
    page.nodes.is_frame_due = false;
    try page.appendChild(to, a);
    try testing.expect(page.generation != changes[0] and frame.generation != changes[1]);
    try testing.expect(page.nodes.is_frame_due);
    try testing.expectEqual(rt.none, frame.active_element);
    try testing.expectEqual(rt.none, frame.get(frame.body_id).?.first_child);
    try expectDocument(page, page.root, &.{ a, image, button });
    // The change that the frame noted is for the page now.
    try testing.expectEqual(null, frame.takeChangedFile());
    try testing.expectEqual(null, frame.firstChangedStyle());
    var files: usize = 0;
    var was_image = false;
    while (page.takeChangedFile()) |changed| : (files += 1) {
        if (changed.id == image) was_image = changed.is_inserted and changed.is_changed;
    }
    try testing.expect(was_image and files == 2);
    try testing.expect(page.firstChangedStyle() != null);

    // Whichever `Dom` is asked.
    _ = try frame.removeChild(to, a);
    try testing.expectEqual(rt.none, page.get(to).?.first_child);
    try frame.insertBefore(frame.html_id, a, frame.body_id);
    try expectDocument(page, frame.root, &.{ a, image, button });
    _ = try page.replaceChild(page.body_id, a, to);
    try testing.expectEqual(frame.head_id, frame.get(frame.body_id).?.prev_sibling);
    try testing.expectEqual(page.body_id, page.get(a).?.parent);
}

test "events of a frame end at its window" {
    var both: Pair = undefined;
    try both.open("<p>", "<div id=a>");
    defer both.deinit();
    var events = rt.EventDispatcher.init(testing.allocator, 8);
    defer events.deinit();
    const Heard = struct {
        var at: [2]usize = undefined;

        fn page(_: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            at[0] += 1;
        }

        fn frame(_: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
            at[1] += 1;
        }
    };
    Heard.at = .{ 0, 0 };
    _ = try events.addEventListener(both.page.window_id, "click", Heard.page, null, .{});
    _ = try events.addEventListener(both.frame.window_id, "click", Heard.frame, null, .{});
    var event: rt.Event = .{ .type_name = "click" };
    _ = try events.dispatch(&both.frame, both.frame.getElementById("a").?, &event);
    try testing.expectEqual([2]usize{ 0, 1 }, Heard.at);
    event = .{ .type_name = "click" };
    _ = try events.dispatch(&both.frame, both.frame.window_id, &event);
    try testing.expectEqual([2]usize{ 0, 2 }, Heard.at);
    event = .{ .type_name = "click" };
    _ = try events.dispatch(&both.page, both.page.body_id, &event);
    try testing.expectEqual([2]usize{ 1, 2 }, Heard.at);
}

test "the document of a closed frame stays while something leads to it" {
    var both: Pair = undefined;
    try both.open("<p>", "<div id=a><img src=x></div>");
    defer both.deinit();
    const page, const frame = .{ &both.page, &both.frame };
    const a = frame.getElementById("a").?;
    const image = frame.get(a).?.first_child;
    try frame.setAttribute(image, "src", "y");
    try testing.expectEqual(0, page.freeUnkept());
    frame.closeFrame("https://x.example/");
    frame.closeFrame("https://y.example/");
    try testing.expect(page.isInert(a) and frame.isInert(a) and !page.isInert(page.body_id));
    try testing.expectEqualStrings("https://x.example/", page.factsOf(frame.root).?.url);
    page.keepTree(image);
    try testing.expectEqual(0, page.freeUnkept());

    // It can load again in another document.
    while (page.takeChangedFile()) |_| {}
    try page.appendChild(page.body_id, a);
    try testing.expectEqual(image, page.takeChangedFile().?.id);
    try testing.expectEqual(3, page.freeUnkept() - 1);
    try testing.expectEqual(null, page.get(frame.root));
    try testing.expect(page.isConnected(image));
}

test "the texts of all documents count together" {
    var both: Pair = undefined;
    try both.open("<p>", "<div>");
    defer both.deinit();
    both.page.limits.max_text_bytes = 20_000;
    both.frame.limits.max_text_bytes = 20_000;
    const text: [1000]u8 = @splat('x');
    var name: [16]u8 = undefined;
    var kept: usize = 0;
    while (kept < 40) : (kept += 1) {
        const doc = if (kept % 2 == 0) &both.page else &both.frame;
        doc.setAttribute(doc.html_id, try std.fmt.bufPrint(&name, "a{d}", .{kept}), &text) catch break;
    }
    try testing.expect(kept >= 17 and kept <= 20);
    var parsed = try html.parse(testing.allocator, "<p title=" ++ text ++ text ++ text ++ ">", .{});
    defer parsed.deinit();
    var more: rt.Dom = undefined;
    try testing.expectError(error.TextLimitExceeded, both.page.openFrame(&more, .{ .html = &parsed }));
}

test "the nodes of all documents count together" {
    var both: Pair = undefined;
    try both.open("<p>", "<div>");
    defer both.deinit();
    while (both.frame.createElement("p")) |_| {} else |err| try testing.expectEqual(error.NodeLimitExceeded, err);
    try testing.expectError(error.NodeLimitExceeded, both.page.createElement("p"));
    var parsed = try html.parse(testing.allocator, "<p>", .{});
    defer parsed.deinit();
    var more: rt.Dom = undefined;
    try testing.expectError(error.NodeLimitExceeded, both.page.openFrame(&more, .{ .html = &parsed }));
    try testing.expect(both.page.freeUnkept() > 300);
    try both.page.openFrame(&more, .{ .html = &parsed });
    more.deinit();
}

fn repeated(comptime part: []const u8, comptime count: usize) *const [part.len * count]u8 {
    const parts: [count][part.len]u8 = comptime @splat(part[0..part.len].*);
    return @ptrCast(&parts);
}

test "the document of a frame can be XML, within the limits of the page" {
    var page: rt.Dom = try .loadHtml(testing.allocator, "<p>", .{ .max_nodes = 100, .max_text_bytes = 3000 });
    defer page.deinit();
    var frame: rt.Dom = undefined;
    try page.openFrame(&frame, .{ .xml = .{ .type = .xhtml, .text = "<!DOCTYPE html [<!ENTITY e 'text'>]><html xmlns='http://www.w3.org/1999/xhtml'><head/><body><P id='a'>&e;</P></body></html>" } });
    defer frame.deinit();
    const a = frame.getElementById("a").?;
    try testing.expectEqualStrings("P", frame.get(a).?.tag);
    try expectDocument(&page, frame.root, &.{ a, frame.head_id, frame.body_id, frame.html_id });
    try testing.expectEqual(.xhtml, rt.documents.typeOf(&page, frame.root));
    try testing.expectEqual(.html, rt.documents.typeOf(&frame, page.root));
    try testing.expect(page.expanded_bytes >= 4);

    var more: rt.Dom = undefined;
    try testing.expectError(error.NodeLimitExceeded, page.openFrame(&more, .{ .xml = .{ .type = .xml, .text = "<a>" ++ repeated("<b/>", 100) ++ "</a>" } }));
    try testing.expectError(error.TextLimitExceeded, page.openFrame(&more, .{ .xml = .{ .type = .xml, .text = "<a b='" ++ repeated("x", 3000) ++ "'/>" } }));
    const before = page.nodes.windows.count();
    _ = page.freeUnkept();
    try page.openFrame(&more, .{ .xml = .{ .type = .xml, .text = "" } });
    try testing.expectEqual(before + 1, page.nodes.windows.count());
    more.deinit();
}

/// Whether it had the memory for the frame.
fn openWithout(fail_index: usize, is_xml: bool) !bool {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{});
    var page: rt.Dom = try .loadHtml(failing.allocator(), "<p>", .{});
    defer page.deinit();
    var parsed = try html.parse(testing.allocator, "<template><b></b></template><svg a=b>text</svg>", .{});
    defer parsed.deinit();
    var frame: rt.Dom = undefined;
    const before = page.nodes.count;
    failing.fail_index = failing.alloc_index + fail_index;
    const source: rt.frame_documents.Source = if (is_xml) .{ .xml = .{ .type = .xhtml, .text = "<?a b?><html xmlns='http://www.w3.org/1999/xhtml'><template><b/></template><script a='b'>text</script><i></html>" } } else .{ .html = &parsed };
    page.openFrame(&frame, source) catch |err| {
        try testing.expectEqual(error.OutOfMemory, err);
        // What was made is nobody's.
        _ = page.freeUnkept();
        try testing.expectEqual(before, page.nodes.count);
        return false;
    };
    defer frame.deinit();
    frame.closeFrame("https://x.example/");
    return !failing.has_induced_failure;
}

test "a frame that finds no memory leaves the page as it was" {
    for ([_]bool{ false, true }) |is_xml| {
        var fail_index: usize = 0;
        while (!try openWithout(fail_index, is_xml)) fail_index += 1;
        try testing.expect(fail_index > 5);
    }
}
