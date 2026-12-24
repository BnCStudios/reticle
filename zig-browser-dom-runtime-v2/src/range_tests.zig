const std = @import("std");
const rt = @import("dom_runtime_v2");

test "Track AV: Range API boundaries, toString, cloneContents, extractContents, deleteContents, insertNode" {
    var doc = try rt.Dom.loadHtml(
        std.testing.allocator,
        "<!doctype html><html><body><div id=\"box\"><p id=\"p1\">Hello world</p><p id=\"p2\">Second</p></div></body></html>",
        .{},
    );
    defer doc.deinit();

    const box = doc.getElementById("box").?;
    const p1 = doc.getElementById("p1").?;
    const p2 = doc.getElementById("p2").?;
    const t1 = doc.get(p1).?.first_child;
    const t2 = doc.get(p2).?.first_child;

    var r = doc.createRange();
    try std.testing.expect(r.collapsed());

    // Text slice range + toString + cloneContents.
    try r.setStart(t1, 6);
    try r.setEnd(t1, 11);
    try std.testing.expect(!r.collapsed());
    const s1 = try r.toString(std.testing.allocator);
    defer std.testing.allocator.free(s1);
    try std.testing.expectEqualStrings("world", s1);

    const cloned = try r.cloneContents();
    const cloned_txt = try doc.getTextContent(std.testing.allocator, cloned);
    defer std.testing.allocator.free(cloned_txt);
    try std.testing.expectEqualStrings("world", cloned_txt);

    // Cross-node range + commonAncestorContainer + compareBoundaryPoints.
    var r2 = doc.createRange();
    try r2.setStart(t1, 6);
    try r2.setEnd(t2, 3);
    try std.testing.expectEqual(box, try r2.commonAncestorContainer());
    try std.testing.expectEqual(@as(i8, 0), try r.compareBoundaryPoints(.start_to_start, &r2));
    try std.testing.expectEqual(@as(i8, -1), try r.compareBoundaryPoints(.end_to_end, &r2));

    const span_str = try r2.toString(std.testing.allocator);
    defer std.testing.allocator.free(span_str);
    try std.testing.expectEqualStrings("worldSec", span_str);

    // extractContents removes the span and collapses r2.
    const extracted = try r2.extractContents();
    try std.testing.expect(r2.collapsed());
    const ext_txt = try doc.getTextContent(std.testing.allocator, extracted);
    defer std.testing.allocator.free(ext_txt);
    try std.testing.expectEqualStrings("worldSec", ext_txt);

    const p1_after = try doc.getTextContent(std.testing.allocator, p1);
    defer std.testing.allocator.free(p1_after);
    try std.testing.expectEqualStrings("Hello ", p1_after);
    const p2_after = try doc.getTextContent(std.testing.allocator, p2);
    defer std.testing.allocator.free(p2_after);
    try std.testing.expectEqualStrings("ond", p2_after);

    // insertNode splits a text node cleanly.
    var r3 = doc.createRange();
    try r3.setStart(t1, 2);
    try r3.setEnd(t1, 2);
    const mark = try doc.createElement("b");
    try doc.setTextContent(mark, "!");
    try r3.insertNode(mark);
    const p1_html = try doc.getInnerHTML(std.testing.allocator, p1);
    defer std.testing.allocator.free(p1_html);
    try std.testing.expectEqualStrings("He<b>!</b>llo ", p1_html);

    // Hostile boundary checks.
    try std.testing.expectError(error.IndexSizeError, r3.setStart(t1, 999));
    const detached = try doc.createElement("div");
    try std.testing.expectError(error.InvalidNodeTypeError, r3.selectNode(detached));
    var r_det = doc.createRange();
    try r_det.selectNodeContents(detached);
    try std.testing.expectError(error.WrongDocumentError, r3.compareBoundaryPoints(.start_to_start, &r_det));
}
