//! A bounded, transactional layout recipe for the positioned list source
//! cohort. Native text/replaced/block measures are capability callbacks.
//! The plan has no raster, new network, scroll or public action authority.
const std = @import("std");
const layout = @import("layout");
const owner = @import("owned_intrinsic_grid_list.zig");
const inline_cols = layout.IntrinsicColumnSubgrid;
const block = layout.OwnedSubgridRowFlow;
const hold = error.UnprovedPositionedGridList;

pub const Inline = struct {
    gap_64: ?u32,
    start: inline_cols.Edge,
    end: inline_cols.Edge,
};
pub const UsedRow = struct {
    outer_owner: u16,
    nested_owner: u16,
    outer: Inline,
    inner: Inline,
    outer_block: block.Insets,
    inner_block: block.Insets,
    inner_start_margin_64: i32,
    inner_end_margin_64: i32,
    center_block: bool,
};
pub const MinMax = struct { source: u16, min_64: u32, max_64: u32 };
pub const Provider = struct {
    ctx: *const anyopaque,
    row: *const fn (*const anyopaque, u16, u16) ?UsedRow,
    contributions: *const fn (*const anyopaque, u16) ?MinMax,
    measure: *const fn (*const anyopaque, u16, u32) ?block.OwnedMeasurement,
};
pub const State = struct {
    source: u16,
    generation: u32,
    width_64: u32,
    column_gap_64: u32,
    row_gap_64: u32,
    stretch_auto_tracks: bool,
};

pub const Plan = struct {
    scope: State,
    columns: inline_cols.Result,
    rows: []block.RowGeometry,
    cells: []block.CellGeometry,
    /// Links retain identity, including rows whose box will be clipped.
    /// The normal painter/interaction projector owns their final publication.
    action_sources: []?u16,
    block_extent_64: u32,

    pub fn deinit(self: *Plan, out: std.mem.Allocator) void {
        out.free(self.rows);
        out.free(self.cells);
        out.free(self.action_sources);
        self.* = undefined;
    }
};

fn source(node: u16) u32 {
    // The layout engine's typed source IDs use one-based DOM identities.
    return @as(u32, node) + 1;
}

fn lineage(node: u16, parent: u16, count: u8, axes: Inline) inline_cols.Branch {
    return .{ .source = source(node), .direct_parent = source(parent), .first_track = 0, .track_count = count, .gap_64 = axes.gap_64, .start = axes.start, .end = axes.end };
}

/// The ordinary scheduler calls this once the actual containing inline
/// measure exists. None of the caller's arrays or paint state may mutate
/// during provider observations. An invalid late measurement leaves no plan.
pub fn solve(allocator: std.mem.Allocator, shell: *const owner.Bound, state: State, native: Provider) !Plan {
    const rows_len = shell.count;
    const col_count = shell.columns;
    const cells_len = shell.cells;
    if (shell.root != state.source or state.generation == 0 or state.width_64 == 0 or
        rows_len == 0 or col_count == 0 or rows_len > shell.lanes.len or cells_len > shell.sources.len or
        @as(u16, rows_len) * col_count != cells_len)
        return hold;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const scratch = arena.allocator();
    const chains = try scratch.alloc([2]inline_cols.Branch, rows_len);
    const flat = try scratch.alloc(inline_cols.Cell, cells_len);
    const rows = try scratch.alloc(inline_cols.Row, rows_len);
    const block_owners = try scratch.alloc(block.RowOwner, rows_len);
    for (shell.lanes[0..rows_len], 0..) |row, i| {
        const fresh = native.row(native.ctx, row.row, row.inner) orelse return hold;
        if (fresh.outer_owner != row.row or fresh.nested_owner != row.inner or row.first_cell != i * col_count)
            return hold;
        if (fresh.outer.start.margin_64 != 0 or fresh.outer.end.margin_64 != 0)
            return hold;
        chains[i] = .{ lineage(row.row, shell.root, col_count, fresh.outer), lineage(row.inner, row.row, col_count, fresh.inner) };
        const start = row.first_cell;
        const stop = start + col_count;
        for (shell.sources[start..stop], flat[start..stop], 0..) |node, *dest, column| {
            const widths = native.contributions(native.ctx, node) orelse return hold;
            if (widths.source != node) return hold;
            dest.* = .{ .source = source(node), .direct_parent = source(row.inner), .column = @intCast(column), .minimum_64 = widths.min_64, .maximum_64 = widths.max_64 };
        }
        rows[i] = .{ .lineage = &chains[i], .cells = flat[start..stop] };
        block_owners[i] = .{
            .source = source(row.row),
            .direct_parent = source(shell.root),
            .inner_source = source(row.inner),
            .inner_direct_parent = source(row.row),
            .outer_block = fresh.outer_block,
            .inner_block = fresh.inner_block,
            .inner_margin_start_64 = fresh.inner_start_margin_64,
            .inner_margin_end_64 = fresh.inner_end_margin_64,
            .inner_margin_left_64 = fresh.inner.start.margin_64,
            .inner_margin_right_64 = fresh.inner.end.margin_64,
            .align_cells = if (fresh.center_block) .center else .stretch,
        };
    }
    const areas = try scratch.alloc(inline_cols.CellArea, cells_len);
    const columns = try inline_cols.solve(.{ .source = source(shell.root), .track_count = col_count, .available_64 = state.width_64, .gap_64 = state.column_gap_64, .stretch_auto_tracks = state.stretch_auto_tracks }, rows, areas);
    const measurements = try scratch.alloc(block.OwnedMeasurement, cells_len);
    for (areas, shell.sources[0..cells_len], measurements) |area, node, *dest| {
        if (area.source != source(node)) return hold;
        dest.* = native.measure(native.ctx, node, area.width_64) orelse return hold;
    }
    const row_out = try allocator.alloc(block.RowGeometry, rows_len);
    errdefer allocator.free(row_out);
    const cell_out = try allocator.alloc(block.CellGeometry, cells_len);
    errdefer allocator.free(cell_out);
    const actions = try allocator.alloc(?u16, rows_len);
    errdefer allocator.free(actions);
    const result = try block.place(.{ .source = source(shell.root), .width_64 = state.width_64, .row_gap_64 = state.row_gap_64, .columns = col_count }, block_owners, areas, measurements, row_out, cell_out);
    for (shell.lanes[0..rows_len], actions) |lane, *dest|
        dest.* = lane.navigation_source;
    return .{ .scope = state, .columns = columns, .rows = row_out, .cells = cell_out, .action_sources = actions, .block_extent_64 = result.block_extent_64 };
}

const Fixture = struct {
    fail_width: bool,
    fn row(_: *const anyopaque, outer: u16, nested: u16) ?UsedRow {
        const edge: inline_cols.Edge = .{ .margin_64 = -3 * 64, .padding_64 = 3 * 64, .border_64 = 64 };
        return .{ .outer_owner = outer, .nested_owner = nested, .outer = .{ .gap_64 = null, .start = .{}, .end = .{} }, .inner = .{ .gap_64 = 12 * 64, .start = edge, .end = edge }, .outer_block = .{}, .inner_block = .{ .start_64 = 4 * 64, .end_64 = 4 * 64 }, .inner_start_margin_64 = -2 * 64, .inner_end_margin_64 = 0, .center_block = true };
    }
    fn contributions(_: *const anyopaque, cell: u16) ?MinMax {
        return .{ .source = cell, .min_64 = 24 * 64, .max_64 = 32 * 64 };
    }
    fn measure(ctx: *const anyopaque, node: u16, basis: u32) ?block.OwnedMeasurement {
        const self: *const Fixture = @ptrCast(@alignCast(ctx));
        return .{ .source = source(node), .direct_parent = source(4), .measured_at_64 = basis + @as(u32, @intFromBool(self.fail_width and node == 6)), .used_inline_64 = basis, .height_64 = if (node == 6) 20 * 64 else 12 * 64 };
    }
};
test "one source transaction projects natural width before height, never stale claim" {
    var shell: owner.Bound = .{ .root = 1, .parent = 0, .columns = 2, .count = 1, .cells = 2 };
    shell.lanes[0] = .{ .row = 3, .inner = 4, .first_cell = 0, .navigation_source = 4, .trailing_empty_auto_rows = 2 };
    shell.sources[0..2].* = .{ 5, 6 };
    var f: Fixture = .{ .fail_width = false };
    const provider: Provider = .{ .ctx = &f, .row = Fixture.row, .contributions = Fixture.contributions, .measure = Fixture.measure };
    const state: State = .{ .source = 1, .generation = 1, .width_64 = 90 * 64, .column_gap_64 = 0, .row_gap_64 = 0, .stretch_auto_tracks = true };
    const a = std.testing.allocator;
    var got = try solve(a, &shell, state, provider);
    defer got.deinit(a);
    try std.testing.expectEqual(@as(u32, 26 * 64), got.block_extent_64);
    try std.testing.expectEqual(@as(?u16, 4), got.action_sources[0]);
    try std.testing.expectEqual(@as(u32, 96 * 64), got.rows[0].inner.width_64);
    f.fail_width = true;
    try std.testing.expectError(error.UnprovedSubgridRowFlow, solve(a, &shell, state, provider));
}
