const std = @import("std");
const rt = @import("dom_runtime");
const changed_styles_tests = @import("changed_styles_tests.zig");

const expectChangedStyles = changed_styles_tests.expectChangedStyles;

test "ShadowRoot attachShadow open/closed, scoped selectors, and default/named/flattened slots" {
    const html =
        \\<html><body>
        \\  <my-card id="card">
        \\    <span id="title" slot="header">Title</span>
        \\    <p id="body1">Body 1</p>
        \\    <!--comment not slottable-->
        \\    <p id="body2">Body 2</p>
        \\  </my-card>
        \\  <div id="closed-host"><span id="c-child">Hi</span></div>
        \\  <input id="bad-host" type="text">
        \\</body></html>
    ;
    var doc = try rt.Dom.loadHtml(std.testing.allocator, html, .{});
    defer doc.deinit();

    const card = doc.getElementById("card").?;
    const title = doc.getElementById("title").?;
    const body1 = doc.getElementById("body1").?;
    const body2 = doc.getElementById("body2").?;
    const closed_host = doc.getElementById("closed-host").?;
    const c_child = doc.getElementById("c-child").?;
    const bad_host = doc.getElementById("bad-host").?;

    // Invalid host & duplicate shadow root rejected.
    try std.testing.expectError(error.NotSupportedError, doc.attachShadow(bad_host, .open));
    const sr = try doc.attachShadow(card, .open);
    try std.testing.expectError(error.NotSupportedError, doc.attachShadow(card, .open));

    try std.testing.expect(doc.isShadowRoot(sr));
    try std.testing.expectEqual(@as(u16, 11), doc.get(sr).?.nodeType());
    try std.testing.expectEqual(rt.ExtendedNodeKind.shadow_root, doc.get(sr).?.extendedKind());
    try std.testing.expectEqual(@as(?rt.NodeId, sr), doc.shadowRoot(card));
    try std.testing.expectEqual(@as(?rt.NodeId, card), doc.shadowHost(sr));

    // Build shadow tree: <div class="inner"><slot name="header"></slot><slot name="header"></slot><slot><em id="fb">fallback</em></slot><slot name="empty"><b id="fb2">empty-fb</b></slot></div>
    const inner = try doc.createElement("div");
    try doc.setAttribute(inner, "class", "inner");
    try doc.setAttribute(inner, "id", "shadow-only");
    const hdr_slot = try doc.createElement("slot");
    try doc.setAttribute(hdr_slot, "name", "header");
    const dup_hdr_slot = try doc.createElement("slot");
    try doc.setAttribute(dup_hdr_slot, "name", "header");
    const def_slot = try doc.createElement("slot");
    const empty_slot = try doc.createElement("slot");
    try doc.setAttribute(empty_slot, "name", "empty");
    const fb2 = try doc.createElement("b");
    try doc.appendChild(empty_slot, fb2);

    try doc.appendChild(inner, hdr_slot);
    try doc.appendChild(inner, dup_hdr_slot);
    try doc.appendChild(inner, def_slot);
    try doc.appendChild(inner, empty_slot);
    try doc.appendChild(sr, inner);

    // Scoped selector isolation: light DOM cannot see #shadow-only; ShadowRoot sees it.
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.getElementById("shadow-only"));
    try std.testing.expectEqual(@as(?rt.NodeId, null), try doc.querySelector(std.testing.allocator, ".inner"));
    try std.testing.expectEqual(@as(?rt.NodeId, inner), try doc.querySelectorIn(std.testing.allocator, sr, "div.inner"));
    const shadow_slots = try doc.querySelectorAllIn(std.testing.allocator, sr, "slot");
    defer std.testing.allocator.free(shadow_slots);
    try std.testing.expectEqual(@as(usize, 4), shadow_slots.len);

    // Slot assignment: named, duplicate-named, default, and fallback flatten.
    try std.testing.expectEqual(@as(?rt.NodeId, hdr_slot), doc.assignedSlot(title));
    try std.testing.expectEqual(@as(?rt.NodeId, def_slot), doc.assignedSlot(body1));

    const hdr_elems = try doc.assignedElements(std.testing.allocator, hdr_slot, .{});
    defer std.testing.allocator.free(hdr_elems);
    try std.testing.expectEqualSlices(rt.NodeId, &.{title}, hdr_elems);

    const dup_elems = try doc.assignedElements(std.testing.allocator, dup_hdr_slot, .{});
    defer std.testing.allocator.free(dup_elems);
    try std.testing.expectEqual(@as(usize, 0), dup_elems.len);

    const def_elems = try doc.assignedElements(std.testing.allocator, def_slot, .{});
    defer std.testing.allocator.free(def_elems);
    try std.testing.expectEqualSlices(rt.NodeId, &.{ body1, body2 }, def_elems);

    const empty_direct = try doc.assignedNodes(std.testing.allocator, empty_slot, .{ .flatten = false });
    defer std.testing.allocator.free(empty_direct);
    try std.testing.expectEqual(@as(usize, 0), empty_direct.len);

    const empty_flat = try doc.assignedElements(std.testing.allocator, empty_slot, .{ .flatten = true });
    defer std.testing.allocator.free(empty_flat);
    try std.testing.expectEqualSlices(rt.NodeId, &.{fb2}, empty_flat);

    // Closed shadow root hides shadowRoot() and assignedSlot() from public API.
    const csr = try doc.attachShadow(closed_host, .closed);
    const c_slot = try doc.createElement("slot");
    try doc.appendChild(csr, c_slot);
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.shadowRoot(closed_host));
    try std.testing.expectEqual(@as(?rt.NodeId, csr), doc.internalShadowRoot(closed_host));
    try std.testing.expectEqual(@as(?rt.NodeId, null), doc.assignedSlot(c_child));
}

/// The links between all nodes and the generation, to compare a document before and after.
pub fn treeState(dom: *const rt.Dom) !u64 {
    var hash = std.hash.Wyhash.init(dom.generation);
    var all = dom.nodes.iterator();
    while (all.next()) |entry| {
        const n = entry.node;
        const links = [_]rt.NodeId{ n.parent, n.first_child, n.last_child, n.prev_sibling, n.next_sibling, n.shadow_host, n.shadow_root };
        hash.update(std.mem.asBytes(&links));
    }
    return hash.final();
}

test "a host and its ancestors cannot go into its shadow tree" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><div id=\"w\"><div id=\"d\"><b id=\"b\"></b></div></div></body>", .{});
    defer dom.deinit();
    const w = dom.getElementById("w").?;
    const d = dom.getElementById("d").?;
    const outer = try dom.attachShadow(d, .open);
    const in_outer = try dom.createElement("div");
    try dom.appendChild(outer, in_outer);
    const inner = try dom.attachShadow(in_outer, .closed);
    const in_inner = try dom.createElement("p");
    try dom.appendChild(inner, in_inner);

    // Into the shadow root itself, through a second one, and below an element of it.
    for ([_][2]rt.NodeId{ .{ outer, in_outer }, .{ inner, in_inner }, .{ in_outer, rt.none }, .{ in_inner, rt.none } }) |place| {
        const parent, const child = place;
        for ([_]rt.NodeId{ d, w }) |node| {
            const before = try treeState(&dom);
            try std.testing.expectError(error.HierarchyRequestError, dom.appendChild(parent, node));
            if (child != rt.none) {
                try std.testing.expectError(error.HierarchyRequestError, dom.insertBefore(parent, node, child));
                try std.testing.expectError(error.HierarchyRequestError, dom.replaceChild(parent, node, child));
            }
            if (dom.get(parent).?.kind == .element) {
                try std.testing.expectError(error.HierarchyRequestError, dom.insertAdjacentElement(parent, .afterbegin, node));
            }
            try std.testing.expectEqual(before, try treeState(&dom));
        }
    }

    // In a fragment, which then keeps its nodes.
    _ = try dom.removeChild(w, d);
    const fragment = try dom.createDocumentFragment();
    try dom.appendChild(fragment, try dom.createElement("i"));
    try dom.appendChild(fragment, d);
    const before = try treeState(&dom);
    for ([_][2]rt.NodeId{ .{ outer, in_outer }, .{ inner, in_inner } }) |place| {
        const parent, const child = place;
        try std.testing.expectError(error.HierarchyRequestError, dom.appendChild(parent, fragment));
        try std.testing.expectError(error.HierarchyRequestError, dom.insertBefore(parent, fragment, child));
        try std.testing.expectError(error.HierarchyRequestError, dom.replaceChild(parent, fragment, child));
    }
    try std.testing.expectEqual(before, try treeState(&dom));

    // What is not above the host may go in.
    try dom.appendChild(inner, dom.get(d).?.first_child);
    try dom.appendChild(outer, w);
    try std.testing.expectEqual(fragment, dom.getRootNode(w, .{ .composed = true }));
}

pub fn countEvent(ctx: ?*anyopaque, _: *rt.Event, _: *rt.Dom) void {
    const count: *usize = @ptrCast(@alignCast(ctx.?));
    count.* += 1;
}

test "shadow trees count toward the nesting limit, and every walk reaches the deepest node" {
    const allocator = std.testing.allocator;
    var dom = try rt.Dom.loadHtml(allocator, "<body></body>", .{});
    defer dom.deinit();
    const max = dom.limits.max_depth;

    // The body is 2 below the document. Each step adds a host and its shadow root.
    var parent = dom.body_id;
    var depth: usize = 2;
    while (depth + 2 <= max) : (depth += 2) {
        const host = try dom.createElement("div");
        try dom.appendChild(parent, host);
        parent = try dom.attachShadow(host, .open);
        dom.getMut(parent).?.shadow_clonable = true;
    }
    try std.testing.expectEqual(max, depth);
    const style = try dom.createElement("style");
    const before = try treeState(&dom);
    try std.testing.expectError(error.NestingLimitExceeded, dom.appendChild(parent, style));
    try std.testing.expectEqual(before, try treeState(&dom));

    // A style takes the place of the deepest shadow root, and a host there cannot have one.
    const last_host = dom.get(parent).?.shadow_host;
    const above = dom.get(last_host).?.parent;
    _ = try dom.removeChild(above, last_host);
    const host = try dom.createElement("div");
    try dom.appendChild(above, host);
    const bottom = try dom.createElement("div");
    try dom.appendChild(host, bottom);
    try std.testing.expectError(error.NestingLimitExceeded, dom.attachShadow(bottom, .open));
    _ = try dom.removeChild(host, bottom);
    try dom.appendChild(host, style);
    try dom.setAttribute(style, "id", "s");
    try std.testing.expect(dom.isConnected(style));

    // The whole chain moves: its styles are noted, an event gets to the document, it can be copied.
    try expectChangedStyles(&dom, "s");
    const first_host = dom.get(dom.body_id).?.first_child;
    try dom.appendChild(dom.body_id, first_host);
    try expectChangedStyles(&dom, "s");
    var events = rt.EventDispatcher.init(allocator, 8);
    defer events.deinit();
    var count: usize = 0;
    _ = try events.addEventListener(dom.root, "ping", countEvent, &count, .{});
    var event = rt.Event{ .type_name = "ping", .bubbles = true, .composed = true };
    _ = try events.dispatch(&dom, style, &event);
    try std.testing.expectEqual(@as(usize, 1), count);
    _ = try dom.cloneNode(first_host, true);
}

test "shadow trees nested from the inside out are refused at the limit" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body></body>", .{});
    defer dom.deinit();
    var inner = try dom.createElement("div");
    for (0..20_000) |_| {
        const host = try dom.createElement("div");
        const root = try dom.attachShadow(host, .open);
        const before = try treeState(&dom);
        dom.appendChild(root, inner) catch |err| {
            try std.testing.expectEqual(error.NestingLimitExceeded, err);
            try std.testing.expectEqual(before, try treeState(&dom));
            break;
        };
        inner = host;
    } else return error.TestUnexpectedResult;
}

test "nested slots are flattened to the last one" {
    var dom = try rt.Dom.loadHtml(std.testing.allocator, "<body><div id=\"h\"></div></body>", .{});
    defer dom.deinit();
    const first = try dom.createElement("slot");
    try dom.appendChild(try dom.attachShadow(dom.getElementById("h").?, .open), first);
    var slot = first;
    for (0..100) |_| {
        const next = try dom.createElement("slot");
        try dom.appendChild(slot, next);
        slot = next;
    }
    const text = try dom.createTextNode("x");
    try dom.appendChild(slot, text);
    const nodes = try dom.assignedNodes(std.testing.allocator, first, .{ .flatten = true });
    defer std.testing.allocator.free(nodes);
    try std.testing.expectEqualSlices(rt.NodeId, &.{text}, nodes);
}

test "a slot of a root that is assigned by hand has what it was given, and nothing by name" {
    const a = std.testing.allocator;
    var doc = try rt.Dom.loadHtml(a, "<body><div id=h>t<b id=b></b><i id=i slot=x></i></div></body>", .{});
    defer doc.deinit();
    const host = doc.getElementById("h").?;
    const root = try doc.attachShadowWith(host, .{ .slot_assignment = .manual });
    const first = try doc.createElement("slot");
    const second = try doc.createElement("slot");
    try doc.setAttribute(second, "name", "x");
    try doc.appendChild(root, first);
    try doc.appendChild(root, second);
    const text = doc.get(host).?.first_child;
    const b = doc.getElementById("b").?;
    const i = doc.getElementById("i").?;
    const expect = struct {
        fn expect(dom: *const rt.Dom, slot: rt.NodeId, wanted: []const rt.NodeId) !void {
            const nodes = try dom.assignedNodes(a, slot, .{});
            defer a.free(nodes);
            try std.testing.expectEqualSlices(rt.NodeId, wanted, nodes);
            for (nodes) |id| try std.testing.expectEqual(slot, dom.assignedSlot(id).?);
        }
    }.expect;

    try expect(&doc, first, &.{});
    try expect(&doc, second, &.{});
    for ([_]rt.NodeId{ text, b, i }) |id| try std.testing.expectEqual(null, doc.assignedSlot(id));

    const before = doc.generation;
    try rt.shadow.assign(&doc, first, &.{ i, text, b, i });
    try std.testing.expect(doc.generation != before);
    try expect(&doc, first, &.{ i, text, b });
    try rt.shadow.assign(&doc, second, &.{ b, text });
    try expect(&doc, first, &.{i});
    try expect(&doc, second, &.{ b, text });
    try std.testing.expectEqual(host, rt.shadow.flatParent(&doc, first));
    try std.testing.expectEqual(second, rt.shadow.flatParent(&doc, b));

    // Nodes that are freed, and a slot that is, leave nothing behind.
    _ = try doc.removeChild(host, b);
    _ = try doc.removeChild(root, first);
    _ = doc.freeUnkept();
    try std.testing.expectEqual(null, doc.get(b));
    try std.testing.expectEqual(null, doc.assignedSlot(i));
    try expect(&doc, second, &.{text});
    try rt.shadow.assign(&doc, second, &.{i});
    try expect(&doc, second, &.{i});
    try std.testing.expectEqual(null, doc.assignedSlot(text));
}
