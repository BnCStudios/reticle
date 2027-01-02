//! CSS 2.1 section 9.2.1.1. Block flow already treats each consecutive run
//! of inline children as an anonymous block. Lift intervening blocks to that
//! level, keeping the DOM and its computed inheritance intact.
const std = @import("std");
const layout = @import("layout");
const Page = @import("page.zig").PageContext;
const Id = layout.NodeId;
const Node = layout.LayoutNode;
const Error = @import("page.zig").RenderError;

fn inFlow(n: *const Node) bool {
    return n.style.display != .none and n.style.position != .absolute and n.style.position != .fixed and n.style.float == .none;
}

fn wrapper(n: *const Node) bool {
    return n.kind == .element and n.style.display == .inline_flow and inFlow(n);
}

fn block(n: *const Node) bool {
    return n.kind != .text and inFlow(n) and n.style.display != .inline_flow and !n.style.isInlineAtomic();
}

pub fn normalize(page: *Page, scratch: std.mem.Allocator) Error!void {
    const nodes = page.tree.nodes.items;
    var marked: []bool = &.{};
    for (nodes) |*n| {
        if (n.parent == layout.invalid_node or !wrapper(&nodes[n.parent]) or !block(n)) continue;
        if (marked.len == 0) {
            marked = try scratch.alloc(bool, nodes.len);
            @memset(marked, false);
        }
        // Stop at the first shared ancestor. Each edge is marked at most once.
        var id = n.parent;
        while (id != layout.invalid_node and !marked[id]) {
            marked[id] = true;
            if (!wrapper(&nodes[id])) break;
            id = nodes[id].parent;
        }
    }
    for (marked, 0..) |needed, index| {
        if (!needed or wrapper(&page.tree.nodes.items[index])) continue;
        const root: Id = @intCast(index);
        const children = take(page, root);
        for (children) |child| {
            try link(page, root, child);
            if (marked[child] and wrapper(&page.tree.nodes.items[child])) {
                const end = try split(page, marked, root, child);
                try link(page, root, end);
            }
        }
    }
}

fn take(page: *Page, id: Id) []const Id {
    // Child lists live in the tree arena. Detach before appending new nodes.
    const list = &page.tree.nodes.items[id].children;
    const old = list.items;
    list.* = .empty;
    return old;
}

fn link(page: *Page, parent: Id, id: Id) Error!void {
    // Only original descendants and fresh continuations can be linked here.
    try page.tree.nodes.items[parent].children.append(page.tree.child_lists.allocator(), id);
    page.tree.nodes.items[id].parent = parent;
}

/// Return only the last fragment to the caller. Intermediate siblings go
/// straight to root, never through a list copied at every enclosing level.
fn split(page: *Page, marked: []const bool, root: Id, first: Id) Error!Id {
    var current = first;
    for (take(page, first)) |child| {
        const n = &page.tree.nodes.items[child];
        if (wrapper(n) and marked[child]) {
            if (current != first) try link(page, root, current);
            try link(page, current, child);
            const last = try split(page, marked, root, child);
            current = try continueAfter(page, current);
            try link(page, current, last);
        } else if (block(n)) {
            if (current != first) try link(page, root, current);
            try link(page, root, child);
            current = try continueAfter(page, current);
        } else {
            try link(page, current, child);
        }
    }
    return current;
}

fn continueAfter(page: *Page, id: Id) Error!Id {
    const tree = &page.tree;
    const next = try tree.addNode(.element, tree.nodes.items[id].style);
    try @import("box_tree.zig").appendNodeMeta(page, page.layout_to_dom.items[id], page.node_extras.items[id]);
    tree.nodes.items[next].interactive = tree.nodes.items[id].interactive;
    const rtl = tree.nodes.items[id].style.writing.rtl;
    try removeEdge(page, id, !rtl);
    try removeEdge(page, next, rtl);
    return next;
}

fn removeEdge(page: *Page, id: Id, right: bool) Error!void {
    const s = &page.tree.nodes.items[id].style;
    const extra = &page.node_extras.items[id];
    if (s.relative_edges) |original| {
        const edges = try page.text_arena.allocator().create(layout.RelativeEdges);
        edges.* = original.*;
        const side: usize = if (right) 1 else 3;
        edges.margin[side] = .{ .px = 0 };
        edges.padding[side] = .{ .px = 0 };
        s.relative_edges = edges;
    }
    if (right) {
        s.margin.right = 0;
        s.padding.right = 0;
        s.border.right = 0;
        extra.border_widths.right = 0;
    } else {
        s.margin.left = 0;
        s.padding.left = 0;
        s.border.left = 0;
        extra.border_widths.left = 0;
    }
}
