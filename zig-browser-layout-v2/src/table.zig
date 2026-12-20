const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");

const NodeId = box.NodeId;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const TextMeasurer = box.TextMeasurer;

const GroupKind = enum {
    header,
    body,
    footer,
};

const RowEntry = struct {
    node_id: NodeId, // invalid_node for anonymous row
    group_id: NodeId, // invalid_node for ungrouped row
    group_index: u32,
    raw_cells_start: usize,
    raw_cells_len: usize,
};

const GroupRecord = struct {
    node_id: NodeId,
    group_index: u32,
    kind: GroupKind,
    first_row: usize = 0,
    row_count: usize = 0,
};

const ActiveSpan = struct {
    col_start: usize,
    col_end: usize,
    row_end: usize,
};

const PlacedCell = struct {
    node_id: NodeId,
    row: usize,
    col: usize,
    row_span: usize,
    col_span: usize,
    natural_border_h: f32 = 0,
};

const IntrinsicWidths = struct {
    min_w: f32 = 0,
    max_w: f32 = 0,
};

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
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    if (table_id >= tree.nodes.items.len) return error.InvalidNode;

    const ts = tree.nodes.items[table_id].style;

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

    // 3. Layout top captions.
    var cursor_y: f32 = 0;
    for (top_captions.items) |cap_id| {
        try flow.layoutNode(tree, cap_id, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth + 1);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

    // 4. Place cells into grid with colspan/rowspan (clamped to row-group boundary).
    var placed: std.ArrayList(PlacedCell) = .empty;
    defer placed.deinit(tree.allocator);
    var active_spans: std.ArrayList(ActiveSpan) = .empty;
    defer active_spans.deinit(tree.allocator);

    var num_cols: usize = 0;
    for (rows.items, 0..) |row, r| {
        // Determine exclusive end row of this row's group so rowspan never crosses row-group boundaries.
        var group_end_row: usize = r + 1;
        while (group_end_row < rows.items.len and rows.items[group_end_row].group_index == row.group_index) : (group_end_row += 1) {}
        const remaining_in_group = group_end_row - r;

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
                    if (sp.row_end <= r) continue;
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

    if (num_cols > 0 and rows.items.len > 0) {
        // 5. Compute border-spacing vs border-collapse.
        var h_space: f32 = 0;
        var v_space: f32 = 0;
        var outer_h_space: f32 = 0;
        var outer_v_space: f32 = 0;
        if (ts.border_collapse == .separate) {
            const bsx = box.sanitizeNonNeg(ts.border_spacing_x);
            const bsy = box.sanitizeNonNeg(ts.border_spacing_y);
            if (bsx > 0 or bsy > 0) {
                h_space = bsx;
                v_space = bsy;
                outer_h_space = bsx;
                outer_v_space = bsy;
            } else {
                // Backward-compatible fallback to inner-only column_gap / row_gap.
                h_space = box.sanitizeNonNeg(ts.column_gap);
                v_space = box.sanitizeNonNeg(ts.row_gap);
            }
        }

        const total_h_space = outer_h_space * 2.0 + (if (num_cols > 1) h_space * @as(f32, @floatFromInt(num_cols - 1)) else 0.0);
        const avail_cols_w = @max(0.0, content_w - total_h_space);

        const col_widths = try tree.allocator.alloc(f32, num_cols);
        defer tree.allocator.free(col_widths);
        @memset(col_widths, 0);

        if (ts.table_layout == .fixed) {
            computeFixedColumnWidths(tree, placed.items, num_cols, avail_cols_w, h_space, col_widths);
        } else {
            try computeAutoColumnWidths(tree, placed.items, num_cols, avail_cols_w, h_space, measurer, depth + 1, col_widths);
        }

        const col_xs = try tree.allocator.alloc(f32, num_cols);
        defer tree.allocator.free(col_xs);
        var cx_acc = content_x + outer_h_space;
        for (0..num_cols) |c| {
            col_xs[c] = cx_acc;
            cx_acc += col_widths[c] + h_space;
        }

        const grid_start_y = cursor_y;
        const first_row_y = content_y + grid_start_y + outer_v_space;

        // 6. Layout each cell at its resolved spanned width to measure natural height.
        for (placed.items) |*cell| {
            var span_w: f32 = 0;
            for (cell.col..cell.col + cell.col_span) |c| {
                span_w += col_widths[c];
            }
            if (cell.col_span > 1) {
                span_w += h_space * @as(f32, @floatFromInt(cell.col_span - 1));
            }
            const cell_x = col_xs[cell.col];
            try flow.layoutNode(tree, cell.node_id, cell_x, first_row_y, span_w, containing_h, measurer, depth + 1);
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

        // 7. Compute row heights (single-row cells first, then rowspan deficit distribution).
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

        // 8. Position cells vertically, stretch to spanned row height, and apply vertical-align.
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

        // 9. Sync row and row-group bounding boxes.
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

    // 10. Layout bottom captions.
    for (bottom_captions.items) |cap_id| {
        try flow.layoutNode(tree, cap_id, content_x, content_y + cursor_y, content_w, containing_h, measurer, depth + 1);
        cursor_y += tree.nodes.items[cap_id].geom.margin.h;
    }

    return @max(0.0, cursor_y);
}

fn appendAnonRow(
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

fn collectGroupRows(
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

fn collectRowCells(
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

fn cellSpecifiedBorderWidth(style: box.LayoutStyle, basis: f32) ?f32 {
    const raw = style.width.resolve(basis) orelse return null;
    if (style.box_sizing == .border_box) return raw;
    return raw + style.padding.horiz() + style.border.horiz();
}

fn computeFixedColumnWidths(
    tree: *const LayoutTree,
    placed: []const PlacedCell,
    num_cols: usize,
    avail_cols_w: f32,
    h_space: f32,
    col_widths: []f32,
) void {
    // CSS 2.1 §17.5.2.1: Only the first row determines column widths in fixed layout.
    for (placed) |cell| {
        if (cell.row != 0) continue;
        const cs = tree.nodes.items[cell.node_id].style;
        if (cellSpecifiedBorderWidth(cs, avail_cols_w)) |bw| {
            if (cell.col_span == 1) {
                col_widths[cell.col] = bw;
            } else {
                const span_space = h_space * @as(f32, @floatFromInt(cell.col_span - 1));
                const per = @max(0.0, bw - span_space) / @as(f32, @floatFromInt(cell.col_span));
                for (cell.col..cell.col + cell.col_span) |c| {
                    if (col_widths[c] == 0) col_widths[c] = per;
                }
            }
        }
    }

    var fixed_sum: f32 = 0;
    var auto_count: usize = 0;
    for (0..num_cols) |c| {
        if (col_widths[c] > 0) {
            fixed_sum += col_widths[c];
        } else {
            auto_count += 1;
        }
    }

    if (auto_count > 0) {
        const rem = @max(0.0, avail_cols_w - fixed_sum);
        const share = rem / @as(f32, @floatFromInt(auto_count));
        for (0..num_cols) |c| {
            if (col_widths[c] == 0) col_widths[c] = share;
        }
    } else if (fixed_sum < avail_cols_w and num_cols > 0) {
        const extra = (avail_cols_w - fixed_sum) / @as(f32, @floatFromInt(num_cols));
        for (0..num_cols) |c| {
            col_widths[c] += extra;
        }
    }
}

fn computeAutoColumnWidths(
    tree: *const LayoutTree,
    placed: []const PlacedCell,
    num_cols: usize,
    avail_cols_w: f32,
    h_space: f32,
    measurer: TextMeasurer,
    depth: usize,
    col_widths: []f32,
) LayoutError!void {
    const col_min = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_min);
    @memset(col_min, 0);

    const col_max = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_max);
    @memset(col_max, 0);

    const col_explicit = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_explicit);
    @memset(col_explicit, 0);

    // Pass 1: single-column cells.
    var max_cspan: usize = 1;
    for (placed) |cell| {
        max_cspan = @max(max_cspan, cell.col_span);
        if (cell.col_span != 1) continue;
        const cs = tree.nodes.items[cell.node_id].style;
        const iw = measureNodeIntrinsicWidths(tree, cell.node_id, measurer, depth);
        const pb_h = cs.padding.horiz() + cs.border.horiz();
        const cell_min = iw.min_w + pb_h;
        var cell_max = iw.max_w + pb_h;

        if (cellSpecifiedBorderWidth(cs, avail_cols_w)) |spec_w| {
            col_explicit[cell.col] = @max(col_explicit[cell.col], spec_w);
            cell_max = @max(cell_max, spec_w);
        }
        col_min[cell.col] = @max(col_min[cell.col], cell_min);
        col_max[cell.col] = @max(col_max[cell.col], @max(cell_min, cell_max));
    }

    // Pass 2: multi-column cells in ascending span order.
    if (max_cspan > 1) {
        var span_len: usize = 2;
        while (span_len <= max_cspan) : (span_len += 1) {
            for (placed) |cell| {
                if (cell.col_span != span_len) continue;
                const cs = tree.nodes.items[cell.node_id].style;
                const iw = measureNodeIntrinsicWidths(tree, cell.node_id, measurer, depth);
                const pb_h = cs.padding.horiz() + cs.border.horiz();
                const span_space = h_space * @as(f32, @floatFromInt(cell.col_span - 1));
                const req_min = @max(0.0, iw.min_w + pb_h - span_space);
                var req_max = @max(0.0, iw.max_w + pb_h - span_space);
                if (cellSpecifiedBorderWidth(cs, avail_cols_w)) |spec_w| {
                    req_max = @max(req_max, @max(0.0, spec_w - span_space));
                }

                var sum_min: f32 = 0;
                var sum_max: f32 = 0;
                for (cell.col..cell.col + cell.col_span) |c| {
                    sum_min += col_min[c];
                    sum_max += col_max[c];
                }
                if (req_min > sum_min) {
                    const add = (req_min - sum_min) / @as(f32, @floatFromInt(cell.col_span));
                    for (cell.col..cell.col + cell.col_span) |c| {
                        col_min[c] += add;
                        col_max[c] = @max(col_max[c], col_min[c]);
                    }
                }
                if (req_max > sum_max) {
                    const add = (req_max - sum_max) / @as(f32, @floatFromInt(cell.col_span));
                    for (cell.col..cell.col + cell.col_span) |c| {
                        col_max[c] += add;
                    }
                }
            }
        }
    }

    var sum_min: f32 = 0;
    var sum_max: f32 = 0;
    for (0..num_cols) |c| {
        col_max[c] = @max(col_max[c], col_min[c]);
        sum_min += col_min[c];
        sum_max += col_max[c];
    }

    if (sum_max <= avail_cols_w) {
        for (0..num_cols) |c| {
            col_widths[c] = col_max[c];
        }
        const extra = avail_cols_w - sum_max;
        if (extra > 0) {
            var auto_cols: usize = 0;
            var auto_max_sum: f32 = 0;
            for (0..num_cols) |c| {
                if (col_explicit[c] == 0) {
                    auto_cols += 1;
                    auto_max_sum += col_max[c];
                }
            }
            if (auto_cols > 0) {
                if (auto_max_sum > 0) {
                    for (0..num_cols) |c| {
                        if (col_explicit[c] == 0) {
                            col_widths[c] += extra * (col_max[c] / auto_max_sum);
                        }
                    }
                } else {
                    const share = extra / @as(f32, @floatFromInt(auto_cols));
                    for (0..num_cols) |c| {
                        if (col_explicit[c] == 0) col_widths[c] += share;
                    }
                }
            } else {
                const share = extra / @as(f32, @floatFromInt(num_cols));
                for (0..num_cols) |c| {
                    col_widths[c] += share;
                }
            }
        }
    } else if (sum_min >= avail_cols_w) {
        for (0..num_cols) |c| {
            col_widths[c] = col_min[c];
        }
    } else {
        const denom = sum_max - sum_min;
        const t = if (denom > 0) (avail_cols_w - sum_min) / denom else 0.0;
        for (0..num_cols) |c| {
            col_widths[c] = col_min[c] + (col_max[c] - col_min[c]) * t;
        }
    }
}

/// Pure, allocation-free intrinsic min/max content width estimator for table cells
/// and shrink-to-fit boxes.
pub fn measureNodeIntrinsicWidths(
    tree: *const LayoutTree,
    id: NodeId,
    measurer: TextMeasurer,
    depth: usize,
) IntrinsicWidths {
    if (depth > box.max_depth or id >= tree.nodes.items.len) return .{};
    const n = tree.nodes.items[id];
    const s = n.style;
    if (s.display == .none) return .{};

    if (n.kind == .image) {
        const sz = box.resolveImageSize(s, n.intrinsic_width, n.intrinsic_height, 0, 0);
        return .{ .min_w = sz.w, .max_w = sz.w };
    }

    if (n.kind == .text) {
        return measureTextIntrinsicWidths(n.text, s, measurer);
    }

    var min_w: f32 = 0;
    var max_w: f32 = 0;
    var inline_line_max: f32 = 0;
    var inline_min: f32 = 0;

    for (n.children.items) |cid| {
        const cn = tree.nodes.items[cid];
        const cs = cn.style;
        if (cs.display == .none) continue;
        if (cs.position == .absolute or cs.position == .fixed) continue;

        const child_iw = measureNodeIntrinsicWidths(tree, cid, measurer, depth + 1);
        const child_extra = cs.margin.horiz() + cs.border.horiz() + cs.padding.horiz();
        const c_min = if (cs.width.resolve(0)) |sw|
            (if (cs.box_sizing == .border_box) sw + cs.margin.horiz() else sw + child_extra)
        else
            child_iw.min_w + child_extra;
        const c_max = if (cs.width.resolve(0)) |sw|
            (if (cs.box_sizing == .border_box) sw + cs.margin.horiz() else sw + child_extra)
        else
            child_iw.max_w + child_extra;

        const is_inline = (cn.kind == .text) or (cs.display == .inline_flow) or (cs.display == .inline_block);
        if (is_inline) {
            inline_min = @max(inline_min, c_min);
            inline_line_max += c_max;
        } else {
            min_w = @max(min_w, inline_min);
            max_w = @max(max_w, inline_line_max);
            inline_min = 0;
            inline_line_max = 0;

            min_w = @max(min_w, c_min);
            max_w = @max(max_w, c_max);
        }
    }

    min_w = @max(min_w, inline_min);
    max_w = @max(max_w, inline_line_max);
    return .{ .min_w = min_w, .max_w = @max(min_w, max_w) };
}

pub fn measureTextIntrinsicWidths(
    text: []const u8,
    style: box.LayoutStyle,
    measurer: TextMeasurer,
) IntrinsicWidths {
    if (text.len == 0) return .{};

    if (style.white_space == .nowrap) {
        // Collapses whitespace runs into single space, never wraps.
        var total: f32 = 0;
        var i: usize = 0;
        while (i < text.len) {
            if (isAsciiSpace(text[i])) {
                while (i < text.len and isAsciiSpace(text[i])) : (i += 1) {}
                total += measurer.measure(" ", style.font_size).width;
            } else {
                const start = i;
                while (i < text.len and !isAsciiSpace(text[i])) : (i += 1) {}
                total += measurer.measure(text[start..i], style.font_size).width;
            }
        }
        return .{ .min_w = total, .max_w = total };
    }

    if (style.white_space == .pre) {
        var max_line: f32 = 0;
        var start: usize = 0;
        var i: usize = 0;
        while (i <= text.len) : (i += 1) {
            if (i == text.len or text[i] == '\n') {
                const w = measurer.measure(text[start..i], style.font_size).width;
                max_line = @max(max_line, w);
                start = i + 1;
            }
        }
        return .{ .min_w = max_line, .max_w = max_line };
    }

    // normal / pre_wrap: max_w is longest unbroken line, min_w is widest word (or char if break_all).
    var max_word: f32 = 0;
    var max_line: f32 = 0;
    var cur_line: f32 = 0;
    var i: usize = 0;
    while (i < text.len) {
        if (style.white_space == .pre_wrap and text[i] == '\n') {
            max_line = @max(max_line, cur_line);
            cur_line = 0;
            i += 1;
            continue;
        }
        if (isAsciiSpace(text[i])) {
            if (style.white_space == .pre_wrap) {
                const w = measurer.measure(" ", style.font_size).width;
                cur_line += w;
                i += 1;
            } else {
                while (i < text.len and isAsciiSpace(text[i])) : (i += 1) {}
                cur_line += measurer.measure(" ", style.font_size).width;
            }
        } else {
            const start = i;
            while (i < text.len and !isAsciiSpace(text[i])) : (i += 1) {}
            const word = text[start..i];
            const w = measurer.measure(word, style.font_size).width;
            cur_line += w;
            if (style.word_break == .break_all) {
                // Min width is single codepoint width.
                const cw = measurer.measure("M", style.font_size).width;
                max_word = @max(max_word, cw);
            } else {
                max_word = @max(max_word, w);
            }
        }
    }
    max_line = @max(max_line, cur_line);
    return .{ .min_w = max_word, .max_w = @max(max_word, max_line) };
}

fn isAsciiSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}
