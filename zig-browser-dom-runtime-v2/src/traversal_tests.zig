const std = @import("std");
const rt = @import("dom_runtime_v2");

test "Track AV: TreeWalker and NodeIterator with WhatToShow and accept/skip/reject filters" {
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
        fn f(_: ?*anyopaque, d: *const rt.Dom, nid: rt.NodeId) rt.FilterResult {
            if (d.getAttribute(nid, "id")) |id| {
                if (std.mem.eql(u8, id, "skip-me")) return .skip;
                if (std.mem.eql(u8, id, "reject-me")) return .reject;
            }
            return .accept;
        }
    }.f;

    // TreeWalker: .reject skips subtree (#inside-reject NOT visited); .skip descends (#inside-skip visited).
    var tw = doc.createTreeWalker(root, rt.WhatToShow.SHOW_ELEMENT, customFilter, null);
    try std.testing.expectEqual(@as(?rt.NodeId, s1), tw.firstChild());
    try std.testing.expectEqual(@as(?rt.NodeId, a), tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), tw.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, null), tw.nextNode());
    // Backward navigation.
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), tw.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, a), tw.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, s1), tw.parentNode());

    // NodeIterator: .reject does NOT skip subtree (visits #inside-reject as well).
    var ni = doc.createNodeIterator(root, rt.WhatToShow.SHOW_ELEMENT, customFilter, null);
    try std.testing.expectEqual(@as(?rt.NodeId, root), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, s1), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, a), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_skip), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_reject), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, null), ni.nextNode());
    try std.testing.expectEqual(@as(?rt.NodeId, end_p), ni.previousNode());
    try std.testing.expectEqual(@as(?rt.NodeId, inside_reject), ni.previousNode());

    // Comment-only iterator.
    var ci = doc.createNodeIterator(root, rt.WhatToShow.SHOW_COMMENT, null, null);
    const c_node = ci.nextNode().?;
    try std.testing.expectEqualStrings("note", doc.get(c_node).?.text);
    try std.testing.expectEqual(@as(?rt.NodeId, null), ci.nextNode());
}
