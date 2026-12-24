const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const sizing = @import("sizing.zig");
const grid_template = @import("grid_template.zig");
const style = @import("style.zig");
const grid_placement = @import("grid_placement.zig");
const intrinsic_width = @import("intrinsic_width.zig");
const grid_tracks = @import("grid_tracks.zig");
const scroll_extents = @import("scroll_extents.zig");

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;
const ExpandedTrackList = grid_template.ExpandedTrackList;
const expandTrackTemplate = grid_template.expandTrackTemplate;
const TrackSize = style.TrackSize;
const ensureGridRows = grid_placement.ensureGridRows;
const isFree = grid_placement.isFree;
const markOccupied = grid_placement.markOccupied;
const resolveColumnTracks = grid_tracks.resolveColumnTracks;
const rowTrackDef = grid_tracks.rowTrackDef;
const spanExtent = grid_tracks.spanExtent;
const spanHeight = grid_tracks.spanHeight;
const rowTrackAcceptsContent = grid_tracks.rowTrackAcceptsContent;
const clampRowTrackHeight = grid_tracks.clampRowTrackHeight;
const rowTrackFlexFactor = grid_tracks.rowTrackFlexFactor;

const PlacedItem = struct {
    id: NodeId,
    col: usize,
    col_span: usize,
    row: usize,
    row_span: usize,
    ascent: f32 = 0,
    descent: f32 = 0,
    saved_scroll_x: f32 = 0,
    saved_scroll_y: f32 = 0,
};

/// Lays out a CSS Grid container's in-flow children. Returns the container's content height.
pub fn layoutGrid(
    tree: *LayoutTree,
    container_id: NodeId,
    content_x: f32,
    content_y: f32,
    content_w: f32,
    containing_h: f32,
    measurer: TextMeasurer,
    depth: usize,
) LayoutError!f32 {
    if (depth > box.max_depth) return error.MaxDepthExceeded;
    const gs = tree.nodes.items[container_id].style;
    const col_gap = sizing.sanitizeNonNeg(gs.column_gap);
    const row_gap = sizing.sanitizeNonNeg(gs.row_gap);

    var expanded_cols: ExpandedTrackList = .{ .tracks = &.{} };
    defer expanded_cols.deinit(tree.allocator);
    if (gs.grid_template_columns.len == 0 and gs.grid_template_columns_spec.len > 0) {
        expanded_cols = try expandTrackTemplate(tree.allocator, gs.grid_template_columns_spec, content_w, col_gap);
    }
    const col_defs: []const TrackSize = if (gs.grid_template_columns.len > 0)
        gs.grid_template_columns
    else
        expanded_cols.tracks;

    const spec_h = sizing.contentSizeFromSpecified(gs, null, gs.height.resolve(containing_h)).h;
    var expanded_rows: ExpandedTrackList = .{ .tracks = &.{} };
    defer expanded_rows.deinit(tree.allocator);
    if (gs.grid_template_rows.len == 0 and gs.grid_template_rows_spec.len > 0) {
        expanded_rows = try expandTrackTemplate(tree.allocator, gs.grid_template_rows_spec, spec_h orelse 0, row_gap);
    }
    const row_defs: []const TrackSize = if (gs.grid_template_rows.len > 0)
        gs.grid_template_rows
    else
        expanded_rows.tracks;

    var col_count: usize = if (col_defs.len > 0) col_defs.len else 1;
    if (col_count > box.max_grid_tracks) return error.TooManyTracks;

    const child_count = tree.nodes.items[container_id].children.items.len;
    if (child_count == 0) return 0;

    // Collect in-flow items and compute required column count from explicit placements.
    var active: std.ArrayList(NodeId) = .empty;
    defer active.deinit(tree.allocator);
    for (0..child_count) |ci| {
        const cid = tree.nodes.items[container_id].children.items[ci];
        const s = tree.nodes.items[cid].style;
        if (s.display == .none) {
            tree.syncBoxes(cid, .{ .x = content_x, .y = content_y, .w = 0, .h = 0 });
            continue;
        }
        if (s.position == .absolute or s.position == .fixed) continue;
        try active.append(tree.allocator, cid);
        const c_span: usize = @max(1, s.grid_column_span);
        if (s.grid_column_start > 0) {
            const c_end = @as(usize, s.grid_column_start - 1) + c_span;
            if (c_end > col_count) col_count = c_end;
        } else if (c_span > col_count) {
            col_count = c_span;
        }
    }

    if (col_count > box.max_grid_tracks) return error.TooManyTracks;
    if (active.items.len == 0) return 0;

    // Track occupancy grid (row-major).
    var row_count: usize = @max(1, row_defs.len);
    var occupied: std.ArrayList(bool) = .empty;
    defer occupied.deinit(tree.allocator);
    try ensureGridRows(tree.allocator, &occupied, col_count, row_count);

    var placed: std.ArrayList(PlacedItem) = .empty;
    defer placed.deinit(tree.allocator);

    // 1. Place explicitly positioned items first.
    for (active.items) |cid| {
        const s = tree.nodes.items[cid].style;
        if (s.grid_column_start == 0 and s.grid_row_start == 0) continue;

        const c_span: usize = @max(1, s.grid_column_span);
        const r_span: usize = @max(1, s.grid_row_span);
        var col: usize = if (s.grid_column_start > 0) s.grid_column_start - 1 else 0;
        var row: usize = if (s.grid_row_start > 0) s.grid_row_start - 1 else 0;

        if (s.grid_row_start == 0) {
            const clamped_c_span = @min(c_span, col_count);
            while (true) {
                const need_rows = row + r_span;
                if (need_rows > row_count) {
                    if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                    row_count = need_rows;
                    try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
                }
                if (isFree(occupied.items, col_count, row, col, r_span, clamped_c_span)) break;
                row += 1;
            }
            markOccupied(occupied.items, col_count, row, col, r_span, clamped_c_span);
            try placed.append(tree.allocator, .{
                .id = cid,
                .col = col,
                .col_span = clamped_c_span,
                .row = row,
                .row_span = r_span,
            });
        } else if (s.grid_column_start == 0) {
            const need_rows = row + r_span;
            if (need_rows > row_count) {
                if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                row_count = need_rows;
                try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
            }
            while (true) {
                if (col + c_span > col_count) {
                    const new_cols = col + c_span;
                    if (new_cols > box.max_grid_tracks) return error.TooManyTracks;
                    if (row_count * new_cols > box.max_grid_cells) return error.TooManyCells;
                    try expandGridCols(tree.allocator, &occupied, col_count, new_cols, row_count);
                    col_count = new_cols;
                }
                if (isFree(occupied.items, col_count, row, col, r_span, c_span)) break;
                col += 1;
            }
            markOccupied(occupied.items, col_count, row, col, r_span, c_span);
            try placed.append(tree.allocator, .{
                .id = cid,
                .col = col,
                .col_span = c_span,
                .row = row,
                .row_span = r_span,
            });
        } else {
            const clamped_c_span = @min(c_span, col_count);
            const need_rows = row + r_span;
            if (need_rows > row_count) {
                if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                row_count = need_rows;
                try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
            }
            markOccupied(occupied.items, col_count, row, col, r_span, clamped_c_span);
            try placed.append(tree.allocator, .{
                .id = cid,
                .col = col,
                .col_span = clamped_c_span,
                .row = row,
                .row_span = r_span,
            });
        }
    }

    // 2. Auto-place remaining items in row-major order.
    var cursor_row: usize = 0;
    var cursor_col: usize = 0;
    for (active.items) |cid| {
        const s = tree.nodes.items[cid].style;
        if (s.grid_column_start != 0 or s.grid_row_start != 0) continue;

        const c_span: usize = @min(@max(1, s.grid_column_span), col_count);
        const r_span: usize = @max(1, s.grid_row_span);

        var placed_ok = false;
        while (!placed_ok) {
            if (cursor_col + c_span > col_count) {
                cursor_col = 0;
                cursor_row += 1;
            }
            const need_rows = cursor_row + r_span;
            if (need_rows > row_count) {
                if (need_rows * col_count > box.max_grid_cells) return error.TooManyCells;
                row_count = need_rows;
                try ensureGridRows(tree.allocator, &occupied, col_count, row_count);
            }
            if (isFree(occupied.items, col_count, cursor_row, cursor_col, r_span, c_span)) {
                markOccupied(occupied.items, col_count, cursor_row, cursor_col, r_span, c_span);
                try placed.append(tree.allocator, .{
                    .id = cid,
                    .col = cursor_col,
                    .col_span = c_span,
                    .row = cursor_row,
                    .row_span = r_span,
                });
                cursor_col += c_span;
                placed_ok = true;
            } else {
                cursor_col += 1;
            }
        }
    }

    // Compute per-column intrinsic contributions and track occupancy (for `auto-fit` collapse).
    var col_min_c: [box.max_grid_tracks]f32 = @splat(0);
    var col_max_c: [box.max_grid_tracks]f32 = @splat(0);
    var col_occupied: [box.max_grid_tracks]bool = @splat(false);

    for (placed.items) |it| {
        for (it.col..it.col + it.col_span) |c| {
            col_occupied[c] = true;
        }
        if (it.col_span == 1) {
            const s = tree.nodes.items[it.id].style;
            const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
            const iw = intrinsic_width.measureNodeIntrinsicWidths(tree, it.id, measurer, depth);
            const item_min = if (s.width.resolve(content_w)) |sw|
                (if (s.box_sizing == .border_box) sw + s.margin.horiz() else sw + extra_h)
            else
                iw.min_w + extra_h;
            const item_max = if (s.width.resolve(content_w)) |sw|
                (if (s.box_sizing == .border_box) sw + s.margin.horiz() else sw + extra_h)
            else
                iw.max_w + extra_h;
            col_min_c[it.col] = @max(col_min_c[it.col], item_min);
            col_max_c[it.col] = @max(col_max_c[it.col], item_max);
        }
    }

    // Resolve column widths (supporting minmax, min-content, max-content, fit-content, auto-fit collapse).
    var col_widths: [box.max_grid_tracks]f32 = @splat(0);
    var col_collapsed: [box.max_grid_tracks]bool = @splat(false);
    resolveColumnTracks(
        col_defs,
        col_count,
        content_w,
        col_gap,
        col_min_c[0..col_count],
        col_max_c[0..col_count],
        col_occupied[0..col_count],
        expanded_cols.auto_fit_start,
        expanded_cols.auto_fit_end,
        col_widths[0..col_count],
        col_collapsed[0..col_count],
    );

    // Precompute column X offsets (skipping gaps after collapsed auto-fit tracks).
    var col_x: [box.max_grid_tracks]f32 = @splat(0);
    var x_acc: f32 = 0;
    var seen_active_col = false;
    for (0..col_count) |c| {
        if (!col_collapsed[c]) {
            if (seen_active_col) x_acc += col_gap;
            col_x[c] = x_acc;
            x_acc += col_widths[c];
            seen_active_col = true;
        } else {
            col_x[c] = x_acc;
        }
    }

    // Resolve row heights: first initialize definite rows, then measure items, then resolve intrinsic/fr rows.
    const row_heights = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_heights);
    @memset(row_heights, 0);

    for (0..row_count) |r| {
        const tr: TrackSize = rowTrackDef(row_defs, r);
        row_heights[r] = switch (tr) {
            .px => |v| sizing.sanitizeNonNeg(v),
            .pct => |p| if (spec_h) |sh| sizing.sanitizeNonNeg(sh * p * 0.01) else 0,
            .minmax => |mm| switch (mm.min) {
                .px => |v| sizing.sanitizeNonNeg(v),
                .pct => |p| if (spec_h) |sh| sizing.sanitizeNonNeg(sh * p * 0.01) else 0,
                else => 0,
            },
            .fr, .auto, .min_content, .max_content, .fit_content => 0,
        };
    }

    const total_row_gaps: f32 = if (row_count > 1) row_gap * @as(f32, @floatFromInt(row_count - 1)) else 0;
    const avail_row_h: ?f32 = if (spec_h) |sh| @max(0.0, sh - total_row_gaps) else null;

    // Measure each item at its cell width (or shrink-to-fit width when non-stretch justify).
    for (placed.items) |*it| {
        const s = tree.nodes.items[it.id].style;
        const cell_w = spanExtent(col_widths[0..col_count], col_collapsed[0..col_count], it.col, it.col_span, col_gap);
        const cell_avail_h = spanHeight(row_heights, it.row, it.row_span, row_gap);

        const j_mode = s.effectiveJustify(gs.justify_items);
        const layout_w: f32 = if (j_mode != .stretch and s.width == .auto) blk: {
            const iw = intrinsic_width.measureNodeIntrinsicWidths(tree, it.id, measurer, depth);
            const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
            const avail_inner = @max(0.0, cell_w - extra_h);
            const stf = @min(@max(iw.min_w, avail_inner), iw.max_w);
            break :blk @min(cell_w, stf + extra_h);
        } else cell_w;

        it.saved_scroll_x = tree.nodes.items[it.id].scroll_x;
        it.saved_scroll_y = tree.nodes.items[it.id].scroll_y;
        const measure_h: f32 = if (s.height == .pct) 0.0 else cell_avail_h;
        try flow.layoutNode(tree, it.id, content_x, content_y, layout_w, measure_h, measurer, depth);

        const cg = tree.nodes.items[it.id].geom;
        const item_h = cg.margin.h;
        const raw_base = if (cg.baseline > 0) cg.baseline else cg.content.h;
        it.ascent = @min(cg.border.h, s.border.top + s.padding.top + raw_base);
        it.descent = @max(0.0, cg.border.h - it.ascent);

        if (it.row_span == 1) {
            const tr = rowTrackDef(row_defs, it.row);
            if (rowTrackAcceptsContent(tr, avail_row_h)) {
                row_heights[it.row] = @max(row_heights[it.row], clampRowTrackHeight(tr, item_h, spec_h));
            }
        }
    }

    // Account for baseline-aligned items in each row so row height accommodates max_ascent + max_descent.
    const row_max_ascent = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_max_ascent);
    @memset(row_max_ascent, 0);

    const row_max_descent = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_max_descent);
    @memset(row_max_descent, 0);

    const row_has_baseline = try tree.allocator.alloc(bool, row_count);
    defer tree.allocator.free(row_has_baseline);
    @memset(row_has_baseline, false);

    for (placed.items) |it| {
        if (it.row_span != 1) continue;
        const s = tree.nodes.items[it.id].style;
        if (s.effectiveAlign(gs.align_items) == .baseline) {
            row_has_baseline[it.row] = true;
            row_max_ascent[it.row] = @max(row_max_ascent[it.row], it.ascent + s.margin.top);
            row_max_descent[it.row] = @max(row_max_descent[it.row], it.descent + s.margin.bottom);
        }
    }
    for (0..row_count) |r| {
        if (row_has_baseline[r]) {
            const tr = rowTrackDef(row_defs, r);
            if (rowTrackAcceptsContent(tr, avail_row_h)) {
                row_heights[r] = @max(row_heights[r], clampRowTrackHeight(tr, row_max_ascent[r] + row_max_descent[r], spec_h));
            }
        }
    }

    // Multi-row spanning items distribute any deficit across their spanned intrinsic/auto/fr tracks.
    for (placed.items) |it| {
        if (it.row_span <= 1) continue;
        const item_h = tree.nodes.items[it.id].geom.margin.h;
        const cur_h = spanHeight(row_heights, it.row, it.row_span, row_gap);
        if (item_h <= cur_h) continue;

        var growable: usize = 0;
        for (it.row..it.row + it.row_span) |r| {
            if (rowTrackAcceptsContent(rowTrackDef(row_defs, r), avail_row_h)) {
                growable += 1;
            }
        }
        if (growable > 0) {
            const add = (item_h - cur_h) / @as(f32, @floatFromInt(growable));
            for (it.row..it.row + it.row_span) |r| {
                const tr = rowTrackDef(row_defs, r);
                if (rowTrackAcceptsContent(tr, avail_row_h)) {
                    row_heights[r] = clampRowTrackHeight(tr, row_heights[r] + add, spec_h);
                }
            }
        }
    }

    // Distribute remaining space to `fr` and `minmax(..., Xfr)` row tracks.
    var total_fr: f32 = 0;
    for (0..row_count) |r| {
        total_fr += rowTrackFlexFactor(rowTrackDef(row_defs, r));
    }
    if (total_fr > 0) {
        if (avail_row_h) |ah| {
            const frozen_fr = try tree.allocator.alloc(bool, row_count);
            defer tree.allocator.free(frozen_fr);
            @memset(frozen_fr, false);

            var fixed_sum: f32 = 0;
            for (0..row_count) |r| {
                if (rowTrackFlexFactor(rowTrackDef(row_defs, r)) == 0) fixed_sum += row_heights[r];
            }

            var iter: usize = 0;
            while (iter < row_count) : (iter += 1) {
                var active_fr: f32 = 0;
                var frozen_sum: f32 = 0;
                for (0..row_count) |r| {
                    const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                    if (f > 0) {
                        if (frozen_fr[r]) {
                            frozen_sum += row_heights[r];
                        } else {
                            active_fr += f;
                        }
                    }
                }
                if (active_fr <= 0) break;
                const rem = @max(0.0, ah - fixed_sum - frozen_sum);
                const fr_unit = rem / active_fr;

                var froze_any = false;
                for (0..row_count) |r| {
                    const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                    if (f > 0 and !frozen_fr[r]) {
                        const share = f * fr_unit;
                        if (share < row_heights[r]) {
                            frozen_fr[r] = true;
                            froze_any = true;
                        }
                    }
                }
                if (!froze_any) {
                    for (0..row_count) |r| {
                        const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                        if (f > 0 and !frozen_fr[r]) {
                            row_heights[r] = f * fr_unit;
                        }
                    }
                    break;
                }
            }
        } else {
            var fr_unit: f32 = 0;
            for (0..row_count) |r| {
                const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                if (f > 0) fr_unit = @max(fr_unit, row_heights[r] / f);
            }
            for (0..row_count) |r| {
                const f = rowTrackFlexFactor(rowTrackDef(row_defs, r));
                if (f > 0) row_heights[r] = @max(row_heights[r], f * fr_unit);
            }
        }
    }

    // Precompute row Y offsets.
    const row_y = try tree.allocator.alloc(f32, row_count);
    defer tree.allocator.free(row_y);
    var y_acc: f32 = 0;
    for (0..row_count) |r| {
        row_y[r] = y_acc;
        y_acc += row_heights[r] + row_gap;
    }

    // Final placement of each item inside its cell with `justify-self`, `align-self`, and `baseline`.
    for (placed.items) |it| {
        const s = tree.nodes.items[it.id].style;
        const cell_x = content_x + col_x[it.col];
        const cell_y = content_y + row_y[it.row];
        const cell_w = spanExtent(col_widths[0..col_count], col_collapsed[0..col_count], it.col, it.col_span, col_gap);
        const cell_h = spanHeight(row_heights, it.row, it.row_span, row_gap);

        const j_mode = s.effectiveJustify(gs.justify_items);
        const a_mode = s.effectiveAlign(gs.align_items);

        const needs_pct_relayout = (s.height == .pct) or (s.min_height == .pct) or (s.max_height == .pct);
        if (needs_pct_relayout) {
            const layout_w: f32 = if (j_mode != .stretch and s.width == .auto) blk: {
                const iw = intrinsic_width.measureNodeIntrinsicWidths(tree, it.id, measurer, depth);
                const extra_h = s.margin.horiz() + s.border.horiz() + s.padding.horiz();
                const avail_inner = @max(0.0, cell_w - extra_h);
                const stf = @min(@max(iw.min_w, avail_inner), iw.max_w);
                break :blk @min(cell_w, stf + extra_h);
            } else cell_w;
            try flow.layoutNode(tree, it.id, cell_x, cell_y, layout_w, cell_h, measurer, depth);
        }

        const cg = tree.nodes.items[it.id].geom;

        // Horizontal alignment (`justify-self` / `justify-items`).
        const avail_w = @max(0.0, cell_w - s.margin.horiz());
        var final_border_w = cg.border.w;
        var target_border_x = cell_x + s.margin.left;

        switch (j_mode) {
            .stretch => {
                if (s.width == .auto and s.effectiveAspectRatio() == null and tree.nodes.items[it.id].kind != .image) {
                    const pad_border_h = s.padding.horiz() + s.border.horiz();
                    const desired_cw = sizing.clampAxis(
                        @max(0.0, avail_w - pad_border_h),
                        s.min_width,
                        s.max_width,
                        cell_w,
                        s.box_sizing,
                        pad_border_h,
                    );
                    final_border_w = desired_cw + pad_border_h;
                }
            },
            .flex_start, .baseline => {},
            .center => target_border_x = cell_x + s.margin.left + (avail_w - final_border_w) * 0.5,
            .flex_end => target_border_x = cell_x + cell_w - s.margin.right - final_border_w,
        }

        // Vertical alignment (`align-self` / `align-items`).
        const avail_h = @max(0.0, cell_h - s.margin.vert());
        var final_border_h = cg.border.h;
        var target_border_y = cell_y + s.margin.top;

        switch (a_mode) {
            .stretch => {
                if (s.height == .auto and s.effectiveAspectRatio() == null and tree.nodes.items[it.id].kind != .image) {
                    const pad_border_v = s.padding.vert() + s.border.vert();
                    const desired_ch = sizing.clampAxis(
                        @max(0.0, avail_h - pad_border_v),
                        s.min_height,
                        s.max_height,
                        cell_h,
                        s.box_sizing,
                        pad_border_v,
                    );
                    final_border_h = desired_ch + pad_border_v;
                }
            },
            .flex_start => {},
            .center => target_border_y = cell_y + s.margin.top + (avail_h - final_border_h) * 0.5,
            .flex_end => target_border_y = cell_y + cell_h - s.margin.bottom - final_border_h,
            .baseline => {
                if (it.row_span == 1) {
                    const shift = @max(0.0, row_max_ascent[it.row] - (it.ascent + s.margin.top));
                    target_border_y = cell_y + s.margin.top + shift;
                }
            },
        }

        const dx = target_border_x - cg.border.x;
        const dy = target_border_y - cg.border.y;
        if (dx != 0 or dy != 0) {
            tree.shiftSubtree(it.id, dx, dy, depth);
        }

        if (final_border_w != cg.border.w or final_border_h != cg.border.h) {
            const shifted = tree.nodes.items[it.id].geom.content;
            tree.syncBoxes(it.id, .{
                .x = shifted.x,
                .y = shifted.y,
                .w = @max(0.0, final_border_w - s.padding.horiz() - s.border.horiz()),
                .h = @max(0.0, final_border_h - s.padding.vert() - s.border.vert()),
            });
        }
        if (s.overflow_x.clips() or s.overflow_y.clips()) {
            tree.nodes.items[it.id].scroll_x = it.saved_scroll_x;
            tree.nodes.items[it.id].scroll_y = it.saved_scroll_y;
            scroll_extents.finalizeScrollBounds(tree, it.id, depth);
        }
    }

    var total_h: f32 = 0;
    for (row_heights, 0..) |rh, r| {
        if (r > 0) total_h += row_gap;
        total_h += rh;
    }
    return total_h;
}

fn expandGridCols(
    allocator: std.mem.Allocator,
    occupied: *std.ArrayList(bool),
    old_cols: usize,
    new_cols: usize,
    rows: usize,
) LayoutError!void {
    if (new_cols <= old_cols) return;
    if (rows * new_cols > box.max_grid_cells) return error.TooManyCells;
    var next: std.ArrayList(bool) = .empty;
    errdefer next.deinit(allocator);
    try next.resize(allocator, rows * new_cols);
    @memset(next.items, false);
    for (0..rows) |r| {
        for (0..old_cols) |c| {
            next.items[r * new_cols + c] = occupied.items[r * old_cols + c];
        }
    }
    occupied.deinit(allocator);
    occupied.* = next;
}
