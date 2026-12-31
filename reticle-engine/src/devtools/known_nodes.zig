//! Which nodes of the document each client has heard of. A client can only use a number that it was
//! told together with the place of the node, so it hears of that first, and later of what changes
//! among the children that it knows.

const std = @import("std");
const devtools_mod = @import("devtools");
const dom_runtime_mod = @import("dom_runtime");
const dom = @import("dom.zig");
const EngineState = @import("../engine/state.zig").EngineState;
const Request = @import("request.zig").Request;
const nodes_mod = @import("nodes.zig");

const Allocator = std.mem.Allocator;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const Writer = devtools_mod.json_rpc.JsonWriter;
const none = dom_runtime_mod.none;

/// Of what one parent gained and lost at once, more than this is told as a new list of children.
const max_steps = 256;

/// A node as the client knows it. Its place can be out of date until `settle`.
const Known = struct {
    parent: NodeId,
    prev: NodeId = none,
    next: NodeId = none,
    first: NodeId = none,
    /// How many children it was said to have, while `has_children` is false.
    count: usize,
    /// Whether the client was told of each child.
    has_children: bool,
    /// In the list of those whose children changed.
    is_changed: bool = false,
    changed_prev: NodeId = none,
    changed_next: NodeId = none,
};

const Tree = struct {
    client: u64,
    nodes: std.AutoHashMapUnmanaged(NodeId, Known) = .empty,
    first_changed: NodeId = none,

    fn at(self: *const Tree, id: NodeId) *Known {
        return self.nodes.getPtr(id).?;
    }

    fn clear(self: *Tree, allocator: Allocator) void {
        self.nodes.clearAndFree(allocator);
        self.first_changed = none;
    }

    fn noteChange(self: *Tree, id: NodeId) void {
        const node = self.nodes.getPtr(id) orelse return;
        if (node.is_changed) return;
        node.is_changed = true;
        node.changed_prev = none;
        node.changed_next = self.first_changed;
        if (self.first_changed != none) self.at(self.first_changed).changed_prev = id;
        self.first_changed = id;
    }

    fn dropChange(self: *Tree, id: NodeId) void {
        const node = self.at(id);
        if (!node.is_changed) return;
        node.is_changed = false;
        if (node.changed_prev != none) self.at(node.changed_prev).changed_next = node.changed_next else self.first_changed = node.changed_next;
        if (node.changed_next != none) self.at(node.changed_next).changed_prev = node.changed_prev;
    }

    /// There has to be room for the node and all below it that the client is told of, see `countOf`.
    fn add(self: *Tree, doc: *const Dom, id: NodeId, parent: NodeId, after: NodeId, depth: usize) void {
        self.nodes.putAssumeCapacityNoClobber(id, .{ .parent = parent, .count = childCount(doc, id), .has_children = depth > 0 });
        if (parent != none) self.link(id, parent, after);
        if (depth > 0) self.addChildren(doc, id, depth);
    }

    fn addChildren(self: *Tree, doc: *const Dom, parent: NodeId, depth: usize) void {
        var last: NodeId = none;
        var child = doc.nodes.at(parent).first_child;
        while (child != none) : (child = doc.nodes.at(child).next_sibling) {
            self.add(doc, child, parent, last, depth - 1);
            last = child;
        }
    }

    fn link(self: *Tree, id: NodeId, parent: NodeId, after: NodeId) void {
        const next = if (after == none) self.at(parent).first else self.at(after).next;
        self.at(id).prev = after;
        self.at(id).next = next;
        if (after == none) self.at(parent).first = id else self.at(after).next = id;
        if (next != none) self.at(next).prev = id;
    }

    /// Forgets a node and all below it.
    fn forget(self: *Tree, id: NodeId) void {
        const gone = self.at(id).*;
        if (gone.prev != none) self.at(gone.prev).next = gone.next else if (gone.parent != none) self.at(gone.parent).first = gone.next;
        if (gone.next != none) self.at(gone.next).prev = gone.prev;
        var cur = id;
        while (true) {
            const node = self.at(cur);
            if (node.first != none) {
                const child = node.first;
                node.first = self.at(child).next;
                cur = child;
                continue;
            }
            const parent = node.parent;
            self.dropChange(cur);
            _ = self.nodes.remove(cur);
            if (cur == id) return;
            cur = parent;
        }
    }

    fn forgetChildren(self: *Tree, id: NodeId) void {
        while (self.at(id).first != none) self.forget(self.at(id).first);
    }
};

pub const KnownNodes = struct {
    /// Of the clients that asked for the document.
    trees: std.ArrayList(Tree) = .empty,

    pub fn deinit(self: *KnownNodes, allocator: Allocator) void {
        self.clear(allocator);
        self.trees.deinit(allocator);
    }

    /// For when the clients are told that the document is another one.
    pub fn clear(self: *KnownNodes, allocator: Allocator) void {
        for (self.trees.items) |*tree| tree.clear(allocator);
        self.trees.clearRetainingCapacity();
    }

    /// The client wants to hear nothing more of the document.
    pub fn drop(self: *KnownNodes, allocator: Allocator, client: u64) void {
        for (self.trees.items, 0..) |*tree, i| if (tree.client == client) {
            tree.clear(allocator);
            _ = self.trees.swapRemove(i);
            return;
        };
    }

    fn find(self: *const KnownNodes, client: u64) ?*Tree {
        for (self.trees.items) |*tree| if (tree.client == client) return tree;
        return null;
    }

    /// The document calls it for each parent whose children change.
    fn noteChange(ctx: *anyopaque, parent: NodeId) void {
        const self: *KnownNodes = @ptrCast(@alignCast(ctx));
        for (self.trees.items) |*tree| tree.noteChange(parent);
    }
};

fn childCount(doc: *const Dom, id: NodeId) usize {
    var count: usize = 0;
    var child = doc.nodes.at(id).first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) count += 1;
    return count;
}

/// How many nodes a client is told of with this one.
fn countOf(doc: *const Dom, id: NodeId, depth: usize) usize {
    if (depth == 0) return 1;
    var count: usize = 1;
    var child = doc.nodes.at(id).first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) count += countOf(doc, child, depth - 1);
    return count;
}

fn reserve(st: *EngineState, tree: *Tree, count: usize) !void {
    const more = std.math.cast(u32, count) orelse return error.OutOfMemory;
    try tree.nodes.ensureUnusedCapacity(st.devtools.allocator, more);
}

/// The client that is asking gets the document anew, from its root down to `depth`.
pub fn begin(st: *EngineState, depth: usize) !void {
    const known = &st.devtools.known_nodes;
    const tree = known.find(st.devtools.client) orelse added: {
        const added = try known.trees.addOne(st.devtools.allocator);
        added.* = .{ .client = st.devtools.client };
        break :added added;
    };
    tree.clear(st.devtools.allocator);
    st.dom.nodes.watcher = .{ .ctx = known, .childrenChanged = KnownNodes.noteChange };
    if (st.dom.root == none) return;
    try reserve(st, tree, countOf(&st.dom, st.dom.root, depth));
    tree.add(&st.dom, st.dom.root, none, none, depth);
}

/// Before the client that is asking gets the number of a node. One that never asked for the document
/// has no place for it, and neither has a node outside of that.
pub fn introduce(st: *EngineState, id: NodeId) !void {
    const tree = st.devtools.known_nodes.find(st.devtools.client) orelse return;
    try settle(st, tree);
    const allocator = st.devtools.allocator;
    var path: std.ArrayList(NodeId) = .empty;
    defer path.deinit(allocator);
    var parent = id;
    while (!tree.nodes.contains(parent)) {
        try path.append(allocator, parent);
        parent = (st.dom.get(parent) orelse return).parent;
        if (parent == none) return;
    }
    while (path.pop()) |child| : (parent = child) try sendChildren(st, tree, parent, 1);
}

/// Tells the clients of one parent whose children changed. False when there is none.
pub fn settleOne(st: *EngineState) !bool {
    for (st.devtools.known_nodes.trees.items) |*tree| if (tree.first_changed != none) {
        try settleParent(st, tree, tree.first_changed);
        return true;
    };
    return false;
}

fn settle(st: *EngineState, tree: *Tree) !void {
    while (tree.first_changed != none) try settleParent(st, tree, tree.first_changed);
}

/// After an error the rest is still to be told.
fn settleParent(st: *EngineState, tree: *Tree, parent: NodeId) !void {
    const doc = &st.dom;
    const node = doc.get(parent) orelse return tree.dropChange(parent);
    if (!tree.at(parent).has_children) {
        const count = childCount(doc, parent);
        if (count != tree.at(parent).count) try send(st, tree, "DOM.childNodeCountUpdated", .{ .nodeId = st.devtools.numberOf(parent), .childNodeCount = count });
        tree.at(parent).count = count;
        return tree.dropChange(parent);
    }
    var steps: usize = 0;
    var known = tree.at(parent).first;
    while (known != none) {
        const next = tree.at(known).next;
        const is_here = if (doc.get(known)) |child| child.parent == parent else false;
        if (!is_here) {
            if (steps == max_steps) return replaceChildren(st, tree, parent);
            steps += 1;
            try sendRemoval(st, tree, known);
        }
        known = next;
    }
    known = tree.at(parent).first;
    var last: NodeId = none;
    var child = node.first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) {
        defer last = child;
        if (child == known) {
            known = tree.at(known).next;
            continue;
        }
        if (steps == max_steps) return replaceChildren(st, tree, parent);
        steps += 1;
        if (!try sendAway(st, tree, parent, child)) return;
        try sendInsertion(st, tree, parent, last, child);
    }
    tree.dropChange(parent);
}

fn replaceChildren(st: *EngineState, tree: *Tree, parent: NodeId) !void {
    var child = st.dom.nodes.at(parent).first_child;
    while (child != none) : (child = st.dom.nodes.at(child).next_sibling) {
        // Its own ones go with the old list.
        if (tree.nodes.getPtr(child)) |known| if (known.parent == parent) continue;
        if (!try sendAway(st, tree, parent, child)) return;
    }
    try sendChildren(st, tree, parent, 1);
    tree.dropChange(parent);
}

/// Takes a child of `parent` away from where the client knows it. False when `parent` was below it
/// there and is gone too: it comes again with its own new place.
fn sendAway(st: *EngineState, tree: *Tree, parent: NodeId, child: NodeId) !bool {
    if (!tree.nodes.contains(child)) return true;
    try sendRemoval(st, tree, child);
    return tree.nodes.contains(parent);
}

fn sendRemoval(st: *EngineState, tree: *Tree, id: NodeId) !void {
    try send(st, tree, "DOM.childNodeRemoved", .{ .parentNodeId = st.devtools.numberOf(tree.at(id).parent), .nodeId = st.devtools.numberOf(id) });
    tree.forget(id);
}

fn sendInsertion(st: *EngineState, tree: *Tree, parent: NodeId, after: NodeId, id: NodeId) !void {
    try reserve(st, tree, 1);
    var w: Writer = .init(st.devtools.allocator);
    defer w.deinit();
    try w.buf.print(w.allocator, "{{\"parentNodeId\":{d},\"previousNodeId\":{d},\"node\":", .{ st.devtools.numberOf(parent), if (after == none) 0 else st.devtools.numberOf(after) });
    try dom.writeDomNodeJson(&st.dom, &w, id, 0, 0, st.devtools.first_node, .known);
    try w.byte('}');
    try st.devtools.events.pushFor(tree.client, "DOM.childNodeInserted", w.buf.items);
    tree.add(&st.dom, id, parent, after, 0);
}

/// Sends all children of a node, down to `depth`.
fn sendChildren(st: *EngineState, tree: *Tree, parent: NodeId, depth: usize) !void {
    const doc = &st.dom;
    try reserve(st, tree, countOf(doc, parent, depth));
    var w: Writer = .init(st.devtools.allocator);
    defer w.deinit();
    try w.buf.print(w.allocator, "{{\"parentId\":{d},\"nodes\":[", .{st.devtools.numberOf(parent)});
    var child = doc.nodes.at(parent).first_child;
    var is_first = true;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) {
        if (!is_first) try w.byte(',');
        is_first = false;
        try dom.writeDomNodeJson(doc, &w, child, 0, depth - 1, st.devtools.first_node, .known);
    }
    try w.raw("]}");
    try st.devtools.events.pushFor(tree.client, "DOM.setChildNodes", w.buf.items);
    tree.forgetChildren(parent);
    tree.at(parent).has_children = true;
    tree.addChildren(doc, parent, depth);
}

fn send(st: *EngineState, tree: *const Tree, method: []const u8, params: anytype) !void {
    const text = try std.json.Stringify.valueAlloc(st.devtools.allocator, params, .{});
    defer st.devtools.allocator.free(text);
    try st.devtools.events.pushFor(tree.client, method, text);
}

/// Sends what is not known yet of the nodes below one, down to `depth`.
fn reveal(st: *EngineState, tree: *Tree, parent: NodeId, depth: usize) !void {
    if (!tree.at(parent).has_children) return sendChildren(st, tree, parent, depth);
    if (depth == 1) return;
    var child = st.dom.nodes.at(parent).first_child;
    while (child != none) : (child = st.dom.nodes.at(child).next_sibling) try reveal(st, tree, child, depth - 1);
}

/// `DOM.requestChildNodes`.
pub fn requestChildren(it: Request) ![]u8 {
    const st = it.engine.state;
    const asked = it.int("depth") orelse 1;
    if (asked == 0 or asked < -1) return it.refuse("Please provide a positive integer as a depth or -1 for entire subtree");
    const node = switch (nodes_mod.nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    const tree = st.devtools.known_nodes.find(st.devtools.client) orelse return it.refuse("Could not find node with given id");
    try settle(st, tree);
    if (!tree.nodes.contains(node)) return it.refuse("Could not find node with given id");
    const deepest: usize = st.dom.limits.max_depth;
    try reveal(st, tree, node, if (asked < 0) deepest else @min(std.math.cast(usize, asked) orelse deepest, deepest));
    return it.done();
}

/// `DOM.requestNode`.
pub fn requestNode(it: Request) ![]u8 {
    const st = it.engine.state;
    if (it.string("objectId") == null) return it.invalid("objectId: a string is required");
    if (st.devtools.known_nodes.find(st.devtools.client) == null) return it.refuse("Document needs to be requested first");
    const node = switch (nodes_mod.nodeOf(it)) {
        .node => |node| node,
        .wrong => |why| return it.refuse(why),
    };
    try introduce(st, node);
    return it.answer(.{ .nodeId = st.devtools.numberOf(node) });
}

/// `DOM.pushNodesByBackendIdsToFrontend`.
pub fn pushNodes(it: Request) ![]u8 {
    const st = it.engine.state;
    const wrong = "backendNodeIds: an array of integers is required";
    const given = (if (it.params) |params| params.get("backendNodeIds") else null) orelse return it.invalid(wrong);
    if (given != .array) return it.invalid(wrong);
    if (st.devtools.known_nodes.find(st.devtools.client) == null) return it.refuse("Document needs to be requested first");
    const out = try it.allocator.alloc(u64, given.array.items.len);
    defer it.allocator.free(out);
    for (given.array.items, out) |item, *id| {
        if (item != .integer) return it.invalid(wrong);
        id.* = 0;
        const node = st.devtools.nodeAt(item.integer) orelse continue;
        if (st.dom.get(node) == null) continue;
        try introduce(st, node);
        id.* = st.devtools.numberOf(node);
    }
    return it.answer(.{ .nodeIds = out });
}
