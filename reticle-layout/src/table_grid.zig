//! Which boxes are in which rows and columns of a table, for those who paint it.

const std = @import("std");
const box = @import("box.zig");
const table_cells = @import("table_cells.zig");
const table_rows = @import("table_rows.zig");
const tree_mod = @import("tree.zig");

pub const Cell = table_cells.Cell;
pub const Row = table_rows.Row;
pub const Group = table_rows.Group;
pub const Columns = table_rows.Columns;

pub const Grid = struct {
    rows: []const Row,
    groups: []const Group,
    cells: []const Cell,
    column_boxes: []const Columns,
    /// How many there are.
    columns: usize,
    /// Which of them collapse, if any.
    collapsing: ?[]const bool,
};

/// The same rows and columns that layout uses. Everything in the result is of `arena`.
pub fn of(arena: std.mem.Allocator, tree: *const tree_mod.LayoutTree, table_id: box.NodeId) std.mem.Allocator.Error!Grid {
    const rows = try table_rows.collect(arena, tree, table_id);
    const cells = try table_cells.place(arena, tree, &rows, tree.nodes.items[table_id].style.hasFixedColumns());
    return .{ .rows = rows.rows, .groups = rows.groups, .cells = cells.cells, .column_boxes = cells.column_boxes, .columns = cells.columns, .collapsing = try cells.collapsing(arena, tree) };
}
