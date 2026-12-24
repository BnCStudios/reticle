const box = @import("box.zig");
const style_mod = @import("style.zig");
const tree_mod = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const intrinsic_width = @import("intrinsic_width.zig");

const NodeId = box.NodeId;
const LayoutTree = tree_mod.LayoutTree;
const TextMeasurer = text_measure.TextMeasurer;
const LayoutError = box.LayoutError;
const measureNodeIntrinsicWidths = intrinsic_width.measureNodeIntrinsicWidths;

pub const ActiveSpan = struct {
    col_start: usize,
    col_end: usize,
    row_end: usize,
};

pub const PlacedCell = struct {
    node_id: NodeId,
    row: usize,
    col: usize,
    row_span: usize,
    col_span: usize,
    natural_border_h: f32 = 0,
};

pub const IntrinsicWidths = struct {
    min_w: f32 = 0,
    max_w: f32 = 0,
};

fn cellSpecifiedBorderWidth(style: style_mod.LayoutStyle, basis: f32) ?f32 {
    const raw = style.width.resolve(basis) orelse return null;
    if (style.box_sizing == .border_box) return raw;
    return raw + style.padding.horiz() + style.border.horiz();
}

pub fn computeFixedColumnWidths(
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

pub fn computeAutoColumnWidths(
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
