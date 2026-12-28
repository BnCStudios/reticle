//! The rows of a table in the order in which they are shown, and the boxes in them.

const std = @import("std");
const box = @import("box.zig");
const tree_mod = @import("tree.zig");

const Allocator = std.mem.Allocator;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;

pub const Row = struct {
    /// `box.invalid_node` if cells without a row of their own are in it.
    node_id: NodeId,
    /// No cell spans rows of two of these.
    group: u32,
    first_cell: usize,
    cell_count: usize,
};

pub const Group = struct { node_id: NodeId, group: u32 };

pub const Rows = struct {
    rows: []const Row = &.{},
    cells: []const NodeId = &.{},
    groups: []const Group = &.{},
    top_captions: []const NodeId = &.{},
    bottom_captions: []const NodeId = &.{},
    /// Boxes that take no part in the table.
    aside: []const NodeId = &.{},
    /// More than each `group`.
    group_count: u32 = 0,

    pub fn cellsOf(self: *const Rows, row: *const Row) []const NodeId {
        return self.cells[row.first_cell..][0..row.cell_count];
    }
};

/// Everything in the result is of `arena`.
pub fn collect(arena: Allocator, tree: *const LayoutTree, table_id: NodeId) Allocator.Error!Rows {
    var self: Collector = .{ .a = arena, .tree = tree };
    const table = &tree.nodes.items[table_id];
    for (table.children.items) |id| {
        const s = &tree.nodes.items[id].style;
        if (try self.isAside(id)) continue;
        switch (s.display) {
            .table_caption => {
                try self.endLoose(&self.body);
                const at_bottom = s.caption_side == .bottom or table.style.caption_side == .bottom;
                try (if (at_bottom) &self.bottom_captions else &self.top_captions).append(arena, id);
            },
            .table_header_group, .table_row_group, .table_footer_group => {
                try self.endLoose(&self.body);
                self.group += 1;
                try self.groups.append(arena, .{ .node_id = id, .group = self.group });
                const rows = switch (s.display) {
                    .table_header_group => &self.header,
                    .table_footer_group => &self.footer,
                    else => &self.body,
                };
                for (tree.nodes.items[id].children.items) |cid| {
                    if (!try self.isAside(cid)) try self.add(rows, cid);
                }
                try self.endLoose(rows);
                self.group += 1;
            },
            else => try self.add(&self.body, id),
        }
    }
    try self.endLoose(&self.body);
    try self.header.appendSlice(arena, self.body.items);
    try self.header.appendSlice(arena, self.footer.items);
    return .{
        .rows = self.header.items,
        .cells = self.cells.items,
        .groups = self.groups.items,
        .top_captions = self.top_captions.items,
        .bottom_captions = self.bottom_captions.items,
        .aside = self.aside.items,
        .group_count = self.group + 1,
    };
}

const Collector = struct {
    a: Allocator,
    tree: *const LayoutTree,
    header: std.ArrayList(Row) = .empty,
    body: std.ArrayList(Row) = .empty,
    footer: std.ArrayList(Row) = .empty,
    cells: std.ArrayList(NodeId) = .empty,
    groups: std.ArrayList(Group) = .empty,
    top_captions: std.ArrayList(NodeId) = .empty,
    bottom_captions: std.ArrayList(NodeId) = .empty,
    aside: std.ArrayList(NodeId) = .empty,
    group: u32 = 0,
    /// The first of the cells that came since without a row of their own.
    loose: ?usize = null,

    fn isAside(self: *Collector, id: NodeId) Allocator.Error!bool {
        const s = &self.tree.nodes.items[id].style;
        if (s.display != .none and s.position != .absolute and s.position != .fixed) return false;
        try self.aside.append(self.a, id);
        return true;
    }

    fn add(self: *Collector, rows: *std.ArrayList(Row), id: NodeId) Allocator.Error!void {
        if (self.tree.nodes.items[id].style.display != .table_row) {
            if (self.loose == null) self.loose = self.cells.items.len;
            return self.cells.append(self.a, id);
        }
        try self.endLoose(rows);
        const first = self.cells.items.len;
        for (self.tree.nodes.items[id].children.items) |cid| {
            if (!try self.isAside(cid)) try self.cells.append(self.a, cid);
        }
        try rows.append(self.a, .{ .node_id = id, .group = self.group, .first_cell = first, .cell_count = self.cells.items.len - first });
    }

    fn endLoose(self: *Collector, rows: *std.ArrayList(Row)) Allocator.Error!void {
        const first = self.loose orelse return;
        self.loose = null;
        try rows.append(self.a, .{ .node_id = box.invalid_node, .group = self.group, .first_cell = first, .cell_count = self.cells.items.len - first });
    }
};
