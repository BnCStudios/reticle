//! Layout's block-axis phase after source-owned inherited columns settle.
//! Each leaf's fresh ordinary block measurement must bind the allocated
//! width and source anew. A negative row margin is retained in both its
//! geometry and its paint order, never silently clamped into non-overlap.
const std = @import("std");
const grid = @import("grid_tracks.zig");
const inline_columns = @import("intrinsic_column_subgrid.zig");
pub const Error = error{ UnprovedSubgridRowFlow, ExtentLimit };
const Source = inline_columns.Source;

pub const Insets = struct { start_64: u32 = 0, end_64: u32 = 0 };
pub const Rect = struct {
    x_64: i64,
    y_64: i64,
    width_64: u32,
    height_64: u32,

    pub fn bottom(self: Rect) i64 {
        return self.y_64 + self.height_64;
    }
};

pub const RowOwner = struct {
    source: Source,
    direct_parent: Source,
    inner_source: Source,
    inner_direct_parent: Source,
    // Fixed used padding/border for the explicit row carrier and the
    // real inner grid. Inline contribution edges have settled upstream.
    outer_block: Insets,
    inner_block: Insets,
    inner_margin_start_64: i32,
    inner_margin_end_64: i32,
    inner_margin_left_64: i32,
    inner_margin_right_64: i32,
    /// Supports normal/stretch and exact center; baseline is a different
    /// contribution phase, not a harmless paint adjustment.
    align_cells: enum { stretch, center },
};
pub const OwnedMeasurement = struct {
    source: Source,
    direct_parent: Source,
    measured_at_64: u32,
    /// Actual used border-box width within the admitted start-aligned area.
    /// E.g. a CSS fixed-width thumbnail need not stretch to fill an auto track.
    used_inline_64: u32,
    height_64: u32,
    block_size_stretchable: bool = false,
    // Ink overflow and any descendant action remain independent effects.
};
pub const Root = struct {
    source: Source,
    width_64: u32,
    row_gap_64: u32,
    columns: u8,
};
pub const RowGeometry = struct { outer_owner: Source, inner_owner: Source, outer: Rect, inner: Rect };
pub const CellGeometry = struct { source: Source, rect: Rect };
pub const Result = struct { block_extent_64: u32 };
const max_rows = 32;

fn limit(v: i64) Error!i64 {
    if (@abs(v) > grid.max_extent) return error.ExtentLimit;
    return v;
}
fn span(v: i64) Error!u32 {
    if (v < 0) return error.UnprovedSubgridRowFlow;
    return @intCast(try limit(v));
}

pub fn place(
    root: Root,
    rows: []const RowOwner,
    allocations: []const inline_columns.CellArea,
    cells: []const OwnedMeasurement,
    row_out: []RowGeometry,
    cell_out: []CellGeometry,
) Error!Result {
    const n = root.columns;
    if (root.source == 0 or root.width_64 == 0 or n == 0 or n > grid.max_tracks or
        rows.len == 0 or rows.len > max_rows or rows.len * n > grid.max_items or
        row_out.len != rows.len or allocations.len != rows.len * n or
        cells.len != allocations.len or cell_out.len != cells.len)
        return error.UnprovedSubgridRowFlow;
    _ = try limit(root.width_64);
    _ = try limit(root.row_gap_64);
    var placed_rows: [max_rows]RowGeometry = undefined;
    var placed_cells: [grid.max_items]CellGeometry = undefined;
    var last = root.source;
    var block_start: i64 = 0;
    for (rows, 0..) |row, at| {
        if (row.source <= last or row.direct_parent != root.source or row.inner_source <= row.source or
            row.inner_direct_parent != row.source)
            return error.UnprovedSubgridRowFlow;
        last = row.inner_source;
        const a = at * n;
        const b = a + n;
        var cells_block: u32 = 0;
        for (allocations[a..b], cells[a..b]) |area, measured| {
            if (area.source <= last or area.source != measured.source or measured.direct_parent != row.inner_source or
                area.width_64 != measured.measured_at_64 or measured.used_inline_64 > area.width_64 or
                (row.align_cells == .stretch and !measured.block_size_stretchable))
                return error.UnprovedSubgridRowFlow;
            _ = try limit(area.start_64);
            _ = try limit(area.width_64);
            _ = try limit(measured.height_64);
            last = area.source;
            cells_block = @max(cells_block, measured.height_64);
        }
        const inner_x = try limit(row.inner_margin_left_64);
        const inner_width = try span(@as(i64, root.width_64) - inner_x - row.inner_margin_right_64);
        if (inner_width == 0) return error.UnprovedSubgridRowFlow;
        const align_start = try limit(block_start + @as(i64, row.outer_block.start_64));
        const inner_y = try limit(align_start + row.inner_margin_start_64);
        const cells_y = try limit(inner_y + row.inner_block.start_64);
        const inner_h = try span(@as(i64, row.inner_block.start_64) + cells_block + row.inner_block.end_64);
        const inner: Rect = .{ .x_64 = inner_x, .y_64 = inner_y, .width_64 = inner_width, .height_64 = inner_h };
        const outer_end = try limit(inner.bottom() + row.inner_margin_end_64 + row.outer_block.end_64);
        const outer: Rect = .{ .x_64 = 0, .y_64 = block_start, .width_64 = root.width_64, .height_64 = try span(@max(0, outer_end - block_start)) };
        placed_rows[at] = .{ .outer_owner = row.source, .inner_owner = row.inner_source, .outer = outer, .inner = inner };
        for (allocations[a..b], cells[a..b], placed_cells[a..b]) |area, measured, *placed| {
            const y = switch (row.align_cells) {
                .stretch => cells_y,
                .center => at_center: {
                    const spacing = cells_block - measured.height_64;
                    if (spacing % 2 != 0) return error.UnprovedSubgridRowFlow;
                    break :at_center try limit(cells_y + spacing / 2);
                },
            };
            placed.* = .{
                .source = measured.source,
                .rect = .{ .x_64 = area.start_64, .y_64 = y, .width_64 = measured.used_inline_64, .height_64 = if (row.align_cells == .stretch) cells_block else measured.height_64 },
            };
        }
        block_start = try limit(outer.bottom() + if (at + 1 < rows.len) @as(i64, root.row_gap_64) else 0);
    }
    const result = Result{ .block_extent_64 = try span(block_start) };
    @memcpy(row_out, placed_rows[0..row_out.len]);
    @memcpy(cell_out, placed_cells[0..cell_out.len]);
    return result;
}

test "signed row paint boxes overlap while the normal extent stays distinct" {
    const header: RowOwner = .{ .source = 5, .direct_parent = 4, .inner_source = 6, .inner_direct_parent = 5, .outer_block = .{ .start_64 = 2 * 64 }, .inner_block = .{ .start_64 = 8 * 64, .end_64 = 10 * 64 }, .inner_margin_start_64 = -2 * 64, .inner_margin_end_64 = 0, .inner_margin_left_64 = -24 * 64, .inner_margin_right_64 = -24 * 64, .align_cells = .center };
    var body = header;
    body.source = 9;
    body.inner_source = 10;
    body.inner_direct_parent = 9;
    body.outer_block = .{};
    body.inner_block = .{ .start_64 = 18 * 64, .end_64 = 18 * 64 };
    const used = [_]inline_columns.CellArea{
        .{ .source = 7, .start_64 = 3 * 64, .width_64 = 32 * 64 },
        .{ .source = 8, .start_64 = 67 * 64, .width_64 = 53 * 64 },
        .{ .source = 11, .start_64 = 3 * 64, .width_64 = 32 * 64 },
        .{ .source = 12, .start_64 = 67 * 64, .width_64 = 53 * 64 },
    };
    var cells = [_]OwnedMeasurement{
        .{ .source = 7, .direct_parent = 6, .measured_at_64 = 32 * 64, .used_inline_64 = 32 * 64, .height_64 = 0 },
        .{ .source = 8, .direct_parent = 6, .measured_at_64 = 53 * 64, .used_inline_64 = 32 * 64, .height_64 = 15 * 64 },
        .{ .source = 11, .direct_parent = 10, .measured_at_64 = 32 * 64, .used_inline_64 = 31 * 64, .height_64 = 32 * 64 },
        .{ .source = 12, .direct_parent = 10, .measured_at_64 = 53 * 64, .used_inline_64 = 32 * 64, .height_64 = 20 * 64 },
    };
    const root: Root = .{ .source = 4, .width_64 = 1232 * 64, .row_gap_64 = 0, .columns = 2 };
    var rows: [2]RowGeometry = undefined;
    var out: [4]CellGeometry = undefined;
    const actual = try place(root, &.{ header, body }, &used, &cells, &rows, &out);
    try std.testing.expectEqual(@as(u32, 99 * 64), actual.block_extent_64);
    try std.testing.expectEqual(@as(u32, 33 * 64), rows[0].outer.height_64);
    try std.testing.expectEqual(@as(u32, 66 * 64), rows[1].outer.height_64);
    try std.testing.expectEqual(@as(u32, 1280 * 64), rows[1].inner.width_64);
    try std.testing.expectEqual(@as(i64, 2 * 64), rows[0].inner.bottom() - rows[1].inner.y_64);
    try std.testing.expectEqual(@as(i64, 31 * 64 + 18 * 64 + 6 * 64), out[3].rect.y_64);
    try std.testing.expectEqual(@as(u32, 31 * 64), out[2].rect.width_64);
    const old_rows = rows;
    const old_cells = out;
    cells[3].measured_at_64 += 1;
    try std.testing.expectError(error.UnprovedSubgridRowFlow, place(root, &.{ header, body }, &used, &cells, &rows, &out));
    try std.testing.expectEqualSlices(RowGeometry, &old_rows, &rows);
    try std.testing.expectEqualSlices(CellGeometry, &old_cells, &out);
}
