//! Freeing the nodes that nothing leads to. Nobody but the host knows what still does: it keeps the
//! trees that it needs with `keepNodesIn` and then calls `freeUnkept`.

const std = @import("std");
const custom_elements = @import("custom_elements.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// What new nodes and texts may take before it is time to look for unused ones.
const due_nodes = 16 * 1024;
const due_bytes = 32 << 20;

/// What was made since the last look for unused nodes.
pub const Growth = struct {
    nodes: usize = 0,
    bytes: usize = 0,
};

/// Whether the host should soon look for unused nodes.
pub fn needsFreeing(self: *const Dom) bool {
    const nodes = self.nodes;
    const room = self.limits.max_nodes -| (nodes.count -| nodes.growth.nodes);
    return nodes.growth.nodes >= @min(due_nodes, room / 2 + 1) or nodes.growth.bytes >= @min(due_bytes, self.limits.max_text_bytes / 4);
}

/// Whether looking for unused nodes now, which goes through all of them, is worth it. Without room
/// for a node none can be made that would tell of the need.
pub fn isWorthFreeing(self: *const Dom) bool {
    return self.nodes.count >= self.limits.max_nodes or self.nodes.growth.nodes > self.nodes.count / 4 or needsFreeing(self);
}

/// Native code that has the numbers of nodes in its own variables calls this before script runs,
/// and puts the result back in `held_below` afterwards. Until then no node that there is now goes.
pub fn holdNodes(self: *Dom) NodeId {
    const outer = self.nodes.held_below;
    self.nodes.held_below = self.nodes.made;
    return outer;
}

fn above(node: *const Node) NodeId {
    return if (node.parent != none) node.parent else node.shadow_host;
}

/// The whole tree of `id` stays, together with its shadow trees and the contents of its templates,
/// or with the element that has it as one of these. So does the document of each node in it.
pub fn keepTree(self: *Dom, id: NodeId) void {
    var due: NodeId = none;
    keepOne(self, id, &due);
    while (due != none) {
        const facts = self.nodes.at(due).facts.?;
        const document = due;
        due = facts.next_due;
        facts.is_due = false;
        keepOne(self, document, &due);
    }
}

/// Puts a document into the list of those to keep, which runs through them as it may not fail.
fn keepLater(self: *Dom, document: NodeId, due: *NodeId) void {
    const n = self.nodes.get(document) orelse return;
    const facts = n.facts orelse return;
    if (n.kept or facts.is_due) return;
    facts.is_due = true;
    facts.next_due = due.*;
    due.* = document;
}

fn keepOne(self: *Dom, id: NodeId, due: *NodeId) void {
    const nodes = self.nodes;
    if ((nodes.get(id) orelse return).kept) return;
    var top = id;
    while (above(nodes.at(top)) != none) top = above(nodes.at(top));
    var cur = top;
    while (true) {
        const n = nodes.at(cur);
        n.kept = true;
        if (n.document != none) keepLater(self, n.document, due);
        if (n.facts) |facts| keepLater(self, facts.contents, due);
        if (n.shadow_root != none and !nodes.at(n.shadow_root).kept) {
            cur = n.shadow_root;
        } else if (n.content != none and !nodes.at(n.content).kept) {
            cur = n.content;
        } else if (n.first_child != none and !nodes.at(n.first_child).kept) {
            cur = n.first_child;
        } else if (cur == top) {
            return;
        } else {
            cur = if (n.next_sibling != none) n.next_sibling else above(n);
        }
    }
}

/// `keepTree` for every `NodeId` in a value, whatever holds it. Other numbers of that type can keep
/// more than needed.
pub fn keepNodesIn(self: *Dom, held: anytype) void {
    const T = @TypeOf(held);
    if (T == NodeId) return self.keepTree(held);
    switch (@typeInfo(T)) {
        .@"struct" => inline for (comptime std.meta.fieldNames(T)) |name| keepNodesIn(self, @field(held, name)),
        .array => |a| if (a.child != u8) {
            for (held) |item| keepNodesIn(self, item);
        },
        .pointer => |p| if (p.size == .slice and p.child != u8) {
            for (held) |item| keepNodesIn(self, item);
        },
        .optional => if (held) |item| keepNodesIn(self, item),
        else => {},
    }
}

/// Keeps what the document itself needs.
fn keepOwn(self: *Dom) void {
    inline for (comptime std.meta.fieldNames(Dom)) |name| {
        const is_style_list = comptime std.mem.endsWith(u8, name, "_changed_style");
        if (@FieldType(Dom, name) == NodeId and !is_style_list) self.keepTree(@field(self, name));
    }
    keepNodesIn(self, self.text_events.items);
    var script = self.first_changed_script;
    while (self.get(script)) |n| : (script = n.script.next) self.keepTree(script);
    var file = self.first_changed_file;
    while (self.get(file)) |n| : (file = n.file.next) self.keepTree(file);
}

/// Frees every tree that was not kept and that no document with a window needs, and returns how
/// many nodes that were.
pub fn freeUnkept(self: *Dom) usize {
    keepOwn(self);
    for (self.nodes.windows.values()) |view| if (view != self) keepOwn(view);
    for (self.nodes.observers.items) |observer| keepNodesIn(self, observer.records.items);
    var range = self.nodes.ranges.first;
    while (range) |own| : (range = own.next) for ([_]NodeId{ own.startContainer(), own.endContainer() }) |id| self.keepTree(id);
    var held = self.nodes.iterator();
    while (held.next()) |entry| {
        if (entry.id >= self.nodes.held_below) break;
        self.keepTree(entry.id);
    }

    forgetChangedStyles(self);
    for (self.nodes.windows.values()) |view| if (view != self) forgetChangedStyles(view);
    const had = self.nodes.count;
    var all = self.nodes.iterator();
    while (all.next()) |entry| {
        if (entry.node.kept) entry.node.kept = false else self.nodes.remove(self.allocator, entry.id);
    }
    for (self.nodes.observers.items) |observer| observer.forgetGone(self);
    custom_elements.forgetGone(self);
    self.nodes.growth = .{};
    return had - self.nodes.count;
}

/// Takes the elements that go out of the list of changed styles.
fn forgetChangedStyles(self: *Dom) void {
    var id = self.first_changed_style;
    self.first_changed_style = none;
    self.last_changed_style = none;
    while (id != none) {
        const n = self.nodes.at(id);
        const next = n.next_changed_style;
        n.next_changed_style = none;
        if (n.kept) {
            if (self.first_changed_style == none) self.first_changed_style = id else self.nodes.at(self.last_changed_style).next_changed_style = id;
            self.last_changed_style = id;
        }
        id = next;
    }
}
