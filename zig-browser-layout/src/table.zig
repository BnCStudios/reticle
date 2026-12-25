const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const table_rows = @import("table_rows.zig");
const table_columns = @import("table_columns.zig");
const sizing = @import("sizing.zig");
const edges = @import("edges.zig");
const style = @import("style.zig");

const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;
const RowEntry = table_rows.RowEntry;
const GroupRecord = table_rows.GroupRecord;
const appendAnonRow = table_rows.appendAnonRow;
const GroupKind = table_rows.GroupKind;
const collectGroupRows = table_rows.collectGroupRows;
const collectRowCells = table_rows.collectRowCells;
const PlacedCell = table_columns.PlacedCell;
const ActiveSpan = table_columns.ActiveSpan;
const computeFixedColumnWidths = table_columns.computeFixedColumnWidths;

/// The content box of a table.
pub const Size = struct { w: f32, h: f32 };

/// Full CSS table layout supporting `table_header_group`, `table_row_group`,
/// `table_footer_group`, `table_row`, `table_cell`, and `table_caption` (`top`/`bottom`),
/// `table-layout: auto | fixed`, `border-collapse: separate | collapse`,
/// `border-spacing`, `colspan`/`rowspan` (clamped to row-group boundaries),
/// and cell `vertical-align`.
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
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    if (table_id >= tree.nodes.items.len) return error.InvalidNode;

    const ts = tree.nodes.items[table_id].style;
    var content_w = available_w;

    var top_captions: std.ArrayList(NodeId) = .empty;
    defer top_captions.deinit(tree.allocator);
    var bottom_captions: std.ArrayList(NodeId) = .empty;
    defer bottom_captions.deinit(tree.allocator);

    var header_rows: std.ArrayList(RowEntry) = .empty;
    defer header_rows.deinit(tree.allocator);
    var body_rows: std.ArrayList(RowEntry) = .empty;
    defer body_rows.deinit(tree.allocator);
    var footer_rows: std.ArrayList(RowEntry) = .empty;
    defer footer_rows.deinit(tree.allocator);

    var raw_cells: std.ArrayList(NodeId) = .empty;
    defer raw_cells.deinit(tree.allocator);
    var groups: std.ArrayList(GroupRecord) = .empty;
    defer groups.deinit(tree.allocator);

    var next_group_index: u32 = 1;
    var anon_cells_start: ?usize = null;

    // 1. Classify direct table children into captions, header/body/footer groups, rows, or anonymous cells.
    const table_child_count = tree.nodes.items[table_id].children.items.len;
    for (0..table_child_count) |ci| {
        const cid = tree.nodes.items[table_id].children.items[ci];
        const cs = tree.nodes.items[cid].style;

        if (cs.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y, .w = 0, .h = 0 });
            continue;
        }

        if (cs.position == .absolute or cs.position == .fixed) {
            tree.setStaticPosition(cid, content_x, content_y);
            continue;
        }

        if (cs.display == .table_caption) {
            if (anon_cells_start) |start| {
                try appendAnonRow(tree.allocator, &body_rows, start, raw_cells.items.len, next_group_index);
                anon_cells_start = null;
            }
            const is_bottom = (cs.caption_side == .bottom) or (ts.caption_side == .bottom);
            if (is_bottom) {
                try bottom_captions.append(tree.allocator, cid);
            } else {
                try top_captions.append(tree.allocator, cid);
            }
            continue;
        }

        if (cs.display == .table_header_group or cs.display == .table_row_group or cs.display == .table_footer_group) {
            if (anon_cells_start) |start| {
                try appendAnonRow(tree.allocator, &body_rows, start, raw_cells.items.len, next_group_index);
                anon_cells_start = null;
                next_group_index += 1;
            }
            const g_idx = next_group_index;
            next_group_index += 1;
            const kind: GroupKind = switch (cs.display) {
                .table_header_group => .header,
                .table_footer_group => .footer,
                else => .body,
            };
            const target_list = switch (kind) {
                .header => &header_rows,
                .body => &body_rows,
                .footer => &footer_rows,
            };
            try groups.append(tree.allocator, .{
                .node_id = cid,
                .group_index = g_idx,
                .kind = kind,
            });
            try collectGroupRows(tree, cid, g_idx, content_x, content_y, target_list, &raw_cells);
            continue;
        }

        if (cs.display == .table_row) {
            if (anon_cells_start) |start| {
                try appendAnonRow(tree.allocator, &body_rows, start, raw_cells.items.len, next_group_index);
                anon_cells_start = null;
            }
            const start = raw_cells.items.len;
            try collectRowCells(tree, cid, content_x, content_y, &raw_cells);
            try body_rows.append(tree.allocator, .{
                .node_id = cid,
                .group_id = box.invalid_node,
                .group_index = next_group_index,
                .raw_cells_start = start,
                .raw_cells_len = raw_cells.items.len - start,
            });
            continue;
        }

        // Direct table_cell or non-table child: accumulate into an anonymous row.
        if (anon_cells_start == null) {
            anon_cells_start = raw_cells.items.len;
        }
        try raw_cells.append(tree.allocator, cid);
    }

    if (anon_cells_start) |start| {
        try appendAnonRow(tree.allocator, &body_rows, start, raw_cells.items.len, next_group_index);
    }

    // 2. Assemble visual row order: header groups -> body groups/rows -> footer groups.
    const total_rows = header_rows.items.len + body_rows.items.len + footer_rows.items.len;
    if (total_rows > box.max_table_rows) return error.TooManyCells;

    var rows: std.ArrayList(RowEntry) = .empty;
    defer rows.deinit(tree.allocator);
    try rows.ensureTotalCapacity(tree.allocator, total_rows);
    rows.appendSliceAssumeCapacity(header_rows.items);
    rows.appendSliceAssumeCapacity(body_rows.items);
    rows.appendSliceAssumeCapacity(footer_rows.items);

    // 3. Place cells into grid with colspan/rowspan (clamped to row-group boundary).
    var placed: std.ArrayList(PlacedCell) = .empty;
    defer placed.deinit(tree.allocator);
    var active_spans: std.ArrayList(ActiveSpan) = .empty;
    defer active_spans.deinit(tree.allocator);

    var num_cols: usize = 0;
    // A cell never spans rows outside of the row group that it is in.
    var group_end_row: usize = 0;
    for (rows.items, 0..) |row, r| {
        if (r >= group_end_row) {
            group_end_row = r + 1;
            while (group_end_row < rows.items.len and rows.items[group_end_row].group_index == row.group_index) group_end_row += 1;
        }
        const remaining_in_group = group_end_row - r;

        var live: usize = 0;
        for (active_spans.items) |span| {
            if (span.row_end <= r) continue;
            active_spans.items[live] = span;
            live += 1;
        }
        active_spans.shrinkRetainingCapacity(live);

        var col: usize = 0;
        const cell_ids = raw_cells.items[row.raw_cells_start .. row.raw_cells_start + row.raw_cells_len];
        for (cell_ids) |cell_id| {
            const cs = tree.nodes.items[cell_id].style;
            const cspan: usize = @max(@as(usize, 1), @as(usize, cs.colspan));
            const rspan: usize = if (cs.rowspan == 0)
                remaining_in_group
            else
                @min(@as(usize, cs.rowspan), remaining_in_group);

            // Advance col until [col, col + cspan) does not collide with any active rowspan.
            while (true) {
                var collided_end: ?usize = null;
                for (active_spans.items) |sp| {
                    if (col < sp.col_end and (col + cspan) > sp.col_start) {
                        collided_end = if (collided_end) |ce| @max(ce, sp.col_end) else sp.col_end;
                    }
                }
                if (collided_end) |next_c| {
                    col = next_c;
                    if (col > box.max_table_cols) return error.TooManyTracks;
                } else {
                    break;
                }
            }

            if (col + cspan > box.max_table_cols) return error.TooManyTracks;
            if (placed.items.len >= box.max_grid_cells) return error.TooManyCells;

            try placed.append(tree.allocator, .{
                .node_id = cell_id,
                .row = r,
                .col = col,
                .row_span = rspan,
                .col_span = cspan,
            });
            if (rspan > 1) {
                try active_spans.append(tree.allocator, .{
                    .col_start = col,
                    .col_end = col + cspan,
                    .row_end = r + rspan,
                });
            }
            col += cspan;
            num_cols = @max(num_cols, col);
        }
    }

    for (placed.items) |cell| edges.resolveEdges(tree, cell.node_id, content_w);

    // 4. Compute border-spacing vs border-collapse.
    var h_space: f32 = 0;
    var v_space: f32 = 0;
    var outer_h_space: f32 = 0;
    var outer_v_space: f32 = 0;
    if (ts.border_collapse == .separate) {
        const bsx = sizing.sanitizeNonNeg(ts.border_spacing_x);
        const bsy = sizing.sanitizeNonNeg(ts.border_spacing_y);
        if (bsx > 0 or bsy > 0) {
            h_space = bsx;
            v_space = bsy;
            outer_h_space = bsx;
            outer_v_space = bsy;
        } else {
            // Backward-compatible fallback to inner-only column_gap / row_gap.
            h_space = sizing.sanitizeNonNeg(ts.column_gap);
            v_space = sizing.sanitizeNonNeg(ts.row_gap);
        }
    }

    const has_grid = num_cols > 0 and rows.items.len > 0;
    const total_h_space = if (has_grid) outer_h_space * 2.0 + h_space * @as(f32, @floatFromInt(num_cols - 1)) else 0;
    const col_widths = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_widths);
    @memset(col_widths, 0);

    // 5. Size the columns. An `auto` table is as wide as they are, up to the space there is.
    if (ts.table_layout == .fixed and ts.width != .auto) {
        computeFixedColumnWidths(tree, placed.items, num_cols, @max(0.0, content_w - total_h_space), h_space, col_widths);
    } else {
        var columns = try table_columns.AutoColumns.init(tree, placed.items, num_cols, @max(0.0, content_w - total_h_space), h_space, measurer, depth + 1);
        defer columns.deinit(tree.allocator);
        if (ts.width == .auto and !fills) {
            const extra = ts.padding.horiz() + ts.border.horiz();
            const max_w = @min(columns.max_sum + total_h_space, content_w);
            content_w = sizing.clampAxis(max_w, ts.min_width, ts.max_width, available_w, ts.box_sizing, extra);
        }
        content_w = @max(content_w, columns.min_sum + total_h_space);
        columns.distribute(@max(0.0, content_w - total_h_space), col_widths);
    }

    // 6. Layout top captions.
    var cursor_y: f32 = 0;
    for (top_captions.items) |cap_id| {
        edges.resolveEdges(tree, cap_id, content_w);
        try flow.layoutNode(tree, cap_id, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth + 1);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

    if (has_grid) {
        const col_xs = try tree.allocator.alloc(f32, num_cols);
        defer tree.allocator.free(col_xs);
        var cx_acc = content_x + outer_h_space;
        for (0..num_cols) |c| {
            col_xs[c] = cx_acc;
            cx_acc += col_widths[c] + h_space;
        }

        const grid_start_y = cursor_y;
        const first_row_y = content_y + grid_start_y + outer_v_space;

        // 7. Layout each cell at its resolved spanned width to measure natural height.
        for (placed.items) |*cell| {
            var span_w: f32 = 0;
            for (cell.col..cell.col + cell.col_span) |c| {
                span_w += col_widths[c];
            }
            if (cell.col_span > 1) {
                span_w += h_space * @as(f32, @floatFromInt(cell.col_span - 1));
            }
            const cell_x = col_xs[cell.col];
            try flow.layoutNode(tree, cell.node_id, cell_x, first_row_y, span_w, style.indefinite, measurer, depth + 1);
            const cs = tree.nodes.items[cell.node_id].style;
            const inner_cw = @max(0.0, span_w - cs.padding.horiz() - cs.border.horiz());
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

        // 8. Compute row heights (single-row cells first, then rowspan deficit distribution).
        const row_heights = try tree.allocator.alloc(f32, rows.items.len);
        defer tree.allocator.free(row_heights);
        @memset(row_heights, 0);

        for (rows.items, 0..) |row, r| {
            if (row.node_id != box.invalid_node) {
                if (tree.nodes.items[row.node_id].style.height.resolve(containing_h)) |rh| {
                    row_heights[r] = @max(row_heights[r], rh);
                }
            }
        }

        var max_rspan: usize = 1;
        for (placed.items) |cell| {
            max_rspan = @max(max_rspan, cell.row_span);
            if (cell.row_span == 1) {
                row_heights[cell.row] = @max(row_heights[cell.row], cell.natural_border_h);
            }
        }

        if (max_rspan > 1) {
            var span_len: usize = 2;
            while (span_len <= max_rspan) : (span_len += 1) {
                for (placed.items) |cell| {
                    if (cell.row_span != span_len) continue;
                    var cur_h: f32 = 0;
                    for (cell.row..cell.row + cell.row_span) |r| {
                        cur_h += row_heights[r];
                    }
                    cur_h += v_space * @as(f32, @floatFromInt(cell.row_span - 1));
                    if (cell.natural_border_h > cur_h) {
                        const deficit = cell.natural_border_h - cur_h;
                        const share = deficit / @as(f32, @floatFromInt(cell.row_span));
                        for (cell.row..cell.row + cell.row_span) |r| {
                            row_heights[r] += share;
                        }
                    }
                }
            }
        }

        const row_ys = try tree.allocator.alloc(f32, rows.items.len);
        defer tree.allocator.free(row_ys);
        var ry_acc = first_row_y;
        for (0..rows.items.len) |r| {
            row_ys[r] = ry_acc;
            ry_acc += row_heights[r];
            if (r + 1 < rows.items.len) ry_acc += v_space;
        }

        // 9. Position cells vertically, stretch to spanned row height, and apply vertical-align.
        for (placed.items) |cell| {
            var target_h: f32 = 0;
            for (cell.row..cell.row + cell.row_span) |r| {
                target_h += row_heights[r];
            }
            if (cell.row_span > 1) {
                target_h += v_space * @as(f32, @floatFromInt(cell.row_span - 1));
            }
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

        // 10. Sync row and row-group bounding boxes.
        const inner_table_w = @max(0.0, content_w - outer_h_space * 2.0);
        for (rows.items, 0..) |row, r| {
            if (row.node_id != box.invalid_node) {
                tree.syncBoxes(row.node_id, .{
                    .x = content_x + outer_h_space,
                    .y = row_ys[r],
                    .w = inner_table_w,
                    .h = row_heights[r],
                });
            }
        }

        for (groups.items) |grp| {
            var found = false;
            var gy0: f32 = 0;
            var gy1: f32 = 0;
            for (rows.items, 0..) |row, r| {
                if (row.group_index != grp.group_index) continue;
                if (!found) {
                    gy0 = row_ys[r];
                    gy1 = row_ys[r] + row_heights[r];
                    found = true;
                } else {
                    gy0 = @min(gy0, row_ys[r]);
                    gy1 = @max(gy1, row_ys[r] + row_heights[r]);
                }
            }
            if (found) {
                tree.syncBoxes(grp.node_id, .{
                    .x = content_x + outer_h_space,
                    .y = gy0,
                    .w = inner_table_w,
                    .h = @max(0.0, gy1 - gy0),
                });
            } else {
                tree.syncBoxes(grp.node_id, .{
                    .x = content_x + outer_h_space,
                    .y = first_row_y,
                    .w = inner_table_w,
                    .h = 0,
                });
            }
        }

        cursor_y = (ry_acc - content_y) + outer_v_space;
    }

    // 11. Layout bottom captions.
    for (bottom_captions.items) |cap_id| {
        edges.resolveEdges(tree, cap_id, content_w);
        try flow.layoutNode(tree, cap_id, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth + 1);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

    return .{ .w = content_w, .h = @max(0.0, cursor_y) };
}
