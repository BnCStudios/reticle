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
    const batch: rt.text_edit.Batch = .begin(doc, null);
    const event = batch.next() orelse return false;
    return event.kind == .selection_change and event.field == doc.root and batch.next() == null;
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

test "children that come or go before a selected point are a change of it" {
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const body = doc.body_id;
    const a = doc.getElementById("a").?;
    const b = doc.getElementById("b").?;
    try selection.collapse(&doc, body, 2);
    try testing.expect(heard(&doc));

    const behind = try doc.createElement("i");
    try doc.appendChild(body, behind);
    try testing.expect(!heard(&doc));
    const between = try doc.createElement("i");
    try doc.insertBefore(body, between, behind);
    try testing.expect(!heard(&doc));
    const new = try doc.createElement("i");
    try doc.insertBefore(body, new, a);
    try testing.expect(heard(&doc));
    try expectPoint(&doc, doc.selection.anchor(), body, 3);
    _ = try doc.removeChild(body, between);
    try testing.expect(!heard(&doc));
    for ([_]NodeId{ new, a, b }, [_]u32{ 2, 1, 0 }) |child, offset| {
        _ = try doc.removeChild(body, child);
        try testing.expect(heard(&doc));
        try expectPoint(&doc, doc.selection.focus(), body, offset);
    }
}

test "a change of the tree is told if and only if it moves a selected point" {
    var random_state: std.Random.DefaultPrng = .init(36);
    const random = random_state.random();
    var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
    defer doc.deinit();
    const body = doc.body_id;
    var apart: std.ArrayList(NodeId) = .empty;
    defer apart.deinit(testing.allocator);
    for (0..12) |_| {
        const child = try doc.createElement("p");
        try doc.appendChild(child, try doc.createTextNode("text"));
        try apart.append(testing.allocator, child);
    }

    const Point = struct {
        id: NodeId,
        offset: u32,

        fn of(tree: *rt.Dom, place: ?*rt.range.Place) @This() {
            return .{ .id = place.?.container, .offset = rt.range.offsetOf(tree.nodes, place.?) };
        }
    };
    var told: usize = 0;
    for (0..4000) |round| {
        const length = rt.range.lengthOf(doc.nodes, body);
        if (round % 10 == 0) {
            const in_child = length > 0 and random.boolean();
            const anchor = if (in_child) doc.get(body).?.first_child else body;
            const anchor_offset = random.uintAtMost(u32, if (in_child) 1 else length);
            if (round % 20 == 0) {
                try selection.setBaseAndExtent(&doc, anchor, anchor_offset, body, random.uintAtMost(u32, length));
            } else try doc.selection.range.?.setEnd(anchor, anchor_offset);
            _ = heard(&doc);
        }
        const before = [_]Point{ .of(&doc, doc.selection.anchor()), .of(&doc, doc.selection.focus()) };
        var child = doc.get(body).?.first_child;
        for (0..random.uintAtMost(u32, length)) |_| child = doc.get(child).?.next_sibling;
        if (random.boolean() and apart.items.len > 0) {
            try doc.insertBefore(body, apart.swapRemove(random.uintLessThan(usize, apart.items.len)), child);
        } else if (child != rt.none) {
            try apart.append(testing.allocator, try doc.removeChild(body, child));
        } else continue;
        const after = [_]Point{ .of(&doc, doc.selection.anchor()), .of(&doc, doc.selection.focus()) };
        const moved = !std.meta.eql(before, after);
        try testing.expectEqual(moved, heard(&doc));
        told += @intFromBool(moved);
    }
    try testing.expect(told > 500);
}

test "many changes beside a selected point count the children before it once" {
    var steps: [2]usize = undefined;
    for (&steps, [_]u32{ 500, 1000 }) |*cost, count| {
        var doc = try rt.Dom.loadHtml(testing.allocator, page, .{});
        defer doc.deinit();
        const body = doc.body_id;
        for (0..4 * count) |_| try doc.appendChild(body, try doc.createElement("i"));
        var next = doc.get(body).?.last_child;
        for (0..count) |_| next = doc.get(next).?.prev_sibling;
        try selection.collapse(&doc, body, 2 * count);
        doc.nodes.observer_steps = 0;
        for (0..count) |_| {
            const child = try doc.createElement("b");
            try doc.insertBefore(body, child, next);
            try doc.insertBefore(body, try doc.createElement("b"), doc.get(body).?.first_child);
            _ = try doc.removeChild(body, child);
            _ = try doc.removeChild(body, doc.selection.anchor().?.before);
        }
        cost.* = doc.nodes.observer_steps;
        try testing.expect(cost.* <= 4 * count);
    }
    try testing.expect(steps[1] <= 3 * steps[0]);
}
