const std = @import("std");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const NodeTable = @import("node_table.zig").NodeTable;
const insertion = @import("insertion.zig");
const changed_files = @import("changed_files.zig");
const changed_styles = @import("changed_styles.zig");
const mutation_notify = @import("mutation_notify.zig");
const focus_mod = @import("focus.zig");
const text_limit = @import("text_limit.zig");

const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const DomError = node_mod.DomError;
const detach = insertion.detach;
const noteStyleChange = changed_styles.noteStyleChange;
const notifyChildList = mutation_notify.notifyChildList;
const notifyCharacterData = mutation_notify.notifyCharacterData;
const revalidateFocus = focus_mod.revalidateFocus;

pub fn getTextContent(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const n = self.get(id) orelse return out.toOwnedSlice(allocator);
    if (n.isCharacterData()) return allocator.dupe(u8, n.text);
    var walk = self.nodes.walk();
    try collectText(self, &walk, n, allocator, &out, 0);
    return out.toOwnedSlice(allocator);
}

/// The text directly in an element, which is what a `<style>` holds.
pub fn getChildText(self: *const Dom, allocator: std.mem.Allocator, id: NodeId) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var child = if (self.get(id)) |n| n.first_child else none;
    while (self.get(child)) |c| : (child = c.next_sibling) {
        if (c.kind == .text) try out.appendSlice(allocator, c.text);
    }
    return out.toOwnedSlice(allocator);
}

/// `n` is a node that is no text.
fn collectText(
    self: *const Dom,
    walk: *NodeTable.Walk,
    n: *const Node,
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    depth: usize,
) !void {
    if (depth >= self.limits.max_depth) return;
    var child = n.first_child;
    while (walk.get(child)) |c| : (child = c.next_sibling) {
        if (c.kind == .text) {
            // In few steps, as each moves what is there.
            if (out.capacity - out.items.len < c.text.len) {
                const needed = out.items.len + c.text.len;
                try out.ensureTotalCapacityPrecise(allocator, needed + @min(@max(256, 3 * needed), @max(1 << 20, needed / 2)));
            }
            out.appendSliceAssumeCapacity(c.text);
        } else if (c.first_child != none) try collectText(self, walk, c, allocator, out, depth + 1);
    }
}

pub fn setTextContent(self: *Dom, id: NodeId, text: []const u8) DomError!void {
    const n = self.get(id) orelse return error.InvalidNode;
    if (n.isCharacterData()) {
        try text_limit.reserve(self, text.len);
        const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
        const nm = self.getMut(id).?;
        const old_text = nm.text;
        nm.text = dup;
        defer if (old_text.len > 0) self.allocator.free(old_text);
        self.markDirty();
        noteStyleChange(self, nm.parent);
        if (nm.kind == .processing_instruction) changed_files.noteText(self, id);
        try notifyCharacterData(self, id, old_text);
        return;
    }

    // As in Chrome, giving an element the text that it has changes nothing while nobody observes.
    if (self.nodes.observers.items.len == 0) if (self.get(n.first_child)) |only| {
        if (only.kind == .text and only.next_sibling == none and text.len > 0 and std.mem.eql(u8, only.text, text)) return;
    };

    var removed_list: std.ArrayList(NodeId) = .empty;
    defer removed_list.deinit(self.allocator);
    if (self.nodes.observers.items.len > 0) {
        try collectDirectChildren(self, id, &removed_list);
    }

    removeAllChildren(self, id);
    revalidateFocus(self);
    if (text.len > 0) {
        const tid = try self.createTextNode(text);
        documents.setDocument(self, self.nodes.at(tid), documents.documentOf(self, id));
        // Link directly so we emit one consolidated childList record (removed + added).
        const parent = self.getMut(id).?;
        parent.first_child = tid;
        parent.last_child = tid;
        const tnode = self.getMut(tid).?;
        tnode.parent = id;
        tnode.prev_sibling = none;
        tnode.next_sibling = none;
        self.markDirty();
        noteStyleChange(self, id);
        const added_arr = [_]NodeId{tid};
        try notifyChildList(self, id, &added_arr, removed_list.items, none, none);
    } else {
        self.markDirty();
        if (removed_list.items.len > 0) {
            try notifyChildList(self, id, &.{}, removed_list.items, none, none);
        }
    }
}

/// Puts `more` at the end of a text node.
pub fn appendText(self: *Dom, id: NodeId, more: []const u8) DomError!void {
    const n = self.getMut(id) orelse return error.InvalidNode;
    if (n.kind != .text or more.len == 0) return;
    if (self.nodes.observers.items.len > 0) {
        const joined = try std.mem.concat(self.allocator, u8, &.{ n.text, more });
        defer self.allocator.free(joined);
        return setTextContent(self, id, joined);
    }
    try text_limit.reserve(self, more.len);
    const length = n.text.len;
    const grown = if (length == 0) try self.allocator.alloc(u8, more.len) else try self.allocator.realloc(n.text, length + more.len);
    @memcpy(grown[length..], more);
    n.text = grown;
    self.markDirty();
    noteStyleChange(self, n.parent);
}

pub fn collectDirectChildren(self: *const Dom, parent_id: NodeId, out: *std.ArrayList(NodeId)) DomError!void {
    const p = self.get(parent_id) orelse return;
    var child = p.first_child;
    while (child != none) {
        try out.append(self.allocator, child);
        child = self.nodes.at(child).next_sibling;
    }
}

pub fn removeAllChildren(self: *Dom, parent_id: NodeId) void {
    const p = self.get(parent_id) orelse return;
    var child = p.first_child;
    while (child != none) {
        const next = self.nodes.at(child).next_sibling;
        detach(self, child);
        child = next;
    }
}
