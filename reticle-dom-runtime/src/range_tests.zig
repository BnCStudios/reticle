const std = @import("std");
const rt = @import("dom_runtime");

const testing = std.testing;
const NodeId = rt.NodeId;
const Range = rt.Range;
const none = rt.none;

fn expectRange(range: *Range, start: NodeId, start_offset: u32, end: NodeId, end_offset: u32) !void {
    try testing.expectEqual(start, range.startContainer());
    try testing.expectEqual(start_offset, range.startOffset());
    try testing.expectEqual(end, range.endContainer());
    try testing.expectEqual(end_offset, range.endOffset());
}

fn expectText(expected: []const u8, range: *Range) !void {
    const text = try range.toString(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings(expected, text);
}

fn expectInner(expected: []const u8, doc: *rt.Dom, id: NodeId) !void {
    const html = try doc.getInnerHTML(testing.allocator, id);
    defer testing.allocator.free(html);
    try testing.expectEqualStrings(expected, html);
}

fn childAt(doc: *rt.Dom, id: NodeId, index: usize) NodeId {
    var cur = doc.get(id).?.first_child;
    for (0..index) |_| cur = doc.get(cur).?.next_sibling;
    return cur;
}

const two_lines = "<!doctype html><body><div id=box><p id=p1>Hello world</p><p id=p2>Second</p></div>";

test "a range knows its points, its text and how it lies to another" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const box = doc.getElementById("box").?;
    const t1 = childAt(&doc, doc.getElementById("p1").?, 0);
    const t2 = childAt(&doc, doc.getElementById("p2").?, 0);

    const r = try doc.createRange();
    defer r.release();
    try expectRange(r, doc.root, 0, doc.root, 0);
    try testing.expect(r.collapsed());
    try r.setStart(t1, 6);
    try expectRange(r, t1, 6, t1, 6);
    try r.setEnd(t1, 11);
    try expectText("world", r);

    const r2 = try r.clone(&doc);
    defer r2.release();
    try r2.setEnd(t2, 3);
    try testing.expectEqual(box, r2.commonAncestorContainer());
    try testing.expectEqual(.eq, try r.compareBoundaryPoints(.start_to_start, r2));
    try testing.expectEqual(.lt, try r.compareBoundaryPoints(.end_to_end, r2));
    try testing.expectEqual(.gt, try r.compareBoundaryPoints(.start_to_end, r2));
    try testing.expectEqual(.lt, try r.compareBoundaryPoints(.end_to_start, r2));
    try expectText("worldSec", r2);

    try testing.expectError(error.IndexSizeError, r.setStart(t1, 12));
    try testing.expectError(error.IndexSizeError, r.setStart(box, 3));
    try testing.expectError(error.InvalidNodeTypeError, r.selectNode(doc.root));
    try testing.expectError(error.InvalidNodeTypeError, r.setStart(childAt(&doc, doc.root, 0), 0));
    const apart = try doc.createElement("div");
    try r.selectNodeContents(apart);
    try testing.expectError(error.WrongDocumentError, r.compareBoundaryPoints(.start_to_start, r2));
    try testing.expectError(error.WrongDocumentError, r.comparePoint(box, 0));
    try testing.expect(!try r.isPointInRange(box, 0));
    try testing.expect(!try r.intersectsNode(box));
    try testing.expectEqual(.lt, try r2.comparePoint(box, 0));
    try testing.expectEqual(.eq, try r2.comparePoint(box, 1));
    try testing.expectEqual(.gt, try r2.comparePoint(box, 2));
    try testing.expect(try r2.intersectsNode(t2));
}

test "offsets count UTF-16 units" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<p id=p>aé€😀b</p>", .{});
    defer doc.deinit();
    const text = childAt(&doc, doc.getElementById("p").?, 0);
    const r = try doc.createRange();
    defer r.release();
    try r.selectNodeContents(text);
    try expectRange(r, text, 0, text, 6);
    try r.setStart(text, 2);
    try r.setEnd(text, 5);
    try expectText("€😀", r);
    try r.deleteContents(&doc);
    try testing.expectEqualStrings("aéb", doc.get(text).?.text);
    try expectRange(r, text, 2, text, 2);
    try testing.expectError(error.IndexSizeError, r.setStart(text, 4));
}

test "contents are cloned, extracted and deleted across nodes" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const box = doc.getElementById("box").?;
    const t1 = childAt(&doc, doc.getElementById("p1").?, 0);
    const t2 = childAt(&doc, doc.getElementById("p2").?, 0);
    const r = try doc.createRange();
    defer r.release();
    try r.setStart(t1, 6);
    try r.setEnd(t2, 3);

    const copy = try r.cloneContents(&doc);
    try expectInner("<p id=\"p1\">world</p><p id=\"p2\">Sec</p>", &doc, copy);
    try expectInner("<p id=\"p1\">Hello world</p><p id=\"p2\">Second</p>", &doc, box);

    const taken = try r.extractContents(&doc);
    try expectInner("<p id=\"p1\">world</p><p id=\"p2\">Sec</p>", &doc, taken);
    try expectInner("<p id=\"p1\">Hello </p><p id=\"p2\">ond</p>", &doc, box);
    try expectRange(r, box, 1, box, 1);

    try doc.setInnerHTML(box, "a<b>b<i>c</i>d</b>e<u>f<s>g</s>h</u>i");
    try r.setStart(childAt(&doc, childAt(&doc, childAt(&doc, box, 1), 1), 0), 1);
    try r.setEnd(childAt(&doc, childAt(&doc, box, 3), 1), 1);
    try r.deleteContents(&doc);
    try expectInner("a<b>b<i>c</i></b><u><s></s>h</u>i", &doc, box);
    try expectRange(r, box, 2, box, 2);
}

test "nodes are put into and around a range" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const box = doc.getElementById("box").?;
    const p1 = doc.getElementById("p1").?;
    const t1 = childAt(&doc, p1, 0);
    const r = try doc.createRange();
    defer r.release();
    try r.setStart(t1, 2);
    r.collapse(true);
    const mark = try doc.createElement("b");
    try doc.setTextContent(mark, "!");
    try r.insertNode(&doc, mark);
    try expectInner("He<b>!</b>llo world", &doc, p1);
    try expectRange(r, t1, 2, p1, 2);
    try testing.expectError(error.HierarchyRequestError, r.insertNode(&doc, box));

    try r.selectNodeContents(p1);
    const around = try doc.createElement("em");
    try r.surroundContents(&doc, around);
    try expectInner("<em>He<b>!</b>llo world</em>", &doc, p1);
    try expectRange(r, p1, 0, p1, 1);
    try r.setStart(mark, 0);
    try r.setEnd(p1, 1);
    try testing.expectError(error.InvalidStateError, r.surroundContents(&doc, try doc.createElement("i")));
}

test "what a document may have once is not put into it again" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const r = try doc.createRange();
    defer r.release();
    try r.selectNodeContents(doc.root);
    for ([_]NodeId{ childAt(&doc, doc.root, 0), childAt(&doc, doc.root, 1) }) |id| {
        try testing.expectError(error.HierarchyRequestError, r.insertNode(&doc, id));
    }
}

test "an offset behind all children costs no more than they do" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const r = try doc.createRange();
    defer r.release();
    doc.nodes.observer_steps = 0;
    try testing.expectError(error.IndexSizeError, r.setStart(doc.root, std.math.maxInt(u32)));
    try testing.expect(doc.nodes.observer_steps < 4);
}

test "a doctype cannot be extracted" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const r = try doc.createRange();
    defer r.release();
    try r.selectNodeContents(doc.root);
    try testing.expectError(error.HierarchyRequestError, r.extractContents(&doc));
    try testing.expectError(error.HierarchyRequestError, r.cloneContents(&doc));
    try testing.expectEqual(rt.NodeKind.doctype, doc.get(childAt(&doc, doc.root, 0)).?.kind);
}

/// A range as the DOM standard describes it, which looks at every one for each change.
const Plain = struct {
    const Point = struct { node: NodeId, offset: u32 };
    points: [2]Point,

    fn indexOf(doc: *const rt.Dom, id: NodeId) u32 {
        var index: u32 = 0;
        var cur = doc.get(id).?.prev_sibling;
        while (cur != none) : (cur = doc.get(cur).?.prev_sibling) index += 1;
        return index;
    }

    fn insert(all: []Plain, parent: NodeId, index: u32) void {
        for (all) |*own| for (&own.points) |*point| {
            if (point.node == parent and point.offset > index) point.offset += 1;
        };
    }

    fn remove(all: []Plain, doc: *const rt.Dom, id: NodeId) void {
        const parent = doc.get(id).?.parent;
        const index = indexOf(doc, id);
        for (all) |*own| for (&own.points) |*point| {
            if (doc.isAncestor(id, point.node)) {
                point.* = .{ .node = parent, .offset = index };
            } else if (point.node == parent and point.offset > index) point.offset -= 1;
        };
    }

    fn replace(all: []Plain, id: NodeId, offset: u32, count: u32, added: u32) void {
        for (all) |*own| for (&own.points) |*point| {
            if (point.node != id or point.offset <= offset) continue;
            point.offset = if (point.offset <= offset + count) offset else point.offset + added - count;
        };
    }
};

test "ranges follow every change as the standard says" {
    const a = testing.allocator;
    var random_state: std.Random.DefaultPrng = .init(7);
    const random = random_state.random();
    var doc = try rt.Dom.initEmpty(a, .{});
    defer doc.deinit();
    const top = try doc.createElement("div");
    try doc.appendChild(doc.root, top);
    var nodes: std.ArrayList(NodeId) = .empty;
    defer nodes.deinit(a);
    try nodes.append(a, top);
    for (0..40) |i| {
        const id = if (i % 3 == 0) try doc.createTextNode("some text") else try doc.createElement("p");
        var parent = nodes.items[random.uintLessThan(usize, nodes.items.len)];
        if (doc.get(parent).?.kind == .text) parent = top;
        try doc.appendChild(parent, id);
        try nodes.append(a, id);
    }

    var ranges: [50]*Range = undefined;
    for (&ranges) |*range| range.* = try doc.createRange();
    defer for (ranges) |range| range.release();
    var plain: [50]Plain = undefined;

    for (0..4000) |round| {
        // Now and then all ranges go somewhere else.
        if (round % 40 == 0) for (ranges, &plain) |range, *own| {
            for (0..2) |_| {
                const id = nodes.items[random.uintLessThan(usize, nodes.items.len)];
                const offset = random.uintAtMost(u32, rt.range.lengthOf(doc.nodes, id));
                if (random.boolean()) try range.setStart(id, offset) else try range.setEnd(id, offset);
            }
            own.points = .{
                .{ .node = range.startContainer(), .offset = range.startOffset() },
                .{ .node = range.endContainer(), .offset = range.endOffset() },
            };
        };
        const id = nodes.items[1 + random.uintLessThan(usize, nodes.items.len - 1)];
        const n = doc.get(id).?;
        switch (random.uintLessThan(u8, 8)) {
            0, 1, 2, 3 => {
                const parent = nodes.items[random.uintLessThan(usize, nodes.items.len)];
                if (doc.get(parent).?.kind == .text or doc.isAncestor(id, parent)) continue;
                var next = doc.get(parent).?.first_child;
                for (0..random.uintLessThan(usize, 4)) |_| if (next != none) {
                    next = doc.get(next).?.next_sibling;
                };
                if (next == id) continue;
                if (n.parent != none) {
                    Plain.remove(&plain, &doc, id);
                    _ = try doc.removeChild(n.parent, id);
                }
                Plain.insert(&plain, parent, if (next == none) rt.range.lengthOf(doc.nodes, parent) else Plain.indexOf(&doc, next));
                try doc.insertBefore(parent, id, next);
            },
            4 => if (n.parent != none) {
                Plain.remove(&plain, &doc, id);
                _ = try doc.removeChild(n.parent, id);
            },
            5, 6 => if (n.kind == .text) {
                const length: u32 = @intCast(n.text.len);
                const offset = random.uintAtMost(u32, length);
                const count = random.uintAtMost(u32, length - offset);
                const new = ("abcdefgh")[0..random.uintAtMost(usize, 8)];
                Plain.replace(&plain, id, offset, count, @intCast(new.len));
                try doc.replaceData(id, offset, count, new);
            },
            else => if (n.kind == .text and n.parent != none) {
                const offset = random.uintAtMost(u32, @as(u32, @intCast(n.text.len)));
                const index = Plain.indexOf(&doc, id);
                const rest = try doc.splitText(id, offset);
                Plain.insert(&plain, n.parent, index + 1);
                for (&plain) |*own| for (&own.points) |*point| {
                    if (point.node == id and point.offset > offset) point.* = .{ .node = rest, .offset = point.offset - offset };
                    if (point.node == n.parent and point.offset == index + 1) point.offset += 1;
                };
                // And together again, which brings every point back.
                if (random.boolean()) {
                    _ = try doc.joinTexts(id);
                    for (ranges, &plain) |range, *own| own.points = .{
                        .{ .node = range.startContainer(), .offset = range.startOffset() },
                        .{ .node = range.endContainer(), .offset = range.endOffset() },
                    };
                } else try nodes.append(a, rest);
            },
        }
        if (round % 3 != 0) continue;
        for (ranges, plain) |range, own| {
            try testing.expectEqual(own.points[0], Plain.Point{ .node = range.startContainer(), .offset = range.startOffset() });
            try testing.expectEqual(own.points[1], Plain.Point{ .node = range.endContainer(), .offset = range.endOffset() });
        }
    }
}

test "joined texts take the points in and between them" {
    var doc = try rt.Dom.loadHtml(testing.allocator, "<p id=p></p>", .{});
    defer doc.deinit();
    const p = doc.getElementById("p").?;
    var texts: [3]NodeId = undefined;
    for (&texts, [_][]const u8{ "ab", "cde", "f" }) |*id, text| {
        id.* = try doc.createTextNode(text);
        try doc.appendChild(p, id.*);
    }
    const inside = try doc.createRange();
    defer inside.release();
    try inside.setStart(texts[1], 1);
    try inside.setEnd(texts[2], 1);
    const between = try doc.createRange();
    defer between.release();
    try between.setStart(p, 1);
    try between.setEnd(p, 2);
    const around = try doc.createRange();
    defer around.release();
    try around.selectNodeContents(p);
    try testing.expectEqual(2, try doc.joinTexts(texts[0]));
    try testing.expectEqualStrings("abcdef", doc.get(texts[0]).?.text);
    try expectRange(inside, texts[0], 3, texts[0], 6);
    try expectRange(between, texts[0], 2, texts[0], 5);
    try expectRange(around, p, 0, p, 1);
}

test "a change costs the same with one range and with thousands elsewhere" {
    var doc = try rt.Dom.initEmpty(testing.allocator, .{});
    defer doc.deinit();
    const top = try doc.createElement("div");
    try doc.appendChild(doc.root, top);
    const still = try doc.createElement("p");
    const busy = try doc.createElement("p");
    try doc.appendChild(top, still);
    try doc.appendChild(top, busy);
    for (0..100) |_| try doc.appendChild(still, try doc.createElement("i"));

    var ranges: std.ArrayList(*Range) = .empty;
    defer ranges.deinit(testing.allocator);
    defer for (ranges.items) |range| range.release();
    var costs: [2]usize = undefined;
    for (&costs, [_]usize{ 1, 5000 }) |*cost, count| {
        while (ranges.items.len < count) {
            const range = try doc.createRange();
            try ranges.append(testing.allocator, range);
            try range.setStart(still, @intCast(ranges.items.len % 100));
        }
        doc.nodes.observer_steps = 0;
        for (0..500) |_| {
            const child = try doc.createElement("b");
            try doc.appendChild(child, try doc.createTextNode("text"));
            try doc.insertBefore(busy, child, doc.get(busy).?.first_child);
            _ = try doc.removeChild(busy, child);
        }
        cost.* = doc.nodes.observer_steps;
    }
    try testing.expectEqual(costs[0], costs[1]);
}

test "nodes that a range is in stay, and the range can outlive the document" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    const range = try doc.createRange();
    defer range.release();
    const apart = try doc.createElement("div");
    const other = try doc.createElement("div");
    try range.selectNodeContents(apart);
    _ = doc.freeUnkept();
    try testing.expect(doc.get(apart) != null);
    try testing.expect(doc.get(other) == null);
    doc.deinit();
    try testing.expect(range.nodes == null);
}

test "joining texts moves each point once, however many texts there are" {
    var looks: [2]usize = undefined;
    for (&looks, [_]u32{ 500, 1000 }) |*seen, count| {
        var doc = try rt.Dom.initEmpty(testing.allocator, .{});
        defer doc.deinit();
        const top = try doc.createElement("p");
        try doc.appendChild(doc.root, top);
        var ranges: std.ArrayList(*Range) = .empty;
        defer ranges.deinit(testing.allocator);
        defer for (ranges.items) |range| range.release();
        // Each from the middle of a text to the point behind it.
        for (0..count) |_| {
            const text = try doc.createTextNode("ab");
            try doc.appendChild(top, text);
            const range = try doc.createRange();
            try ranges.append(testing.allocator, range);
            try range.setStart(text, 1);
            try range.setEndAfter(text);
        }
        const first = doc.get(top).?.first_child;
        doc.nodes.ranges.looks = 0;
        try testing.expectEqual(count - 1, try doc.joinTexts(first));
        seen.* = doc.nodes.ranges.looks;
        for (ranges.items[0 .. count - 1], 0..) |range, i| {
            const offset: u32 = @intCast(2 * i);
            try expectRange(range, first, offset + 1, first, offset + 2);
        }
        try expectRange(ranges.items[count - 1], first, 2 * count - 1, top, 1);
        try testing.expect(seen.* <= 8 * count);
    }
    try testing.expect(looks[1] <= 3 * looks[0]);
}

test "a child that is replaced with itself goes and comes back" {
    var doc = try rt.Dom.loadHtml(testing.allocator, two_lines, .{});
    defer doc.deinit();
    const box = doc.getElementById("box").?;
    const p1 = doc.getElementById("p1").?;
    const p2 = doc.getElementById("p2").?;
    for ([_]NodeId{ p1, p2 }, 0..) |child, index| {
        const r = try doc.createRange();
        defer r.release();
        try r.selectNodeContents(childAt(&doc, child, 0));
        try testing.expectEqual(child, try doc.replaceChild(box, child, child));
        try expectRange(r, box, @intCast(index), box, @intCast(index));
        try testing.expectEqual(p1, childAt(&doc, box, 0));
        try testing.expectEqual(p2, childAt(&doc, box, 1));
        try testing.expectEqual(p2, doc.get(box).?.last_child);
    }
}
