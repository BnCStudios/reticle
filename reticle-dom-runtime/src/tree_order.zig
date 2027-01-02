//! Puts a few nodes of a large tree into the order of the tree without going through the nodes around
//! them, however many siblings they have.
//!
//! A node does not know how many siblings are before it. `Ranks` counts the children of a parent once,
//! when that is asked for, and keeps up with what comes and goes from then on.

const std = @import("std");
const node_mod = @import("node.zig");
const NodeTable = @import("node_table.zig").NodeTable;

const Allocator = std.mem.Allocator;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// A number for some nodes. Of two siblings that have one, the later has the larger.
pub const Ranks = struct {
    known: std.AutoHashMapUnmanaged(NodeId, i64) = .empty,

    /// Leaves room for what is inserted later.
    const gap = 1 << 32;
    /// Between two siblings the numbers stay close to the first, as a page mostly goes on inserting
    /// before the same node.
    const inner_gap = 1 << 12;

    pub fn deinit(self: *Ranks, allocator: Allocator) void {
        self.known.deinit(allocator);
        self.* = undefined;
    }

    /// Gives the memory back. What is needed again is counted again.
    pub fn clear(self: *Ranks, allocator: Allocator) void {
        self.known.clearAndFree(allocator);
    }

    /// To be called before a node is taken out of its parent.
    pub fn noteRemoved(self: *Ranks, id: NodeId) void {
        if (self.known.count() > 0) _ = self.known.remove(id);
    }

    /// To be called after nodes, each the next sibling of the one before, were put under a parent. They
    /// stay without a number if a neighbour has none, or if there is no room or memory.
    pub fn noteInserted(self: *Ranks, allocator: Allocator, nodes: *const NodeTable, added: []const NodeId) void {
        if (self.known.count() == 0 or added.len == 0) return;
        const before = nodes.at(added[0]).prev_sibling;
        const after = nodes.at(added[added.len - 1]).next_sibling;
        if (before == none and after == none) return;
        const first: ?i64 = if (before == none) null else self.known.get(before) orelse return;
        const last: ?i64 = if (after == none) null else self.known.get(after) orelse return;

        const parts = @as(i64, @intCast(added.len)) + 1;
        const low = first orelse last.? -| gap *| parts;
        const high = last orelse low +| gap *| parts;
        const room = @divTrunc(high -| low, parts);
        const step = if (first != null and last != null) @min(room, inner_gap) else room;
        if (step == 0) return;
        var rank = low;
        for (added) |id| {
            rank += step;
            self.known.put(allocator, id, rank) catch return;
        }
    }

    /// Returns how many children there are.
    fn countIn(self: *Ranks, allocator: Allocator, nodes: *const NodeTable, parent: NodeId) Allocator.Error!usize {
        const first = nodes.at(parent).first_child;
        var count: u32 = 0;
        var child = first;
        while (child != none) : (child = nodes.at(child).next_sibling) count += 1;
        // Numbers of two counts may not mix.
        try self.known.ensureUnusedCapacity(allocator, count);
        var rank: i64 = 0;
        child = first;
        while (child != none) : (child = nodes.at(child).next_sibling) {
            self.known.putAssumeCapacity(child, rank);
            rank += gap;
        }
        return count;
    }
};

/// A node on the way from the top to those that are sorted.
const Link = struct {
    parent: NodeId,
    id: NodeId,
    rank: i64 = 0,

    fn isOfEarlierParent(_: void, a: Link, b: Link) bool {
        return a.parent < b.parent;
    }

    fn isEarlierSibling(_: void, a: Link, b: Link) bool {
        return a.rank < b.rank;
    }
};

/// Where the links to the children of a node are.
const Group = struct {
    start: usize = 0,
    end: usize = 0,
    is_wanted: bool = false,
};

/// Sorts nodes of one tree, none of them twice. A shadow tree comes before the children of its host.
/// `steps` grows by what that took.
pub fn sort(ranks: *Ranks, allocator: Allocator, nodes: *const NodeTable, ids: []NodeId, steps: *usize) Allocator.Error!void {
    if (ids.len < 2) return;
    var links: std.ArrayList(Link) = .empty;
    defer links.deinit(allocator);
    // The top is the child of `none`.
    var groups: std.AutoHashMapUnmanaged(NodeId, Group) = .empty;
    defer groups.deinit(allocator);
    for (ids) |wanted| {
        var id = wanted;
        while (true) {
            const group = try groups.getOrPut(allocator, id);
            if (!group.found_existing) group.value_ptr.* = .{};
            if (id == wanted) group.value_ptr.is_wanted = true;
            if (group.found_existing or id == none) break;
            const n = nodes.at(id);
            const parent = if (n.is_shadow_root) n.shadow_host else n.parent;
            try links.append(allocator, .{ .parent = parent, .id = id });
            id = parent;
        }
    }
    steps.* += links.items.len;

    std.sort.pdq(Link, links.items, {}, Link.isOfEarlierParent);
    var start: usize = 0;
    while (start < links.items.len) {
        const parent = links.items[start].parent;
        var end = start + 1;
        while (end < links.items.len and links.items[end].parent == parent) end += 1;
        const group = groups.getPtr(parent).?;
        group.start = start;
        group.end = end;
        try sortSiblings(ranks, allocator, nodes, links.items[start..end], steps);
        start = end;
    }

    var due: std.ArrayList(NodeId) = try .initCapacity(allocator, links.items.len + 1);
    defer due.deinit(allocator);
    due.appendAssumeCapacity(none);
    var sorted: usize = 0;
    while (due.pop()) |id| {
        const group = groups.get(id).?;
        if (group.is_wanted) {
            ids[sorted] = id;
            sorted += 1;
        }
        var i = group.end;
        while (i > group.start) {
            i -= 1;
            due.appendAssumeCapacity(links.items[i].id);
        }
    }
    std.debug.assert(sorted == ids.len);
}

fn sortSiblings(ranks: *Ranks, allocator: Allocator, nodes: *const NodeTable, links: []Link, steps: *usize) Allocator.Error!void {
    if (links.len < 2) return;
    if (!rankAll(ranks, nodes, links)) {
        steps.* += try ranks.countIn(allocator, nodes, links[0].parent);
        const has_all = rankAll(ranks, nodes, links);
        std.debug.assert(has_all);
    }
    std.sort.pdq(Link, links, {}, Link.isEarlierSibling);
}

/// False if one of the siblings has no number.
fn rankAll(ranks: *const Ranks, nodes: *const NodeTable, links: []Link) bool {
    for (links) |*link| {
        link.rank = if (nodes.at(link.id).is_shadow_root) std.math.minInt(i64) else ranks.known.get(link.id) orelse return false;
    }
    return true;
}
