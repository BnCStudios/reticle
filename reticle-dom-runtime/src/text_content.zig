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
const range_mod = @import("range.zig");
const text_limit = @import("text_limit.zig");
const text_units = @import("text_units.zig");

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
    if (n.isCharacterData()) return replaceText(self, id, 0, n.text.len, text);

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

/// Puts `more` at the end of a node that holds text.
pub fn appendText(self: *Dom, id: NodeId, more: []const u8) DomError!void {
    const n = self.get(id) orelse return error.InvalidNode;
    if (!n.isCharacterData() or more.len == 0) return;
    return replaceText(self, id, n.text.len, n.text.len, more);
}

/// Puts `new` in the place of `count` UTF-16 units of a text, or of all that there are from `offset` on.
/// The offset is not past the end.
pub fn replaceData(self: *Dom, id: NodeId, offset: u32, count: u32, new: []const u8) DomError!void {
    const n = self.get(id) orelse return error.InvalidNode;
    const from = text_units.byteOffset(n.text, offset);
    return replaceText(self, id, from, text_units.byteOffset(n.text, @as(usize, offset) + count), new);
}

/// Puts `new` in the place of the bytes `from` to `to` of a node that holds text.
fn replaceText(self: *Dom, id: NodeId, from: usize, to: usize, new: []const u8) DomError!void {
    const n = self.nodes.at(id);
    const old = n.text;
    try text_limit.reserve(self, new.len);
    const length = old.len - (to - from) + new.len;
    // Nobody asks for the old text, which can grow in place then.
    const is_growing = from == old.len and old.len > 0 and self.nodes.observers.items.len == 0;
    const text: []u8 = if (is_growing) try self.allocator.realloc(old, length) else if (length > 0) try self.allocator.alloc(u8, length) else &.{};
    defer if (!is_growing and old.len > 0) self.allocator.free(old);
    @memcpy(text[from..][0..new.len], new);
    if (!is_growing) {
        if (from > 0) @memcpy(text[0..from], old[0..from]);
        if (to < old.len) @memcpy(text[from + new.len ..], old[to..]);
    }
    n.text = text;
    if (from < old.len and range_mod.hasPointsAt(self.nodes, id)) {
        const units = text_units.utf16Length;
        range_mod.noteText(self.nodes, id, units(old[0..from]), units(old[from..to]), units(new));
    }
    self.markDirty();
    noteStyleChange(self, n.parent);
    if (n.kind == .processing_instruction) changed_files.noteText(self, id);
    try notifyCharacterData(self, id, old);
}

/// DOM, "split a Text node": gives what is in it from `offset` on to a new one behind it. The offset is
/// not past the end.
pub fn splitText(self: *Dom, id: NodeId, offset: u32) DomError!NodeId {
    const n = self.get(id) orelse return error.InvalidNode;
    const from = text_units.byteOffset(n.text, offset);
    const rest = if (n.is_cdata) try self.createCdataSection(n.text[from..]) else try self.createTextNode(n.text[from..]);
    documents.setDocument(self, self.nodes.at(rest), documents.documentOf(self, id));
    if (n.parent != none) {
        try self.insertBefore(n.parent, rest, n.next_sibling);
        range_mod.noteSplit(self.nodes, id, offset, rest);
    }
    try replaceText(self, id, from, self.nodes.at(id).text.len, "");
    return rest;
}

/// Puts the texts right behind `id`, which is one too, at its end and takes them out. Returns how many
/// those were.
pub fn joinTexts(self: *Dom, id: NodeId) DomError!usize {
    var rest: std.ArrayList(u8) = .empty;
    defer rest.deinit(self.allocator);
    var count: usize = 0;
    var cur = self.nodes.at(id).next_sibling;
    while (self.get(cur)) |n| : (cur = n.next_sibling) {
        if (n.kind != .text or n.is_cdata) break;
        try rest.appendSlice(self.allocator, n.text);
        count += 1;
    }
    var offset = if (count > 0 and self.nodes.ranges.count > 0) text_units.utf16Length(self.nodes.at(id).text) else 0;
    try appendText(self, id, rest.items);
    for (0..count) |_| {
        const n = self.nodes.at(id);
        const next = self.nodes.at(n.next_sibling);
        range_mod.noteJoin(self.nodes, id, offset, n.next_sibling);
        if (self.nodes.ranges.count > 0) offset += text_units.utf16Length(next.text);
        _ = try self.removeChild(n.parent, n.next_sibling);
    }
    return count;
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
