const std = @import("std");
const rt = @import("dom_runtime");

test "TreeWalker and NodeIterator with WhatToShow and accept/skip/reject filters" {
    const html =
        \\<html><body><div id="root"><section id="s1"><span id="a">A</span><!--note--></section><div id="skip-me"><span id="inside-skip">S</span></div><div id="reject-me"><span id="inside-reject">R</span></div><p id="end">Z</p></div></body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const root = doc.getElementById("root").?;
    const s1 = doc.getElementById("s1").?;
    const a = doc.getElementById("a").?;
    const inside_skip = doc.getElementById("inside-skip").?;
    const inside_reject = doc.getElementById("inside-reject").?;
    const end_p = doc.getElementById("end").?;

    const customFilter = struct {
        fn f(_: ?*anyopaque, d: *const rt.Dom, nid: rt.NodeId) anyerror!rt.FilterResult {
            if (d.getAttribute(nid, "id")) |id| {
                if (std.mem.eql(u8, id, "skip-me")) return .skip;
                if (std.mem.eql(u8, id, "reject-me")) return .reject;
            }
            return .accept;
        }
    }.f;

    // TreeWalker: .reject skips subtree (#inside-reject NOT visited); .skip descends (#inside-skip visited).
    var tw = doc.createTreeWalker(root, rt.WhatToShow.SHOW_ELEMENT, customFilter, null);
    try std.testing.expectEqual(@as(?rt.NodeId, s1), try tw.firstChild());
    try std.testing.expectEqual(@as(?rt.NodeId, a), try tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), try tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), try tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, null), try tw.nextNode());
    // Backward navigation.
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), try tw.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, a), try tw.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, s1), try tw.parentNode());

    // NodeIterator: .reject does NOT skip subtree (visits #inside-reject as well).
    var ni = doc.createNodeIterator(root, rt.WhatToShow.SHOW_ELEMENT, customFilter, null);
    try std.testing.expectEqual(@as(?rt.NodeId, root), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, s1), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, a), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_reject), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, null), try ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), try ni.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_reject), try ni.previousNode());

    // Comment-only iterator.
    var ci = doc.createNodeIterator(root, rt.WhatToShow.SHOW_COMMENT, null, null);
    const c_node = (try ci.nextNode()).?;
    try std.testing.expectEqualStrings("note", doc.get(c_node).?.text);
    try std.testing.expectEqual(@as(?rt.NodeId, null), try ci.nextNode());
}

test "an iterator moves on when its node is taken out" {
    var doc = try rt.Dom.loadHtml(std.testing.allocator, "<body><a></a><b><i></i><u></u></b><s></s></body>", .{});
    defer doc.deinit();
    const a = doc.get(doc.body_id).?.first_child;
    const b = doc.get(a).?.next_sibling;
    const i = doc.get(b).?.first_child;
    const u = doc.get(i).?.next_sibling;
    const s = doc.get(b).?.next_sibling;
    const Case = struct { rt.NodeId, bool, rt.NodeId, rt.NodeId, bool };
    for ([_]Case{
        // The node, whether the iterator is before it, what goes, and where it is then.
        .{ i, true, b, s, true },
        .{ i, false, b, a, false },
        .{ i, true, i, u, true },
        .{ i, false, i, b, false },
        .{ s, true, s, u, false },
        .{ s, false, s, u, false },
        .{ a, true, b, a, true },
        .{ doc.body_id, true, doc.body_id, doc.body_id, true },
    }) |case| {
        const node, const before, const gone, const then, const then_before = case;
        var it = doc.createNodeIterator(doc.body_id, rt.WhatToShow.SHOW_ALL, null, null);
        it.reference_node = node;
        it.pointer_before_reference_node = before;
        try doc.watchIterator(&it);
        defer doc.dropIterator(&it);
        const parent = doc.get(gone).?.parent;
        const next = doc.get(gone).?.next_sibling;
        _ = try doc.removeChild(parent, gone);
        try std.testing.expectEqualStrings(doc.get(then).?.tag, doc.get(it.reference_node).?.tag);
        try std.testing.expectEqual(then_before, it.pointer_before_reference_node);
        try doc.insertBefore(parent, gone, next);
    }

    // The children of a fragment leave it when that is inserted.
    const fragment = try doc.createDocumentFragment();
    for ([_]rt.NodeId{ a, b }) |id| try doc.appendChild(fragment, id);
    var it = doc.createNodeIterator(fragment, rt.WhatToShow.SHOW_ALL, null, null);
    try doc.watchIterator(&it);
    defer doc.dropIterator(&it);
    it.reference_node = b;
    try doc.appendChild(doc.body_id, fragment);
    try std.testing.expectEqual(fragment, it.reference_node);
}
