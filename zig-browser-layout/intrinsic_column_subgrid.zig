//! Two-pass inline sizing for complete row cohorts with all-auto columns.
//! CSS Grid 2 §9, §12.5–12.8. Source-owned nonspanning contributions;
//! no parent width observations, paint, or synthesized cell demands.
const std = @import("std");
const grid = @import("grid_tracks.zig");
const intrinsic = @import("grid_intrinsic_tracks.zig");

pub const Error = error{ UnprovedIntrinsicSubgrid, ExtentLimit };
pub const Source = u32;
pub const Edge = struct {
    margin_64: i32 = 0,
    padding_64: u32 = 0,
    border_64: u32 = 0,

    fn used(self: Edge) Error!i64 {
        if (@abs(self.margin_64) > grid.max_extent or self.padding_64 > grid.max_extent or self.border_64 > grid.max_extent)
            return error.ExtentLimit;
        return @as(i64, self.margin_64) + @as(i64, self.padding_64) + @as(i64, self.border_64);
    }
};
pub const Branch = struct {
    source: Source,
    direct_parent: Source,
    /// Resolved authored lines, including 1/-1. No implicit columns.
    first_track: u8,
    track_count: u8,
    /// null inherits the parent's used column gap for this axis.
    gap_64: ?u32 = null,
    start: Edge = .{},
    end: Edge = .{},
};
pub const Cell = struct {
    source: Source,
    direct_parent: Source,
    column: u8,
    /// Real outer minimum and max-content contributions. Definite space only.
    minimum_64: u32,
    maximum_64: u32,
};
pub const Row = struct { lineage: []const Branch, cells: []const Cell };
pub const Root = struct {
    source: Source,
    track_count: u8,
    available_64: u32,
    gap_64: u32 = 0,
    stretch_auto_tracks: bool = true,
};
pub const CellArea = struct {
    source: Source,
    /// Signed relative to the original column-space origin; no clipping.
    start_64: i64,
    width_64: u32,
};
pub const Result = struct {
    tracks: [grid.max_tracks]grid.Slice = undefined,
    track_count: u8,
    extent_64: u32,

    pub fn sizes(self: *const Result) []const grid.Slice {
        return self.tracks[0..self.track_count];
    }
};
const Adjust = struct {
    start: [grid.max_tracks]i64 = @splat(0),
    end: [grid.max_tracks]i64 = @splat(0),
};

fn bounded(value: i64) Error!i64 {
    if (@abs(value) > grid.max_extent) return error.ExtentLimit;
    return value;
}
fn nextOwner(last: *Source, value: Source, actual_parent: Source, parent: Source) Error!void {
    if (value <= last.* or actual_parent != parent) return error.UnprovedIntrinsicSubgrid;
    last.* = value;
}
fn adjustRow(root: Root, row: Row, last: *Source) Error!Adjust {
    const n = root.track_count;
    if (row.lineage.len == 0 or row.lineage.len > 4 or row.cells.len != n)
        return error.UnprovedIntrinsicSubgrid;
    var out: Adjust = .{};
    var parent = root.source;
    var current = root.gap_64;
    for (row.lineage) |owner| {
        try nextOwner(last, owner.source, owner.direct_parent, parent);
        if (owner.first_track != 0 or owner.track_count != n)
            return error.UnprovedIntrinsicSubgrid;
        const next = owner.gap_64 orelse current;
        if (next > grid.max_extent) return error.ExtentLimit;
        const change = @as(i64, next) - current;
        // Never round half a layout unit independently on each side.
        if (@mod(change, 2) != 0) return error.UnprovedIntrinsicSubgrid;
        const half = @divExact(change, 2);
        const start = try owner.start.used();
        const end = try owner.end.used();
        for (0..n) |j| {
            out.start[j] = try bounded(out.start[j] + if (j == 0) start else half);
            out.end[j] = try bounded(out.end[j] + if (j + 1 == n) end else half);
        }
        parent = owner.source;
        current = next;
    }
    for (row.cells, 0..) |item, col| {
        try nextOwner(last, item.source, item.direct_parent, parent);
        if (item.column != col or item.minimum_64 > item.maximum_64)
            return error.UnprovedIntrinsicSubgrid;
        if (item.maximum_64 > grid.max_extent) return error.ExtentLimit;
    }
    return out;
}
fn outer(value: u32, a: i64, b: i64) Error!u32 {
    const measured = @as(i64, value) + a + b;
    if (measured > grid.max_extent) return error.ExtentLimit;
    return @intCast(@max(0, measured));
}
/// Invalid or unsupported rows leave the entire returned-cell buffer
/// untouched. Ordinary block, effects and hit publication are separate.
pub fn solve(root: Root, rows: []const Row, cells_out: []CellArea) Error!Result {
    const n = root.track_count;
    if (root.source == 0 or n == 0 or n > grid.max_tracks or root.available_64 == 0)
        return error.UnprovedIntrinsicSubgrid;
    if (root.available_64 > grid.max_extent or root.gap_64 > grid.max_extent) return error.ExtentLimit;
    if (rows.len == 0 or rows.len > 32 or rows.len * n > grid.max_items or cells_out.len != rows.len * n)
        return error.UnprovedIntrinsicSubgrid;
    var min: [grid.max_tracks]u32 = @splat(0);
    var max: [grid.max_tracks]u32 = @splat(0);
    var source = root.source;
    for (rows) |row| {
        const shims = try adjustRow(root, row, &source);
        for (row.cells, 0..) |item, i| {
            min[i] = @max(min[i], try outer(item.minimum_64, shims.start[i], shims.end[i]));
            max[i] = @max(max[i], try outer(item.maximum_64, shims.start[i], shims.end[i]));
        }
    }
    var sizes: [grid.max_tracks]u32 = undefined;
    const used = intrinsic.settleNonSpanningAuto(min[0..n], max[0..n], .{
        .available_64 = root.available_64,
        .gap_64 = root.gap_64,
        .stretch = root.stretch_auto_tracks,
    }, sizes[0..n]) catch |err| switch (err) {
        error.InputLimit => return error.ExtentLimit,
        else => return error.UnprovedIntrinsicSubgrid,
    };
    var result: Result = .{ .track_count = n, .extent_64 = used };
    var next: u32 = 0;
    for (sizes[0..n], 0..) |width, i| {
        result.tracks[i] = .{ .offset = next, .size = width };
        next += width;
        if (i + 1 < n) next += root.gap_64;
    }
    var staged: [grid.max_items]CellArea = undefined;
    source = root.source;
    for (rows, 0..) |row, y| {
        const shims = try adjustRow(root, row, &source);
        for (row.cells, 0..) |item, i| {
            const slot = result.tracks[i];
            const x = try bounded(@as(i64, slot.offset) + shims.start[i]);
            const width = @as(i64, slot.size) - shims.start[i] - shims.end[i];
            if (width < 0 or width > grid.max_extent) return error.UnprovedIntrinsicSubgrid;
            staged[y * n + i] = .{ .source = item.source, .start_64 = x, .width_64 = @intCast(width) };
        }
    }
    @memcpy(cells_out, staged[0..cells_out.len]);
    return result;
}

fn demand(id: Source, parent: Source, col: u8, min: u32, max: u32) Cell {
    return .{ .source = id, .direct_parent = parent, .column = col, .minimum_64 = min * 64, .maximum_64 = max * 64 };
}

test "cross-row maxima feed inherited gaps and signed edges before placement" {
    const edge: Edge = .{ .margin_64 = -24 * 64, .padding_64 = 24 * 64, .border_64 = 3 * 64 };
    const ao: Branch = .{ .source = 2, .direct_parent = 1, .first_track = 0, .track_count = 5 };
    const ai: Branch = .{ .source = 3, .direct_parent = 2, .first_track = 0, .track_count = 5, .gap_64 = 32 * 64, .start = edge, .end = edge };
    const bo: Branch = .{ .source = 9, .direct_parent = 1, .first_track = 0, .track_count = 5 };
    const bi: Branch = .{ .source = 10, .direct_parent = 9, .first_track = 0, .track_count = 5, .gap_64 = 32 * 64, .start = edge, .end = edge };
    const a = [_]Cell{ demand(4, 3, 0, 32, 32), demand(5, 3, 1, 53, 53), demand(6, 3, 2, 61, 61), demand(7, 3, 3, 168, 168), demand(8, 3, 4, 220, 721) };
    const b = [_]Cell{ demand(11, 10, 0, 32, 32), demand(12, 10, 1, 45, 45), demand(13, 10, 2, 123, 123), demand(14, 10, 3, 143, 143), demand(15, 10, 4, 140, 325) };
    const rows = [_]Row{ .{ .lineage = &.{ ao, ai }, .cells = &a }, .{ .lineage = &.{ bo, bi }, .cells = &b } };
    var cells: [10]CellArea = undefined;
    const wide = try solve(.{ .source = 1, .track_count = 5, .available_64 = 1232 * 64 }, &rows, &cells);
    try std.testing.expectEqual(@as(u32, 1232 * 64), wide.extent_64);
    for (wide.sizes(), [_]u32{ 51 * 64 + 12, 85 * 64 + 13, 155 * 64 + 13, 200 * 64 + 13, 740 * 64 + 13 }) |track, exact|
        try std.testing.expectEqual(exact, track.size);
    try std.testing.expectEqual(@as(i64, 3 * 64), cells[0].start_64);
    try std.testing.expectEqual(@as(i64, (51 + 16) * 64 + 12), cells[1].start_64);
    try std.testing.expectEqual(@as(u32, 721 * 64 + 13), cells[4].width_64);
    try std.testing.expectEqual(cells[2].width_64, cells[7].width_64);
    const narrow = try solve(.{ .source = 1, .track_count = 5, .available_64 = 850 * 64 }, &rows, &cells);
    try std.testing.expectEqual(@as(u32, 850 * 64), narrow.extent_64);
    try std.testing.expectEqual(@as(u32, (850 - 51 - 85 - 155 - 200) * 64), narrow.sizes()[4].size);
}

test "negative delta and inherited gap preserve endpoint meaning" {
    const row: Row = .{
        .lineage = &.{
            .{ .source = 2, .direct_parent = 1, .first_track = 0, .track_count = 2, .gap_64 = 4 * 64 },
            .{ .source = 3, .direct_parent = 2, .first_track = 0, .track_count = 2 },
        },
        .cells = &.{ demand(4, 3, 0, 20, 20), demand(5, 3, 1, 30, 30) },
    };
    var cells: [2]CellArea = undefined;
    const res = try solve(.{ .source = 1, .track_count = 2, .available_64 = 65 * 64, .gap_64 = 10 * 64, .stretch_auto_tracks = false }, &.{row}, &cells);
    try std.testing.expectEqual(@as(u32, 54 * 64), res.extent_64);
    try std.testing.expectEqual(@as(u32, 20 * 64), cells[0].width_64);
    try std.testing.expectEqual(@as(i64, 24 * 64), cells[1].start_64);
}

test "late wrong owner, truncated span or half-layout unit leaves every cell untouched" {
    const first: Row = .{
        .lineage = &.{.{ .source = 2, .direct_parent = 1, .first_track = 0, .track_count = 2 }},
        .cells = &.{ demand(3, 2, 0, 10, 10), demand(4, 2, 1, 10, 10) },
    };
    const last_cells = [_]Cell{ demand(6, 5, 0, 7, 7), demand(7, 5, 1, 7, 7) };
    const full: Branch = .{ .source = 5, .direct_parent = 1, .first_track = 0, .track_count = 2 };
    const root: Root = .{ .source = 1, .track_count = 2, .available_64 = 30 * 64 };
    const old: [4]CellArea = @splat(.{ .source = 23, .start_64 = -12, .width_64 = 17 });
    var out = old;
    var invalid = full;
    invalid.direct_parent = 2;
    try std.testing.expectError(error.UnprovedIntrinsicSubgrid, solve(root, &.{ first, .{ .lineage = &.{invalid}, .cells = &last_cells } }, &out));
    invalid = full;
    invalid.gap_64 = 1;
    try std.testing.expectError(error.UnprovedIntrinsicSubgrid, solve(root, &.{ first, .{ .lineage = &.{invalid}, .cells = &last_cells } }, &out));
    invalid = full;
    invalid.track_count = 1;
    try std.testing.expectError(error.UnprovedIntrinsicSubgrid, solve(root, &.{ first, .{ .lineage = &.{invalid}, .cells = &last_cells } }, &out));
    try std.testing.expectEqualSlices(CellArea, &old, &out);
}
