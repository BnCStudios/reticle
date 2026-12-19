const std = @import("std");
const box = @import("box.zig");
const flow = @import("flow.zig");

const NodeId = box.NodeId;
const LayoutTree = box.LayoutTree;
const LayoutError = box.LayoutError;
const TrackSize = box.TrackSize;
const TextMeasurer = box.TextMeasurer;

/// Parses a CSS grid track list string such as:
///   "100px 1fr 2fr"
///   "repeat(3, 1fr)"
///   "20% auto repeat(2, 50px)"
pub fn parseTrackList(allocator: std.mem.Allocator, spec: []const u8) LayoutError![]TrackSize {
    var tracks: std.ArrayList(TrackSize) = .empty;
    errdefer tracks.deinit(allocator);

    var i: usize = 0;
    while (i < spec.len) {
        while (i < spec.len and std.ascii.isWhitespace(spec[i])) : (i += 1) {}
        if (i >= spec.len) break;

        if (std.mem.startsWith(u8, spec[i..], "repeat(")) {
            i += 7;
            const close_rel = std.mem.indexOfScalar(u8, spec[i..], ')') orelse return error.InvalidTrackSpec;
            const inner = spec[i .. i + close_rel];
            i += close_rel + 1;

            const comma = std.mem.indexOfScalar(u8, inner, ',') orelse return error.InvalidTrackSpec;
            const count_str = std.mem.trim(u8, inner[0..comma], " \t\r\n");
            const unit_str = std.mem.trim(u8, inner[comma + 1 ..], " \t\r\n");
            const count = std.fmt.parseInt(usize, count_str, 10) catch return error.InvalidTrackSpec;
            if (count == 0) return error.InvalidTrackSpec;
            if (tracks.items.len + count > box.max_grid_tracks) return error.TooManyTracks;
            const parsed = parseSingleTrack(unit_str) orelse return error.InvalidTrackSpec;
            for (0..count) |_| {
                try tracks.append(allocator, parsed);
            }
            continue;
        }

        const start = i;
        while (i < spec.len and !std.ascii.isWhitespace(spec[i])) : (i += 1) {}
        const token = spec[start..i];
        const parsed = parseSingleTrack(token) orelse return error.InvalidTrackSpec;
        if (tracks.items.len >= box.max_grid_tracks) return error.TooManyTracks;
        try tracks.append(allocator, parsed);
    }

    return tracks.toOwnedSlice(allocator);
}

fn parseSingleTrack(raw: []const u8) ?TrackSize {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(t, "auto")) return .auto;
    if (std.mem.endsWith(u8, t, "fr")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .fr = v };
    }
    if (std.mem.endsWith(u8, t, "px")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 2]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .px = v };
    }
    if (std.mem.endsWith(u8, t, "%")) {
        const v = std.fmt.parseFloat(f32, t[0 .. t.len - 1]) catch return null;
        if (!std.math.isFinite(v) or v < 0) return null;
        return .{ .pct = v };
    }
    return null;
}

const PlacedCell = struct {
    id: NodeId,
    col: usize,
    row: usize,
    col_span: usize,
    row_span: usize,
};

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
    const cs = tree.nodes.items[container_id].style;
    const col_gap = box.sanitizeNonNeg(cs.column_gap);
    const row_gap = box.sanitizeNonNeg(cs.row_gap);

    const num_cols: usize = @max(1, @min(if (cs.grid_template_columns.len > 0) cs.grid_template_columns.len else 1, box.max_grid_tracks));
    const child_count = tree.nodes.items[container_id].children.items.len;
    if (child_count == 0) return 0;
    if (child_count > box.max_grid_cells) return error.TooManyCells;

    var placed: std.ArrayList(PlacedCell) = .empty;
    defer placed.deinit(tree.allocator);

    // Track occupancy grid (bounded).
    var occupied: std.AutoHashMapUnmanaged(u64, void) = .empty;
    defer occupied.deinit(tree.allocator);

    var auto_row: usize = 0;
    var auto_col: usize = 0;
    var max_row_count: usize = @max(1, @min(cs.grid_template_rows.len, box.max_grid_tracks));

    for (tree.nodes.items[container_id].children.items) |cid| {
        const s = tree.nodes.items[cid].style;
        if (s.display == .none or s.position == .absolute or s.position == .fixed) continue;

        const c_span: usize = @max(1, @min(@as(usize, s.grid_column_span), num_cols));
        const r_span: usize = @max(1, @min(@as(usize, s.grid_row_span), box.max_grid_tracks));

        var col: usize = 0;
        var row: usize = 0;
        if (s.grid_column_start > 0 and s.grid_row_start > 0) {
            col = @min(@as(usize, s.grid_column_start - 1), num_cols - 1);
            row = @min(@as(usize, s.grid_row_start - 1), box.max_grid_tracks - 1);
        } else if (s.grid_column_start > 0) {
            col = @min(@as(usize, s.grid_column_start - 1), num_cols - 1);
            row = auto_row;
            while (row < box.max_grid_tracks and !isFree(&occupied, col, row, c_span, r_span)) : (row += 1) {}
        } else {
            // Auto-placement scan.
            var found = false;
            var r = auto_row;
            while (r < box.max_grid_tracks and !found) : (r += 1) {
                var c: usize = if (r == auto_row) auto_col else 0;
                while (c + c_span <= num_cols) : (c += 1) {
                    if (isFree(&occupied, c, r, c_span, r_span)) {
                        col = c;
                        row = r;
                        found = true;
                        break;
                    }
                }
            }
            if (!found) {
                row = @min(max_row_count, box.max_grid_tracks - 1);
                col = 0;
            }
            auto_row = row;
            auto_col = col + c_span;
            if (auto_col >= num_cols) {
                auto_col = 0;
                auto_row += 1;
            }
        }

        const clamped_c_span = @min(c_span, num_cols - col);
        if (row + r_span > box.max_grid_tracks) return error.TooManyTracks;
        try markOccupied(tree.allocator, &occupied, col, row, clamped_c_span, r_span);
        max_row_count = @max(max_row_count, row + r_span);

        try placed.append(tree.allocator, .{
            .id = cid,
            .col = col,
            .row = row,
            .col_span = clamped_c_span,
            .row_span = r_span,
        });
    }

    if (placed.items.len == 0) return 0;

    // Resolve column widths.
    const col_widths = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_widths);
    resolveTracks(cs.grid_template_columns, num_cols, content_w, col_gap, col_widths);

    // Precompute column X offsets.
    const col_x = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_x);
    var cx: f32 = 0;
    for (0..num_cols) |c| {
        col_x[c] = cx;
        cx += col_widths[c] + col_gap;
    }

    // Measure each item inside its spanned column width to determine auto row heights.
    const row_heights = try tree.allocator.alloc(f32, max_row_count);
    defer tree.allocator.free(row_heights);
    for (0..max_row_count) |r| {
        if (r < cs.grid_template_rows.len) {
            row_heights[r] = switch (cs.grid_template_rows[r]) {
                .px => |v| box.sanitizeNonNeg(v),
                .pct => |p| box.sanitizeNonNeg(containing_h * p * 0.01),
                else => 0,
            };
        } else {
            row_heights[r] = 0;
        }
    }

    for (placed.items) |cell| {
        var span_w: f32 = 0;
        for (0..cell.col_span) |k| {
            if (k > 0) span_w += col_gap;
            span_w += col_widths[cell.col + k];
        }
        try flow.layoutNode(tree, cell.id, content_x + col_x[cell.col], content_y, span_w, containing_h, measurer, depth);
        const item_h = tree.nodes.items[cell.id].geom.margin.h;
        if (cell.row_span == 1) {
            row_heights[cell.row] = @max(row_heights[cell.row], item_h);
        } else {
            var cur_h: f32 = 0;
            for (0..cell.row_span) |k| {
                if (k > 0) cur_h += row_gap;
                cur_h += row_heights[cell.row + k];
            }
            if (item_h > cur_h) {
                const extra = (item_h - cur_h) / @as(f32, @floatFromInt(cell.row_span));
                for (0..cell.row_span) |k| row_heights[cell.row + k] += extra;
            }
        }
    }

    // Precompute row Y offsets.
    const row_y = try tree.allocator.alloc(f32, max_row_count);
    defer tree.allocator.free(row_y);
    var ry: f32 = 0;
    for (0..max_row_count) |r| {
        row_y[r] = ry;
        ry += row_heights[r] + (if (r + 1 < max_row_count) row_gap else 0);
    }

    // Final placement pass.
    for (placed.items) |cell| {
        const target_x = content_x + col_x[cell.col];
        const target_y = content_y + row_y[cell.row];
        const gm = tree.nodes.items[cell.id].geom.margin;
        tree.shiftSubtree(cell.id, target_x - gm.x, target_y - gm.y, depth);
    }

    return ry;
}

fn resolveTracks(defs: []const TrackSize, count: usize, available: f32, gap: f32, out: []f32) void {
    const gaps_total = if (count > 1) gap * @as(f32, @floatFromInt(count - 1)) else 0;
    const avail_after_gaps = @max(0.0, available - gaps_total);

    var fixed_used: f32 = 0;
    var total_fr: f32 = 0;
    var auto_count: usize = 0;

    for (0..count) |i| {
        const tr: TrackSize = if (i < defs.len) defs[i] else .auto;
        switch (tr) {
            .px => |v| {
                const val = box.sanitizeNonNeg(v);
                out[i] = val;
                fixed_used += val;
            },
            .pct => |p| {
                const val = box.sanitizeNonNeg(avail_after_gaps * p * 0.01);
                out[i] = val;
                fixed_used += val;
            },
            .fr => |f| {
                out[i] = 0;
                total_fr += box.sanitizeNonNeg(f);
            },
            .auto => {
                out[i] = 0;
                auto_count += 1;
            },
        }
    }

    const rem = @max(0.0, avail_after_gaps - fixed_used);
    if (total_fr > 0) {
        const fr_unit = rem / total_fr;
        for (0..count) |i| {
            const tr: TrackSize = if (i < defs.len) defs[i] else .auto;
            switch (tr) {
                .fr => |f| out[i] = box.sanitizeNonNeg(f) * fr_unit,
                .auto => {
                    if (auto_count > 0) out[i] = 0;
                },
                else => {},
            }
        }
    } else if (auto_count > 0) {
        const share = rem / @as(f32, @floatFromInt(auto_count));
        for (0..count) |i| {
            const tr: TrackSize = if (i < defs.len) defs[i] else .auto;
            if (tr == .auto) out[i] = share;
        }
    }
}

fn cellKey(col: usize, row: usize) u64 {
    return (@as(u64, row) << 32) | @as(u64, col);
}

fn isFree(occupied: *const std.AutoHashMapUnmanaged(u64, void), col: usize, row: usize, c_span: usize, r_span: usize) bool {
    for (0..r_span) |dr| {
        for (0..c_span) |dc| {
            if (occupied.contains(cellKey(col + dc, row + dr))) return false;
        }
    }
    return true;
}

fn markOccupied(
    allocator: std.mem.Allocator,
    occupied: *std.AutoHashMapUnmanaged(u64, void),
    col: usize,
    row: usize,
    c_span: usize,
    r_span: usize,
) LayoutError!void {
    for (0..r_span) |dr| {
        for (0..c_span) |dc| {
            try occupied.put(allocator, cellKey(col + dc, row + dr), {});
        }
    }
}

/// Basic CSS table layout for `table` -> `table_row` -> `table_cell` hierarchies.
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
    const ts = tree.nodes.items[table_id].style;
    const h_gap = box.sanitizeNonNeg(ts.column_gap);
    const v_gap = box.sanitizeNonNeg(ts.row_gap);

    var num_cols: usize = 0;
    for (tree.nodes.items[table_id].children.items) |row_id| {
        const rn = tree.nodes.items[row_id];
        if (rn.style.display == .none) continue;
        var row_cols: usize = 0;
        for (rn.children.items) |cell_id| {
            if (tree.nodes.items[cell_id].style.display == .none) continue;
            row_cols += 1;
        }
        num_cols = @max(num_cols, row_cols);
    }
    if (num_cols == 0) return 0;
    if (num_cols > box.max_grid_tracks) return error.TooManyTracks;

    const col_widths = try tree.allocator.alloc(f32, num_cols);
    defer tree.allocator.free(col_widths);
    @memset(col_widths, 0);

    // Gather explicit widths if present.
    var fixed_sum: f32 = 0;
    var flex_cols: usize = 0;
    for (tree.nodes.items[table_id].children.items) |row_id| {
        const rn = tree.nodes.items[row_id];
        if (rn.style.display == .none) continue;
        var ci: usize = 0;
        for (rn.children.items) |cell_id| {
            const cn = tree.nodes.items[cell_id];
            if (cn.style.display == .none) continue;
            if (cn.style.width.resolve(content_w)) |cw| {
                col_widths[ci] = @max(col_widths[ci], cw);
            }
            ci += 1;
        }
    }

    for (0..num_cols) |c| {
        if (col_widths[c] > 0) {
            fixed_sum += col_widths[c];
        } else {
            flex_cols += 1;
        }
    }
    const gaps_total = if (num_cols > 1) h_gap * @as(f32, @floatFromInt(num_cols - 1)) else 0;
    const rem_w = @max(0.0, content_w - gaps_total - fixed_sum);
    if (flex_cols > 0) {
        const share = rem_w / @as(f32, @floatFromInt(flex_cols));
        for (0..num_cols) |c| {
            if (col_widths[c] == 0) col_widths[c] = share;
        }
    }

    var cursor_y: f32 = 0;
    for (tree.nodes.items[table_id].children.items, 0..) |row_id, ri| {
        const rn = tree.nodes.items[row_id];
        if (rn.style.display == .none) continue;
        if (ri > 0 and cursor_y > 0) cursor_y += v_gap;

        var row_h: f32 = 0;
        var cursor_x: f32 = 0;
        var ci: usize = 0;
        for (rn.children.items) |cell_id| {
            if (tree.nodes.items[cell_id].style.display == .none) continue;
            const cw = col_widths[ci];
            try flow.layoutNode(tree, cell_id, content_x + cursor_x, content_y + cursor_y, cw, containing_h, measurer, depth + 1);
            const s = tree.nodes.items[cell_id].style;
            const inner_cw = @max(0.0, cw - s.padding.horiz() - s.border.horiz());
            const cc = tree.nodes.items[cell_id].geom.content;
            tree.syncBoxes(cell_id, .{ .x = cc.x, .y = cc.y, .w = inner_cw, .h = cc.h });
            row_h = @max(row_h, tree.nodes.items[cell_id].geom.border.h);
            cursor_x += cw + h_gap;
            ci += 1;
        }

        // Equalize all cells in the row to the tallest cell's border height.
        for (rn.children.items) |cell_id| {
            if (tree.nodes.items[cell_id].style.display == .none) continue;
            const s = tree.nodes.items[cell_id].style;
            const cc = tree.nodes.items[cell_id].geom.content;
            const inner_h = @max(0.0, row_h - s.padding.vert() - s.border.vert());
            tree.syncBoxes(cell_id, .{ .x = cc.x, .y = cc.y, .w = cc.w, .h = inner_h });
        }

        tree.syncBoxes(row_id, .{ .x = content_x, .y = content_y + cursor_y, .w = content_w, .h = row_h });
        cursor_y += row_h;
    }

    return cursor_y;
}
