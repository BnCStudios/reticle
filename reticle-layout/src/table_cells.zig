//! Which rows and columns the cells of a table are in.

const std = @import("std");
const box = @import("box.zig");
const table_rows = @import("table_rows.zig");
const tree_mod = @import("tree.zig");

const Allocator = std.mem.Allocator;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;

/// Cells farther out are put into the last column, so that a page can not ask for any number of them.
pub const max_columns: usize = 4096;

pub const Cell = struct {
    node_id: NodeId,
    row: usize,
    col: usize,
    row_span: usize,
    col_span: usize,
    /// With `shift`, once that is known.
    natural_border_h: f32 = 0,
    /// The same without a height of the cell's own and without `shift`.
    content_border_h: f32 = 0,
    /// The baseline that the cell shares with others in its first row, from the top edge.
    baseline: ?f32 = null,
    /// How far down that moves the content.
    shift: f32 = 0,
};

pub const Cells = struct {
    cells: []Cell,
    columns: usize,
    /// The boxes for columns, counted without those that are left out.
    column_boxes: []const table_rows.Columns,

    /// Which columns collapse. Null if none does.
    pub fn collapsing(self: *const Cells, arena: Allocator, tree: *const LayoutTree) Allocator.Error!?[]const bool {
        for (self.column_boxes) |*columns| {
            if (columns.span > 0 and tree.nodes.items[columns.node_id].style.collapses) break;
        } else return null;
        const out = try arena.alloc(bool, self.columns);
        @memset(out, false);
        for (self.column_boxes) |*columns| {
            // The columns in a group can stay when it says that it collapses.
            const s = &tree.nodes.items[columns.node_id].style;
            if (s.display == .table_column or s.collapses) @memset(out[columns.first..][0..columns.span], s.collapses);
        }
        return out;
    }
};

/// How often the space between columns, or between rows, is part of so many of them.
pub fn gaps(span: usize) f32 {
    return @floatFromInt(span -| 1);
}

/// Puts each cell into the first free column of its row (HTML 4.9.12.1), from where it may run into
/// a cell that spans rows. Columns without a box that no cell starts in take no space, so they are
/// not counted unless `keeps_all` is set.
pub fn place(arena: Allocator, tree: *const LayoutTree, rows: *const table_rows.Rows, keeps_all: bool) Allocator.Error!Cells {
    const cells = try arena.alloc(Cell, rows.cells.len);
    var count: usize = 0;
    // By column: the row where it is free of cells from rows before.
    var taken: std.ArrayList(u32) = .empty;
    var columns: usize = 0;
    var group_end: usize = 0;
    for (rows.rows, 0..) |*row, r| {
        if (r >= group_end) {
            group_end = r + 1;
            while (group_end < rows.rows.len and rows.rows[group_end].group == row.group) group_end += 1;
        }
        var col: usize = 0;
        for (rows.cellsOf(row)) |id| {
            const s = &tree.nodes.items[id].style;
            while (col < taken.items.len and taken.items[col] > r) col += 1;
            col = @min(col, max_columns - 1);
            const col_span = @min(@max(1, s.colspan), max_columns - col);
            const row_span = if (s.rowspan == 0) group_end - r else @min(s.rowspan, group_end - r);
            if (row_span > 1) {
                const end: usize = col + col_span;
                if (taken.items.len < end) try taken.appendNTimes(arena, 0, end - taken.items.len);
                for (taken.items[col..end]) |*until| until.* = @max(until.*, @as(u32, @intCast(r + row_span)));
            }
            columns = @max(columns, col + col_span);
            cells[count] = .{ .node_id = id, .row = r, .col = col, .row_span = row_span, .col_span = col_span };
            count += 1;
            col += col_span;
        }
    }

    var with_box: usize = 0;
    for (rows.columns) |*box_of| with_box = @max(with_box, box_of.first + box_of.span);
    if (keeps_all) return .{ .cells = cells[0..count], .columns = @max(columns, with_box), .column_boxes = rows.columns };

    const starts = try arena.alloc(usize, count + with_box);
    for (starts[0..count], cells[0..count]) |*start, *cell| start.* = cell.col;
    for (starts[count..], 0..) |*start, col| start.* = col;
    std.mem.sortUnstable(usize, starts, {}, std.sort.asc(usize));
    var kept: usize = 0;
    for (starts) |start| {
        if (kept > 0 and starts[kept - 1] == start) continue;
        starts[kept] = start;
        kept += 1;
    }
    for (cells[0..count]) |*cell| {
        const end = keptBefore(starts[0..kept], cell.col + cell.col_span);
        cell.col = keptBefore(starts[0..kept], cell.col);
        cell.col_span = end - cell.col;
    }
    // None before the last one with a box is left out.
    return .{ .cells = cells[0..count], .columns = kept, .column_boxes = rows.columns };
}

fn keptBefore(starts: []const usize, col: usize) usize {
    return std.sort.lowerBound(usize, starts, col, struct {
        fn order(wanted: usize, start: usize) std.math.Order {
            return std.math.order(wanted, start);
        }
    }.order);
}

/// The cells of more than one row or column, the ones with the fewest first.
pub fn spanning(arena: Allocator, cells: []const Cell, comptime field: []const u8) Allocator.Error![]const u32 {
    var out: std.ArrayList(u32) = .empty;
    for (cells, 0..) |*cell, i| if (@field(cell, field) > 1) try out.append(arena, @intCast(i));
    std.mem.sort(u32, out.items, cells, struct {
        fn less(of: []const Cell, x: u32, y: u32) bool {
            return @field(of[x], field) < @field(of[y], field);
        }
    }.less);
    return out.items;
}
