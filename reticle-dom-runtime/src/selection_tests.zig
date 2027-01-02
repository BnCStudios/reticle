const std = @import("std");
const rt = @import("dom_runtime");

const selection = rt.selection;
const testing = std.testing;
const NodeId = rt.NodeId;

const page = "<!doctype html><body><p id=a>first</p><p id=b>second</p>";

fn textOf(doc: *rt.Dom, id: []const u8) NodeId {
    return doc.get(doc.getElementById(id).?).?.first_child;
}

/// Takes what waits, and says whether it was one `selectionchange` of the document.
fn heard(doc: *rt.Dom) bool {
    const event = rt.text_edit.nextEvent(doc) orelse return false;
    return event.kind == .selection_change and event.field == doc.root and rt.text_edit.nextEvent(doc) == null;
}

fn expectPoint(doc: *rt.Dom, place: ?*rt.range.Place, id: NodeId, offset: u32) !void {
    try testing.expectEqual(id, place.?.container);
    try testing.expectEqual(offset, rt.range.offsetOf(doc.nodes, place.?));
}

test "the selection has an anchor and a focus" {
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const a = textOf(&doc, "a");
    const b = textOf(&doc, "b");
    const own = &doc.selection;
    try testing.expectEqual(.none, own.direction());
    try testing.expectError(error.InvalidStateError, selection.extend(&doc, a, 1));
    try testing.expectError(error.InvalidStateError, selection.collapseToEnd(&doc));

    try selection.collapse(&doc, b, 2);
    try testing.expect(own.isCollapsed() and heard(&doc));
    try selection.extend(&doc, a, 1);
    try testing.expectEqual(.backward, own.direction());
    try expectPoint(&doc, own.anchor(), b, 2);
    try expectPoint(&doc, own.focus(), a, 1);
    try selection.extend(&doc, b, 4);
    try testing.expectEqual(.forward, own.direction());
    try testing.expect(heard(&doc));
    try selection.extend(&doc, b, 4);
    try testing.expect(!heard(&doc));

    try selection.setBaseAndExtent(&doc, b, 6, a, 0);
    try testing.expect(selection.containsNode(&doc, a, false));
    try testing.expect(!selection.containsNode(&doc, doc.body_id, false));
    try testing.expect(selection.containsNode(&doc, doc.body_id, true));
    try selection.collapseToStart(&doc);
    try expectPoint(&doc, own.anchor(), a, 0);
    try selection.selectAllChildren(&doc, doc.body_id);
    try expectPoint(&doc, own.focus(), doc.body_id, 2);
    selection.removeAllRanges(&doc);
    try testing.expect(own.range == null and heard(&doc));
    selection.removeAllRanges(&doc);
    try testing.expect(!heard(&doc));
}

test "points between children can be selected before there is any range" {
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const body = doc.get(doc.getElementById("a").?).?.parent;
    try selection.setBaseAndExtent(&doc, body, 2, body, 1);
    try expectPoint(&doc, doc.selection.anchor(), body, 2);
    try expectPoint(&doc, doc.selection.focus(), body, 1);
}

test "a child of a host that no slot shows is not selected" {
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const host = doc.getElementById("a").?;
    const body = doc.get(host).?.parent;
    try selection.selectAllChildren(&doc, body);
    try testing.expect(selection.containsNode(&doc, host, false) and selection.containsNode(&doc, textOf(&doc, "a"), false));
    _ = try doc.attachShadow(host, .open);
    try testing.expect(selection.containsNode(&doc, host, false) and !selection.containsNode(&doc, textOf(&doc, "a"), false));
}

test "the selection follows its range and lets go of one that leaves the document" {
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const a = textOf(&doc, "a");
    const range = try doc.createRange();
    defer range.release();
    const apart = try doc.createElement("div");
    try range.selectNodeContents(apart);
    selection.addRange(&doc, range);
    try testing.expect(doc.selection.range == null and !heard(&doc));
    try range.selectNodeContents(a);
    selection.addRange(&doc, range);
    try testing.expect(doc.selection.range == range and heard(&doc));

    const p = doc.getElementById("a").?;
    _ = try doc.removeChild(doc.body_id, p);
    try testing.expect(heard(&doc));
    try expectPoint(&doc, doc.selection.anchor(), doc.body_id, 0);
    try range.setStart(apart, 0);
    try testing.expect(doc.selection.range == null and heard(&doc));
    try testing.expectEqual(apart, range.startContainer());
}

test "a selection across shadow trees has one range and both points" {
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const a = textOf(&doc, "a");
    const host = doc.getElementById("b").?;
    const root = try doc.attachShadow(host, .open);
    try doc.setInnerHTML(root, "shadow");
    const inner = doc.get(root).?.first_child;
    try selection.setBaseAndExtent(&doc, inner, 3, a, 2);
    try testing.expectEqual(.backward, doc.selection.direction());
    try expectPoint(&doc, doc.selection.anchor(), inner, 3);
    var open = selection.composedPlaces(&doc, &.{root}).?;
    try expectPoint(&doc, &open[0], a, 2);
    try expectPoint(&doc, &open[1], inner, 3);
    var closed = selection.composedPlaces(&doc, &.{}).?;
    try expectPoint(&doc, &closed[1], doc.body_id, 2);

    try selection.collapse(&doc, inner, 1);
    _ = try doc.removeChild(doc.body_id, host);
    try testing.expect(doc.selection.range == null);
    var left = selection.composedPlaces(&doc, &.{root}).?;
    try expectPoint(&doc, &left[0], doc.body_id, 1);
}
