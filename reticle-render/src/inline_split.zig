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
        if (page.tree.isFull()) break;
        var path: [layout.box.max_depth + 1]Id = undefined;
        for (take(page, root)) |child| {
            try link(page, root, child);
            if (!marked[child] or !wrapper(&page.tree.nodes.items[child])) continue;
            // Reserve the entire subtree before detaching any of its lists.
            const room = layout.box.max_nodes - page.tree.nodes.items.len;
            if (page.tree.isFull() or required(&page.tree, marked, child, 1) > room) continue;
            path[0] = child;
            try split(page, marked, root, &path, 1);
        }
    }
}

fn required(tree: *const layout.LayoutTree, marked: []const bool, id: Id, depth: usize) usize {
    if (depth > layout.box.max_depth) return layout.box.max_nodes;
    var count: usize = 0;
    for (tree.nodes.items[id].children.items) |child| {
        const n = &tree.nodes.items[child];
        if (block(n)) count += depth else if (marked[child] and wrapper(n)) {
            count += required(tree, marked, child, depth + 1);
        }
    }
    return count;
}

fn take(page: *Page, id: Id) []const Id {
    // Child lists live in the tree arena. Detach before appending new nodes.
    const list = &page.tree.nodes.items[id].children;
    const old = list.items;
    page.tree.nodes.items[id].original_children = old;
    list.* = .empty;
    return old;
}

fn link(page: *Page, parent: Id, id: Id) Error!void {
    // Only original descendants and fresh continuations can be linked here.
    try page.tree.nodes.items[parent].children.append(page.tree.child_lists.allocator(), id);
    page.tree.nodes.items[id].parent = parent;
}

/// Reopen the full stack at every break, outermost first. Work is
/// proportional to the number of input boxes plus the fragments emitted.
fn split(page: *Page, marked: []const bool, root: Id, path: []Id, depth: usize) Error!void {
    for (take(page, path[depth - 1])) |child| {
        const n = &page.tree.nodes.items[child];
        if (block(n)) {
            try link(page, root, child);
            var parent = root;
            for (path[0..depth]) |*part| {
                page.tree.nodes.items[part.*].intervening_block = child;
                part.* = try continueAfter(page, part.*);
                try link(page, parent, part.*);
                parent = part.*;
            }
        } else {
            try link(page, path[depth - 1], child);
            if (marked[child] and wrapper(n)) {
                path[depth] = child;
                try split(page, marked, root, path, depth + 1);
            }
        }
    }
}

fn continueAfter(page: *Page, id: Id) Error!Id {
    const tree = &page.tree;
    const next = try tree.addNode(.element, tree.nodes.items[id].style);
    try @import("box_tree.zig").appendNodeMeta(page, page.layout_to_dom.items[id], page.node_extras.items[id]);
    tree.nodes.items[next].interactive = tree.nodes.items[id].interactive;
    tree.nodes.items[id].next_fragment = next;
    tree.nodes.items[next].is_continuation = true;
    const start: usize = switch (tree.nodes.items[id].style.writing.lineStart()) {
        .top => 0,
        .right => 1,
        .bottom => 2,
        .left => 3,
    };
    try removeEdge(page, id, (start + 2) % 4);
    try removeEdge(page, next, start);
    return next;
}

fn removeEdge(page: *Page, id: Id, side: usize) Error!void {
    const s = &page.tree.nodes.items[id].style;
    const extra = &page.node_extras.items[id];
    if (s.relative_edges) |original| {
        const edges = try page.text_arena.allocator().create(layout.RelativeEdges);
        edges.* = original.*;
        edges.margin[side] = .{ .px = 0 };
        edges.padding[side] = .{ .px = 0 };
        s.relative_edges = edges;
    }
    inline for (.{ "top", "right", "bottom", "left" }, .{ "tl", "tr", "br", "bl" }, .{ "tr", "br", "bl", "tl" }, 0..) |name, a, b, i| {
        if (i == side) {
            @field(s.margin, name) = 0;
            @field(s.padding, name) = 0;
            @field(s.border, name) = 0;
            @field(extra.border_widths, name) = 0;
            @field(extra.corner_radii, a) = .{};
            @field(extra.corner_radii, b) = .{};
        }
    }
    if (extra.corner_radii.isZero()) s.border_radius = 0;
}
