//! Why a node cannot be put into another one: the "ensure pre-insert validity" steps of the DOM
//! standard, told apart as far as scripts see a difference.

const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const node_position = @import("node_position.zig");

const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

pub const Obstacle = union(enum) {
    /// The parent is a node without children.
    no_parent,
    /// The new node is the parent or contains it.
    contains_parent,
    /// The node before which the new one goes, or the one that leaves for it, is not in the parent.
    no_place,
    /// This node cannot be a child of that parent, whatever else is in it.
    wrong_kind: NodeId,
    second_element,
    second_doctype,
    doctype_after_element,
    element_before_doctype,
};

/// What keeps `child` out of `parent` before `next`, or `none` for its end. `replaced` leaves the
/// parent for it. A wrong order counts before one too many, as in Chrome.
pub fn obstacle(self: *const Dom, parent: NodeId, child: NodeId, next: NodeId, replaced: NodeId) ?Obstacle {
    return obstacleOf(self, parent, &.{child}, next, replaced);
}

/// The same for several nodes that go there one after the other.
pub fn obstacleOf(self: *const Dom, parent: NodeId, new: []const NodeId, next: NodeId, replaced: NodeId) ?Obstacle {
    const p = self.get(parent) orelse return .no_parent;
    if (p.kind != .document and p.kind != .element) return .no_parent;
    for (new) |id| if (node_position.isHostIncludingAncestor(self, id, parent)) return .contains_parent;
    for ([_]NodeId{ next, replaced }) |id| if (self.get(id)) |place| if (place.parent != parent) return .no_place;
    if (p.extendedKind() == .document) return Root.obstacleOf(self, p, new, next, replaced);
    for (new) |id| switch ((self.get(id) orelse return .no_parent).extendedKind()) {
        .document, .doctype => return .{ .wrong_kind = id },
        else => {},
    };
    return null;
}

/// What a document has around the place where nodes go. It can have one doctype and after that one
/// element, and no text.
const Root = struct {
    element_before: bool = false,
    element_after: bool = false,
    doctype_before: bool = false,
    doctype_after: bool = false,

    fn obstacleOf(self: *const Dom, document: *const Node, new: []const NodeId, next: NodeId, replaced: NodeId) ?Obstacle {
        var root: Root = .{};
        var cur = document.first_child;
        var before = true;
        while (self.get(cur)) |n| : (cur = n.next_sibling) {
            if (cur == next) before = false;
            if (n.kind != .element and n.kind != .doctype) continue;
            if (cur == replaced or std.mem.indexOfScalar(NodeId, new, cur) != null) continue;
            const seen = if (n.kind == .element) (if (before) &root.element_before else &root.element_after) else (if (before) &root.doctype_before else &root.doctype_after);
            seen.* = true;
        }
        for (new) |id| {
            const n = self.get(id) orelse return .no_parent;
            if (!n.givesItsChildren()) {
                if (root.put(n, id)) |found| return found;
                continue;
            }
            cur = n.first_child;
            while (self.get(cur)) |child| : (cur = child.next_sibling) if (root.put(child, cur)) |found| return found;
        }
        return null;
    }

    fn put(self: *Root, n: *const Node, id: NodeId) ?Obstacle {
        switch (n.extendedKind()) {
            .comment, .processing_instruction => {},
            .element => {
                if (self.doctype_after) return .element_before_doctype;
                if (self.element_before or self.element_after) return .second_element;
                self.element_before = true;
            },
            .doctype => {
                if (self.element_before) return .doctype_after_element;
                if (self.doctype_before or self.doctype_after) return .second_doctype;
                self.doctype_before = true;
            },
            .text, .document, .document_fragment, .shadow_root => return .{ .wrong_kind = id },
        }
        return null;
    }
};
