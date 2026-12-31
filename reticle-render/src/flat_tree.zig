//! The tree that a page shows (CSS Scoping, "flat tree"): a host has its shadow tree in it, and a
//! slot what the host has for it. No element is in it twice, so it has no cycles.

const std = @import("std");
const html_mod = @import("html");

const Allocator = std.mem.Allocator;
const Document = html_mod.Document;
const NodeId = html_mod.tree.NodeId;
const none = html_mod.tree.none;

pub const FlatTree = struct {
    /// The shadow roots of the document.
    roots: []const NodeId = &.{},
    /// What is in each slot that was given something, which may be nothing that is shown. Any other
    /// slot shows its own children.
    given: std.AutoHashMapUnmanaged(NodeId, []const NodeId) = .empty,
    /// The slot of each child of a host that has one. The others are not shown.
    slots: std.AutoHashMapUnmanaged(NodeId, NodeId) = .empty,

    /// It lives as long as `arena`, and is only right until the document changes. A slot with the
    /// attribute `filled` was given something, even if that is not in the document.
    pub fn of(arena: Allocator, doc: *const Document, filled: ?[]const u8) Allocator.Error!FlatTree {
        var roots: std.ArrayList(NodeId) = .empty;
        for (doc.nodes.items, 0..) |*n, id| {
            if (n.kind == .shadow_root and n.shadow_host != none) try roots.append(arena, @intCast(id));
        }
        var self: FlatTree = .{ .roots = roots.items };
        for (roots.items) |root| try self.fillSlots(arena, doc, root, filled);
        return self;
    }

    fn fillSlots(self: *FlatTree, arena: Allocator, doc: *const Document, root: NodeId, filled: ?[]const u8) Allocator.Error!void {
        const Place = struct { slot: NodeId, nodes: std.ArrayList(NodeId) = .empty };
        // The first slot with a name gets everything for that name.
        var places: std.StringHashMapUnmanaged(Place) = .empty;
        var cur = doc.get(root).first_child;
        while (cur != none) : (cur = nextIn(doc, root, cur)) {
            if (!std.mem.eql(u8, doc.get(cur).htmlTag(), "slot")) continue;
            const known = try places.getOrPut(arena, doc.getAttr(cur, "name") orelse "");
            if (!known.found_existing) known.value_ptr.* = .{ .slot = cur };
        }
        if (places.count() == 0) return;

        var child = doc.get(doc.get(root).shadow_host).first_child;
        while (child != none) : (child = doc.get(child).next_sibling) {
            const name = switch (doc.get(child).kind) {
                .text => "",
                .element => doc.getAttr(child, "slot") orelse "",
                else => continue,
            };
            const place = places.getPtr(name) orelse continue;
            try place.nodes.append(arena, child);
            try self.slots.put(arena, child, place.slot);
        }
        var all = places.valueIterator();
        while (all.next()) |place| {
            const is_filled = if (filled) |name| doc.hasAttr(place.slot, name) else false;
            if (is_filled or place.nodes.items.len > 0) try self.given.put(arena, place.slot, place.nodes.items);
        }
    }

    /// What a node is in. For what is not shown, that is its parent.
    pub fn parentOf(self: *const FlatTree, doc: *const Document, id: NodeId) NodeId {
        if (self.slots.get(id)) |slot| return slot;
        const parent = doc.get(id).parent;
        if (parent == none or doc.get(parent).kind != .shadow_root) return parent;
        return doc.get(parent).shadow_host;
    }

    pub fn childrenOf(self: *const FlatTree, doc: *const Document, id: NodeId) Children {
        const root = doc.get(id).shadow_root;
        if (root != none) return .{ .doc = doc, .cur = doc.get(root).first_child };
        if (self.given.get(id)) |nodes| return .{ .doc = doc, .given = nodes };
        return .{ .doc = doc, .cur = doc.get(id).first_child };
    }

    pub const Children = struct {
        doc: *const Document,
        cur: NodeId = none,
        given: []const NodeId = &.{},

        pub fn next(self: *Children) ?NodeId {
            if (self.given.len > 0) {
                defer self.given = self.given[1..];
                return self.given[0];
            }
            if (self.cur == none) return null;
            defer self.cur = self.doc.get(self.cur).next_sibling;
            return self.cur;
        }
    };
};

/// The node after `id` in the tree under `root`, without the shadow trees in it.
fn nextIn(doc: *const Document, root: NodeId, id: NodeId) NodeId {
    if (doc.get(id).first_child != none) return doc.get(id).first_child;
    var cur = id;
    while (cur != root) : (cur = doc.get(cur).parent) {
        if (doc.get(cur).next_sibling != none) return doc.get(cur).next_sibling;
    }
    return none;
}

/// The document, the shadow root or the content of a template that a node is in.
pub fn rootOf(doc: *const Document, id: NodeId) NodeId {
    var cur = id;
    while (doc.get(cur).parent != none) cur = doc.get(cur).parent;
    return cur;
}
