//! Lays out a table: its columns, the cells in them, its rows and its captions.

const std = @import("std");
const box = @import("box.zig");
const edges = @import("edges.zig");
const flow = @import("flow.zig");
const sizing = @import("sizing.zig");
const style = @import("style.zig");
const table_cells = @import("table_cells.zig");
const table_columns = @import("table_columns.zig");
const table_rows = @import("table_rows.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;

/// The content box of a table.
pub const Size = struct { w: f32, h: f32 };

pub fn layoutTable(
    tree: *LayoutTree,
    table_id: NodeId,
    content_x: f32,
    content_y: f32,
    available_w: f32,
    /// Whether the table takes all of `available_w`, as in a flex line or a grid area.
    fills: bool,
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

    const is_fixed = ts.table_layout == .fixed and ts.width != .auto;
    const cells = try table_cells.place(a, tree, &collected, is_fixed);
    for (cells.cells) |cell| edges.resolveEdges(tree, cell.node_id, content_w);

    const space = table_columns.Space.of(&ts);
    const has_grid = cells.columns > 0;
    const total_h_space = if (has_grid) space.around_x * 2.0 + space.between_x * table_cells.gaps(cells.columns) else 0;
    const col_widths = try a.alloc(f32, cells.columns);
    @memset(col_widths, 0);

    const captions_w = try table_columns.captionsWidth(tree, &collected, measurer, depth + 1);
    // An `auto` table is as wide as its columns, up to the space there is.
    if (is_fixed) {
        content_w = @max(content_w, captions_w);
        table_columns.computeFixedColumnWidths(tree, &cells, @max(0.0, content_w - total_h_space), space.between_x, col_widths);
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

    var cursor_y: f32 = 0;
    for (collected.top_captions) |cap_id| {
        edges.resolveEdges(tree, cap_id, content_w);
        try flow.layoutNode(tree, cap_id, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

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

        const grid_start_y = cursor_y;
        const first_row_y = content_y + grid_start_y + space.around_y;

        // Layout each cell at its resolved spanned width to measure natural height.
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
            cell.natural_border_h = tree.nodes.items[cell.node_id].geom.border.h;
        }

        // The heights of the rows: by the cells of one row first, then by the ones of more.
        const row_heights = try a.alloc(f32, rows.len);
        @memset(row_heights, 0);

        for (rows, 0..) |row, r| {
            if (row.node_id != box.invalid_node) {
                if (tree.nodes.items[row.node_id].style.height.resolve(containing_h)) |rh| {
                    row_heights[r] = @max(row_heights[r], rh);
                }
            }
        }

        for (cells.cells) |cell| {
            if (cell.row_span == 1) row_heights[cell.row] = @max(row_heights[cell.row], cell.natural_border_h);
        }
        for (try table_cells.spanning(a, cells.cells, "row_span")) |i| {
            const cell = &cells.cells[i];
            const spanned = row_heights[cell.row..][0..cell.row_span];
            const count: f32 = @floatFromInt(spanned.len);
            var height = space.between_y * (count - 1);
            // The last row has what the others could not share.
            var from = spanned.len;
            while (from > 0 and height < cell.natural_border_h) {
                from -= 1;
                height += spanned[from];
            }
            if (!tree.takeSpanSteps(spanned.len - from)) break;
            if (cell.natural_border_h <= height) continue;
            const missing = cell.natural_border_h - height;
            const share = style.snap(missing / count);
            if (share > 0) for (spanned) |*h| {
                h.* += share;
            };
            spanned[spanned.len - 1] += missing - share * count;
        }

        const row_ys = try a.alloc(f32, rows.len);
        var ry_acc = first_row_y;
        for (0..rows.len) |r| {
            row_ys[r] = ry_acc;
            ry_acc += row_heights[r];
            if (r + 1 < rows.len) ry_acc += space.between_y;
        }

        // Position cells vertically, stretch to spanned row height, and apply vertical-align.
        for (cells.cells) |cell| {
            const last_row = cell.row + cell.row_span - 1;
            const target_h = row_ys[last_row] - row_ys[cell.row] + row_heights[last_row];
            const target_y = row_ys[cell.row];
            const cur_border_y = tree.nodes.items[cell.node_id].geom.border.y;
            const dy = target_y - cur_border_y;
            if (dy != 0) {
                tree.shiftSubtree(cell.node_id, 0, dy, depth + 1);
            }

            const cs = tree.nodes.items[cell.node_id].style;
            const cc = tree.nodes.items[cell.node_id].geom.content;
            const inner_h = @max(0.0, target_h - cs.padding.vert() - cs.border.vert());
            tree.syncBoxes(cell.node_id, .{
                .x = cc.x,
                .y = cc.y,
                .w = cc.w,
                .h = inner_h,
            });

            const extra_v = @max(0.0, target_h - cell.natural_border_h);
            if (extra_v > 0) {
                const va_dy: f32 = switch (cs.vertical_align) {
                    .top, .baseline => 0.0,
                    .middle => extra_v * 0.5,
                    .bottom => extra_v,
                };
                if (va_dy > 0) {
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
        cursor_y = (ry_acc - content_y) + space.around_y;
    }

    for (collected.bottom_captions) |cap_id| {
        edges.resolveEdges(tree, cap_id, content_w);
        try flow.layoutNode(tree, cap_id, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

    return .{ .w = content_w, .h = @max(0.0, cursor_y) };
}
