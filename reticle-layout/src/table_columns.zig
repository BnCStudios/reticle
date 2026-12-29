//! The widths of the columns of a table.

const std = @import("std");
const box = @import("box.zig");
const content_width = @import("content_width.zig");
const intrinsic_width = @import("intrinsic_width.zig");
const sizing = @import("sizing.zig");
const style_mod = @import("style.zig");
const table_cells = @import("table_cells.zig");
const table_rows = @import("table_rows.zig");
const text_measure = @import("text_measure.zig");
const tree_mod = @import("tree.zig");

const Allocator = std.mem.Allocator;
const Cells = table_cells.Cells;
const LayoutError = box.LayoutError;
const LayoutTree = tree_mod.LayoutTree;
const NodeId = box.NodeId;
const TextMeasurer = text_measure.TextMeasurer;
const Widths = content_width.Widths;

fn cellSpecifiedBorderWidth(style: *const style_mod.LayoutStyle, basis: f32) ?f32 {
    const raw = style.width.resolve(basis) orelse return null;
    if (style.box_sizing == .border_box) return raw;
    return raw + style.padding.horiz() + style.border.horiz();
}

/// The columns of a table with `table-layout: fixed`, which the boxes for columns and the first row
/// decide (CSS 2, 17.5.2.1). `widths` starts as zeros.
pub fn computeFixedColumnWidths(tree: *const LayoutTree, cells: *const Cells, avail_cols_w: f32, h_space: f32, widths: []f32) void {
    var boxes = boxWidths(tree, cells, avail_cols_w);
    while (boxes.next()) |known| {
        for (widths[known.first..][0..known.span]) |*w| w.* = known.width;
    }
    for (cells.cells) |*cell| {
        if (cell.row != 0) break;
        const width = cellSpecifiedBorderWidth(&tree.nodes.items[cell.node_id].style, avail_cols_w) orelse continue;
        const span = widths[cell.col..][0..cell.col_span];
        const each = @max(0.0, width - h_space * table_cells.gaps(cell.col_span)) / @as(f32, @floatFromInt(span.len));
        for (span) |*w| if (w.* == 0) {
            w.* = each;
        };
    }

    var fixed_sum: f32 = 0;
    var auto_count: usize = 0;
    for (widths) |w| {
        fixed_sum += w;
        if (w == 0) auto_count += 1;
    }
    const rest = @max(0.0, avail_cols_w - fixed_sum);
    const share = rest / @as(f32, @floatFromInt(if (auto_count > 0) auto_count else @max(1, widths.len)));
    for (widths) |*w| if (auto_count == 0 or w.* == 0) {
        w.* += share;
    };
    wholeUnits(widths, @max(fixed_sum, avail_cols_w));
}

/// The columns of a table with `table-layout: auto` (CSS Tables 3, 3.8 and 3.9).
pub const AutoColumns = struct {
    /// By column.
    min: []f32,
    max: []f32,
    /// Whether the column, or some cell of only this column, has a width in its style.
    is_fixed: []bool,
    min_sum: f32 = 0,
    max_sum: f32 = 0,

    /// Measures the columns. Percentages of the cells refer to `avail_cols_w`.
    pub fn init(arena: Allocator, tree: *const LayoutTree, cells: *const Cells, avail_cols_w: f32, h_space: f32, measurer: TextMeasurer, depth: usize) LayoutError!AutoColumns {
        const self: AutoColumns = .{
            .min = try arena.alloc(f32, cells.columns),
            .max = try arena.alloc(f32, cells.columns),
            .is_fixed = try arena.alloc(bool, cells.columns),
        };
        @memset(self.min, 0);
        @memset(self.max, 0);
        @memset(self.is_fixed, false);

        var boxes = boxWidths(tree, cells, avail_cols_w);
        while (boxes.next()) |known| {
            @memset(self.max[known.first..][0..known.span], known.width);
            @memset(self.is_fixed[known.first..][0..known.span], true);
        }
        for (cells.cells) |*cell| {
            if (cell.col_span != 1) continue;
            const needed = try widthsOf(tree, cell.node_id, avail_cols_w, measurer, depth);
            if (needed.is_fixed) self.is_fixed[cell.col] = true;
            self.min[cell.col] = @max(self.min[cell.col], needed.min);
            self.max[cell.col] = @max(self.max[cell.col], needed.max);
        }

        const new_min = try arena.alloc(f32, cells.columns);
        const new_max = try arena.alloc(f32, cells.columns);
        for (try table_cells.spanning(arena, cells.cells, "col_span")) |i| {
            const cell = &cells.cells[i];
            // Each column is looked at several times.
            if (!tree.takeSpanSteps(8 * @as(u64, cell.col_span))) break;
            const needed = try widthsOf(tree, cell.node_id, avail_cols_w, measurer, depth);
            const space = h_space * table_cells.gaps(cell.col_span);
            self.share(needed.min - space, cell.col, new_min[cell.col..][0..cell.col_span]);
            self.share(needed.max - space, cell.col, new_max[cell.col..][0..cell.col_span]);
            for (cell.col..cell.col + cell.col_span) |c| {
                self.min[c] = @max(self.min[c], new_min[c]);
                self.max[c] = @max(self.max[c], self.min[c], new_max[c]);
            }
        }

        var out = self;
        for (self.min, self.max) |min, max| {
            out.min_sum += min;
            out.max_sum += max;
        }
        return out;
    }

    /// Shares `width` between all columns.
    pub fn distribute(self: *const AutoColumns, width: f32, out: []f32) void {
        self.share(width, 0, out);
    }

    /// Shares `width` between the columns from `first` on that `out` is for. None gets less than it needs.
    fn share(self: *const AutoColumns, width: f32, first: usize, out: []f32) void {
        const min = self.min[first..][0..out.len];
        const max = self.max[first..][0..out.len];
        const is_fixed = self.is_fixed[first..][0..out.len];
        var min_sum: f32 = 0;
        var max_sum: f32 = 0;
        for (min, max) |least, most| {
            min_sum += least;
            max_sum += most;
        }
        if (width <= min_sum) return @memcpy(out, min);
        if (width < max_sum) {
            const part = (width - min_sum) / (max_sum - min_sum);
            for (out, min, max) |*w, least, most| w.* = least + (most - least) * part;
            return wholeUnits(out, width);
        }

        // The columns without a width of their own share the rest by the width that they have.
        var auto_count: usize = 0;
        var auto_sum: f32 = 0;
        for (max, is_fixed) |most, fixed| {
            if (fixed) continue;
            auto_count += 1;
            auto_sum += most;
        }
        const all = auto_count == 0;
        const sum = if (all) max_sum else auto_sum;
        const sharers: f32 = @floatFromInt(@max(1, if (all) out.len else auto_count));
        const rest = width - max_sum;
        for (out, max, is_fixed) |*w, most, fixed| {
            w.* = most;
            if (fixed and !all) continue;
            w.* += if (sum > 0) rest * (most / sum) else rest / sharers;
        }
        wholeUnits(out, width);
    }
};

const BoxWidth = struct { first: usize, span: usize, width: f32 };

const BoxWidths = struct {
    tree: *const LayoutTree,
    boxes: []const table_rows.Columns,
    basis: f32,

    fn next(self: *BoxWidths) ?BoxWidth {
        while (self.boxes.len > 0) {
            const box_of = self.boxes[0];
            self.boxes = self.boxes[1..];
            const width = self.tree.nodes.items[box_of.node_id].style.width.resolve(self.basis) orelse continue;
            if (width > 0) return .{ .first = box_of.first, .span = box_of.span, .width = width };
        }
        return null;
    }
};

/// The widths that the boxes for columns give each of theirs. Later ones win.
fn boxWidths(tree: *const LayoutTree, cells: *const Cells, basis: f32) BoxWidths {
    return .{ .tree = tree, .boxes = cells.column_boxes, .basis = basis };
}

/// Leaves out what is less than a 64th of a pixel. The last column that got such a part has all of these.
fn wholeUnits(widths: []f32, sum: f32) void {
    var last: ?usize = null;
    var before: f32 = 0;
    for (widths, 0..) |*w, i| {
        const whole = style_mod.snap(w.*);
        if (whole != w.*) last = i;
        w.* = whole;
        before += whole;
    }
    if (last) |i| widths[i] += style_mod.snap(@max(0, sum - before));
}

fn widthsOf(tree: *const LayoutTree, id: NodeId, basis: f32, measurer: TextMeasurer, depth: usize) LayoutError!struct { min: f32, max: f32, is_fixed: bool } {
    const s = &tree.nodes.items[id].style;
    const inner = try intrinsic_width.measure(tree, id, .{}, measurer, depth + 1);
    const own = s.padding.horiz() + s.border.horiz();
    // The share of a column has all of the cell in it, unless the layout is fixed.
    const specified = if (s.width.isRelative()) s.width.resolve(basis) else cellSpecifiedBorderWidth(s, basis);
    const min = inner.min_w + own;
    return .{ .min = min, .max = @max(min, specified orelse inner.max_w + own), .is_fixed = specified != null };
}

/// The least width of the content box of a table that its captions, which are as wide as its border
/// box, leave it.
pub fn captionsWidth(tree: *const LayoutTree, table_id: NodeId, rows: *const table_rows.Rows, measurer: TextMeasurer, depth: usize) LayoutError!f32 {
    var out: f32 = 0;
    for ([2][]const NodeId{ rows.top_captions, rows.bottom_captions }) |captions| for (captions) |id| {
        out = @max(out, (try content_width.outerWidths(tree, id, .{}, measurer, depth + 1)).min_w);
    };
    const s = &tree.nodes.items[table_id].style;
    return @max(0, out - s.padding.horiz() - s.border.horiz());
}

/// The widths that the content box of a table can have.
pub fn measureTable(tree: *const LayoutTree, id: NodeId, measurer: TextMeasurer, depth: usize) LayoutError!Widths {
    var arena: std.heap.ArenaAllocator = .init(tree.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = try table_rows.collect(a, tree, id);
    const cells = try table_cells.place(a, tree, &rows, false);
    const least = try captionsWidth(tree, id, &rows, measurer, depth);
    if (cells.columns == 0) return .{ .min_w = least, .max_w = least };
    const space = Space.of(&tree.nodes.items[id].style);
    const columns = try AutoColumns.init(a, tree, &cells, style_mod.indefinite, space.between_x, measurer, depth + 1);
    const gaps = 2 * space.around_x + space.between_x * table_cells.gaps(cells.columns);
    return .{ .min_w = @max(least, columns.min_sum + gaps), .max_w = @max(least, columns.max_sum + gaps) };
}

/// The space between the cells of a table and around all of them.
pub const Space = struct {
    between_x: f32 = 0,
    between_y: f32 = 0,
    around_x: f32 = 0,
    around_y: f32 = 0,

    pub fn of(s: *const style_mod.LayoutStyle) Space {
        if (s.border_collapse != .separate) return .{};
        const x = sizing.sanitizeNonNeg(s.border_spacing_x);
        const y = sizing.sanitizeNonNeg(s.border_spacing_y);
        return .{ .between_x = x, .between_y = y, .around_x = x, .around_y = y };
    }
};
