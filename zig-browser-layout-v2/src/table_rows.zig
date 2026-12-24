const std = @import("std");
const box = @import("box.zig");
const tree_mod = @import("tree.zig");

const NodeId = box.NodeId;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;

pub const GroupKind = enum {
    header,
    body,
    footer,
};

pub const RowEntry = struct {
    node_id: NodeId, // invalid_node for anonymous row
    group_id: NodeId, // invalid_node for ungrouped row
    group_index: u32,
    raw_cells_start: usize,
    raw_cells_len: usize,
};

pub const GroupRecord = struct {
    node_id: NodeId,
    group_index: u32,
    kind: GroupKind,
    first_row: usize = 0,
    row_count: usize = 0,
};

pub fn appendAnonRow(
    allocator: std.mem.Allocator,
    rows: *std.ArrayList(RowEntry),
    start: usize,
    end: usize,
    group_index: u32,
) LayoutError!void {
    if (end <= start) return;
    try rows.append(allocator, .{
        .node_id = box.invalid_node,
        .group_id = box.invalid_node,
        .group_index = group_index,
        .raw_cells_start = start,
        .raw_cells_len = end - start,
    });
}

pub fn collectGroupRows(
    tree: *LayoutTree,
    group_id: NodeId,
    group_index: u32,
    content_x: f32,
    content_y: f32,
    out_rows: *std.ArrayList(RowEntry),
    raw_cells: *std.ArrayList(NodeId),
) LayoutError!void {
    var anon_start: ?usize = null;
    const child_count = tree.nodes.items[group_id].children.items.len;
    for (0..child_count) |i| {
        const cid = tree.nodes.items[group_id].children.items[i];
        const cs = tree.nodes.items[cid].style;
        if (cs.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y, .w = 0, .h = 0 });
            continue;
        }
        if (cs.display == .table_row) {
            if (anon_start) |start| {
                try out_rows.append(tree.allocator, .{
                    .node_id = box.invalid_node,
                    .group_id = group_id,
                    .group_index = group_index,
                    .raw_cells_start = start,
                    .raw_cells_len = raw_cells.items.len - start,
                });
                anon_start = null;
            }
            const start = raw_cells.items.len;
            try collectRowCells(tree, cid, content_x, content_y, raw_cells);
            try out_rows.append(tree.allocator, .{
                .node_id = cid,
                .group_id = group_id,
                .group_index = group_index,
                .raw_cells_start = start,
                .raw_cells_len = raw_cells.items.len - start,
            });
        } else {
            if (anon_start == null) anon_start = raw_cells.items.len;
            try raw_cells.append(tree.allocator, cid);
        }
    }
    if (anon_start) |start| {
        try out_rows.append(tree.allocator, .{
            .node_id = box.invalid_node,
            .group_id = group_id,
            .group_index = group_index,
            .raw_cells_start = start,
            .raw_cells_len = raw_cells.items.len - start,
        });
    }
}

pub fn collectRowCells(
    tree: *LayoutTree,
    row_id: NodeId,
    content_x: f32,
    content_y: f32,
    raw_cells: *std.ArrayList(NodeId),
) LayoutError!void {
    const child_count = tree.nodes.items[row_id].children.items.len;
    for (0..child_count) |i| {
        const cid = tree.nodes.items[row_id].children.items[i];
        if (tree.nodes.items[cid].style.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y, .w = 0, .h = 0 });
            continue;
        }
        try raw_cells.append(tree.allocator, cid);
    }
}
