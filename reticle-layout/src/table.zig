//! Lays out a table: its columns, the cells in them, its rows and its captions.

const std = @import("std");
const baseline = @import("baseline.zig");
const box = @import("box.zig");
const edges = @import("edges.zig");
const flow = @import("flow.zig");
const frames = @import("frames.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const table_cells = @import("table_cells.zig");
const table_columns = @import("table_columns.zig");
const table_heights = @import("table_heights.zig");
const table_rows = @import("table_rows.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;

/// The content box of a table. `needed_h` is the height that it has on its own.
pub const Size = struct { w: f32, h: f32, needed_h: f32 };

pub fn layoutTable(
    tree: *LayoutTree,
    table_id: NodeId,
    content_x: f32,
    content_y: f32,
    available_w: f32,
    /// Whether the table takes all of `available_w`, as in a flex line or a grid area.
    fills: bool,
    /// The least height of the content box without the captions.
    least_h: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!Size {
    if (table_id >= tree.nodes.items.len) return error.InvalidNode;
    var arena: std.heap.ArenaAllocator = .init(tree.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const ts = tree.nodes.items[table_id].style;
    var content_w = available_w;

    const collected = try table_rows.collect(a, tree, table_id);
    const rows = collected.rows;
    for (collected.aside) |id| {
        if (tree.nodes.items[id].style.display == .none)
            tree.syncBoxes(id, .{ .x = content_x, .y = content_y })
        else
            tree.setStaticPosition(id, content_x, content_y);
    }
    for (collected.columns) |*columns| tree.syncBoxes(columns.node_id, .{ .x = content_x, .y = content_y });

    const is_fixed = ts.hasFixedColumns();
    const cells = try table_cells.place(a, tree, &collected, is_fixed);
    for (cells.cells) |cell| edges.resolveEdges(tree, cell.node_id, content_w);

    const space = table_columns.Space.of(&ts);
    const has_grid = cells.columns > 0;
    const total_h_space = if (has_grid) space.around_x * 2.0 + space.between_x * table_cells.gaps(cells.columns) else 0;
    const col_widths = try a.alloc(f32, cells.columns);
    @memset(col_widths, 0);

    const captions_w = try table_columns.captionsWidth(tree, table_id, &collected, measurer, depth + 1);
    // An `auto` table is as wide as its columns, up to the space there is.
    if (is_fixed) {
        content_w = @max(content_w, captions_w);
        table_columns.computeFixedColumnWidths(tree, &cells, @max(0.0, content_w - total_h_space), space.between_x, col_widths);
        var sum: f64 = total_h_space;
        for (col_widths) |w| sum += w;
        content_w = @max(content_w, @as(f32, @floatCast(sum)));
    } else {
        const columns = try table_columns.AutoColumns.init(a, tree, &cells, @max(0.0, content_w - total_h_space), space.between_x, measurer, depth + 1);
        if (ts.width == .auto and !fills) {
            const extra = ts.padding.horiz() + ts.border.horiz();
            const max_w = @min(columns.max_sum + total_h_space, content_w);
            content_w = sizing.clampAxis(max_w, ts.min_width, ts.max_width, available_w, ts.box_sizing, extra);
        }
        content_w = @max(content_w, captions_w, columns.min_sum + total_h_space);
        columns.distribute(@max(0.0, content_w - total_h_space), col_widths);
    }

    // The captions are above and below the border of the table, and as wide as that.
    const captions_x = content_x - ts.padding.left - ts.border.left;
    const captions_y = content_y - ts.padding.top - ts.border.top;
    const outer_w = content_w + ts.padding.horiz() + ts.border.horiz();
    var cursor_y: f32 = 0;
    // The height that only `least_h` asks for.
    var added_h: f32 = 0;
    for (collected.top_captions) |cap_id| {
        edges.resolveEdges(tree, cap_id, outer_w);
        try flow.layoutNode(tree, cap_id, captions_x, captions_y + cursor_y, outer_w, containing_h, measurer, depth);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }
    const grid_start_y = cursor_y;

    if (has_grid) {
        const col_xs = try a.alloc(f32, cells.columns);
        // The sums of the widths before each column, and of all.
        const col_ends = try a.alloc(f64, cells.columns + 1);
        col_ends[0] = 0;
        for (col_widths, 0..) |w, c| col_ends[c + 1] = col_ends[c] + w;
        var cx_acc = content_x + space.around_x;
        for (col_xs, col_widths) |*x, w| {
            x.* = cx_acc;
            cx_acc += w + space.between_x;
        }

        const around_y = if (rows.len > 0) space.around_y else 0;
        const first_row_y = content_y + grid_start_y + around_y;

        // Lay out each cell at its resolved spanned width to measure natural height.
        for (cells.cells) |*cell| {
            const span_w: f32 = @floatCast(col_ends[cell.col + cell.col_span] - col_ends[cell.col] + space.between_x * table_cells.gaps(cell.col_span));
            const cell_x = col_xs[cell.col];
            const cs = tree.nodes.items[cell.node_id].style;
            const inner_cw = @max(0.0, span_w - cs.padding.horiz() - cs.border.horiz());
            tree.nodes.items[cell.node_id].definite_width = inner_cw;
            try flow.layoutNode(tree, cell.node_id, cell_x, first_row_y, span_w, style.indefinite, measurer, depth);
            const cc = tree.nodes.items[cell.node_id].geom.content;
            // Anchor cell border-box left at cell_x (ignoring cell margins per CSS table model).
            const target_cx = cell_x + cs.border.left + cs.padding.left;
            const dx = target_cx - cc.x;
            if (dx != 0) {
                tree.shiftSubtree(cell.node_id, dx, 0, depth + 1);
            }
            const updated_cc = tree.nodes.items[cell.node_id].geom.content;
            tree.syncBoxes(cell.node_id, .{
                .x = updated_cc.x,
                .y = updated_cc.y,
                .w = inner_cw,
                .h = updated_cc.h,
            });
            const cell_node = &tree.nodes.items[cell.node_id];
            cell.natural_border_h = cell_node.geom.border.h;
            cell.content_border_h = cell_node.content_height + cs.padding.vert() + cs.border.vert();
            // A cell with nothing in it takes no part.
            const has_baseline = cs.vertical_align == .baseline and cell_node.children.items.len > 0 and !frames.isTurned(cell_node);
            cell.baseline = if (has_baseline) baseline.between(&cell_node.geom, false) orelse cell.content_border_h - cs.padding.bottom - cs.border.bottom else null;
        }

        const row_heights = try table_heights.ofRows(a, tree, &collected, cells.cells, space.between_y, least_h, &added_h);

        // Rows and columns that collapse are gone once all the others have their sizes.
        const row_ys = try a.alloc(f32, rows.len);
        var ry_acc = first_row_y;
        var is_first = true;
        for (rows, row_ys, row_heights) |row, *y, *h| {
            if (row.node_id != box.invalid_node and tree.nodes.items[row.node_id].style.collapses) {
                y.* = ry_acc;
                h.* = 0;
                continue;
            }
            if (!is_first) ry_acc += space.between_y;
            is_first = false;
            y.* = ry_acc;
            ry_acc += h.*;
        }
        const gone = try removeColumns(a, tree, &cells, space.between_x, col_widths, col_xs);
        content_w = @max(0, content_w - gone);

        // Position cells vertically, stretch to spanned row height, and apply vertical-align.
        for (cells.cells) |cell| {
            const last_row = cell.row + cell.row_span - 1;
            const target_h = @max(0, row_ys[last_row] - row_ys[cell.row] + row_heights[last_row]);
            const target_y = row_ys[cell.row];
            const cur_border_y = tree.nodes.items[cell.node_id].geom.border.y;
            const dy = target_y - cur_border_y;
            if (dy != 0) {
                tree.shiftSubtree(cell.node_id, 0, dy, depth + 1);
            }

            const cs = tree.nodes.items[cell.node_id].style;
            if (gone > 0) {
                const content = &tree.nodes.items[cell.node_id].geom.content;
                const last = cell.col + cell.col_span - 1;
                content.w = @max(0, col_xs[last] + col_widths[last] - col_xs[cell.col] - cs.padding.horiz() - cs.border.horiz());
                const from = tree.nodes.items[cell.node_id].geom.border.x;
                tree.shiftSubtree(cell.node_id, col_xs[cell.col] - from, 0, depth + 1);
            }
            const cc = tree.nodes.items[cell.node_id].geom.content;
            const inner_h = @max(0.0, target_h - cs.padding.vert() - cs.border.vert());
            tree.syncBoxes(cell.node_id, .{
                .x = cc.x,
                .y = cc.y,
                .w = cc.w,
                .h = inner_h,
            });

            const g = &tree.nodes.items[cell.node_id].geom;
            const last_col = cell.col + cell.col_span - 1;
            const span_w = @max(0, col_xs[last_col] + col_widths[last_col] - col_xs[cell.col]);
            // The padding of a cell does not make a fixed column wider.
            if (cs.padding.horiz() + cs.border.horiz() > span_w) {
                g.border.w = span_w;
                g.padding.w = @max(0, span_w - cs.border.horiz());
            }

            const extra_v = style.snap(@max(0.0, target_h - cell.content_border_h));
            if (extra_v > 0 or cell.shift > 0) {
                const va_dy: f32 = switch (cs.vertical_align) {
                    .top => 0,
                    .baseline => cell.shift,
                    .middle => style.snap(extra_v * 0.5),
                    .bottom => extra_v,
                };
                if (va_dy > 0) {
                    g.baseline += va_dy;
                    g.last_baseline += va_dy;
                    for (tree.nodes.items[cell.node_id].children.items) |child_id| {
                        tree.shiftSubtree(child_id, 0, va_dy, depth + 2);
                    }
                }
            }
        }

        const inner_table_w = @max(0.0, content_w - space.around_x * 2.0);
        for (rows, row_ys, row_heights) |row, y, h| {
            if (row.node_id != box.invalid_node) tree.syncBoxes(row.node_id, .{ .x = content_x + space.around_x, .y = y, .w = inner_table_w, .h = h });
        }

        // The rows of a group are next to each other.
        const Extent = struct { from: f32, to: f32 };
        const extents = try a.alloc(Extent, collected.group_count);
        @memset(extents, .{ .from = first_row_y, .to = first_row_y });
        for (rows, row_ys, row_heights, 0..) |row, y, h, r| {
            const extent = &extents[row.group];
            if (r == 0 or rows[r - 1].group != row.group) extent.from = y;
            extent.to = y + h;
        }
        for (collected.groups) |group| {
            const extent = extents[group.group];
            tree.syncBoxes(group.node_id, .{ .x = content_x + space.around_x, .y = extent.from, .w = inner_table_w, .h = extent.to - extent.from });
        }
        for (cells.column_boxes) |*columns| {
            if (columns.span == 0) continue;
            const last = columns.first + columns.span - 1;
            const x = col_xs[columns.first];
            tree.syncBoxes(columns.node_id, .{ .x = x, .y = first_row_y, .w = col_xs[last] + col_widths[last] - x, .h = ry_acc - first_row_y });
        }
        cursor_y = (ry_acc - content_y) + around_y;
        if (ts.border_collapse == .collapse) try tree.setUsedTracks(table_id, .{ .columns = col_widths, .rows = row_heights });
    }
    // Otherwise the rows have that height, or had it before some of them collapsed.
    if (!has_grid or rows.len == 0) {
        added_h = @max(0, grid_start_y + least_h - cursor_y);
        cursor_y += added_h;
    }

    const below_y = content_y + ts.padding.bottom + ts.border.bottom;
    for (collected.bottom_captions) |cap_id| {
        edges.resolveEdges(tree, cap_id, outer_w);
        try flow.layoutNode(tree, cap_id, captions_x, below_y + cursor_y, outer_w, containing_h, measurer, depth);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

    return .{ .w = content_w, .h = @max(0.0, cursor_y), .needed_h = @max(0.0, cursor_y - added_h) };
}

/// Takes the columns that collapse out of `widths`, and puts those after them in their place. Says how
/// much space that saves. The columns that are gone lie at the end of the last one before them.
fn removeColumns(a: std.mem.Allocator, tree: *const LayoutTree, cells: *const table_cells.Cells, between: f32, widths: []f32, xs: []f32) std.mem.Allocator.Error!f32 {
    const is_gone = try cells.collapsing(a, tree) orelse return 0;
    var gone: f32 = 0;
    var end = xs[0];
    for (widths, xs, is_gone) |*w, *x, is| {
        if (is) {
            gone += w.* + between;
            x.* = end;
            w.* = 0;
        } else {
            x.* -= gone;
            end = x.* + w.*;
        }
    }
    return gone;
}
