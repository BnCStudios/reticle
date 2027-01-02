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
    /// attribute `filled` was given something, even if that is not in the document. Where it has a
    /// value, the slot gets what has its name, a space and a number for a slot, in the order of these
    /// numbers. Any other slot gets what has its name, in the order of the document.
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
        const Given = struct {
            node: NodeId,
            number: u32,

            fn isBefore(_: void, a: @This(), b: @This()) bool {
                return a.number < b.number;
            }
        };
        const Place = struct { slot: NodeId, is_filled: bool, is_numbered: bool, given: std.ArrayList(Given) = .empty };
        // The first slot with a name gets everything for that name.
        var places: std.StringHashMapUnmanaged(Place) = .empty;
        var cur = doc.get(root).first_child;
        while (cur != none) : (cur = nextIn(doc, root, cur)) {
            if (!std.mem.eql(u8, doc.get(cur).htmlTag(), "slot")) continue;
            const known = try places.getOrPut(arena, doc.getAttr(cur, "name") orelse "");
            if (known.found_existing) continue;
            const mark = if (filled) |name| doc.getAttr(cur, name) else null;
            known.value_ptr.* = .{ .slot = cur, .is_filled = mark != null, .is_numbered = mark != null and mark.?.len > 0 };
        }
        if (places.count() == 0) return;

        var child = doc.get(doc.get(root).shadow_host).first_child;
        while (child != none) : (child = doc.get(child).next_sibling) {
            const name = switch (doc.get(child).kind) {
                .text => "",
                .element => doc.getAttr(child, "slot") orelse "",
                else => continue,
            };
            var number: u32 = 0;
            const place = places.getPtr(name) orelse numbered: {
                const end = std.mem.lastIndexOfScalar(u8, name, ' ') orelse continue;
                const place = places.getPtr(name[0..end]) orelse continue;
                if (!place.is_numbered) continue;
                number = std.fmt.parseInt(u32, name[end + 1 ..], 10) catch continue;
                break :numbered place;
            };
            try place.given.append(arena, .{ .node = child, .number = number });
            try self.slots.put(arena, child, place.slot);
        }
        var all = places.valueIterator();
        while (all.next()) |place| {
            if (!place.is_filled and place.given.items.len == 0) continue;
            if (place.is_numbered) std.mem.sort(Given, place.given.items, {}, Given.isBefore);
            const nodes = try arena.alloc(NodeId, place.given.items.len);
            for (nodes, place.given.items) |*node, given| node.* = given.node;
            try self.given.put(arena, place.slot, nodes);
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
