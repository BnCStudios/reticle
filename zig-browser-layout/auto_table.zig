const std = @import("std");

/// A bounded CSS table auto-layout core with no HTML or renderer dependency.
/// Its lowering caller must prove: horizontal LTR; no spans, authored cell
/// widths or percentage tracks; no top/side borders; bottom edges are
/// identical across each row, solid and already style-resolved. Captions
/// are ordinary single boxes without side margins and need known intrinsic
/// and laid-out metrics. No border conflict logic or paint is implied.
pub const max_columns = 32;
pub const max_rows = 128;
pub const fixed_per_px: u32 = 64;
const limit: u32 = 16384 * fixed_per_px;
pub const Error = error{ InvalidAutoTable, TableGeometryLimit };

pub const Intrinsic = struct {
    /// Includes horizontal cell padding; excludes topological border edges.
    min: u32 = 0,
    max: u32 = 0,
};
pub const Width = union(enum) {
    auto: u32, // available containing inline size
    definite: u32, // resolved width, including a previously computed percentage
};
pub const InlineInput = struct {
    table_width: Width,
    columns: usize,
    cells: []const Intrinsic, // row-major, already validated by the caller
    caption_min: u32 = 0,
};
pub const Tracks = struct {
    len: usize,
    columns: [max_columns + 1]u32 = undefined,

    pub fn width(self: Tracks) u32 {
        return self.columns[self.len];
    }
    pub fn trackWidth(self: Tracks, col: usize) ?u32 {
        if (col >= self.len) return null;
        return self.columns[col + 1] - self.columns[col];
    }
};

fn add(a: u32, b: u32) Error!u32 {
    if (a > limit or b > limit - a) return error.TableGeometryLimit;
    return a + b;
}

fn proportion(amount: u32, weight: u32, total: u32) u32 {
    return @intCast((@as(u64, amount) * weight) / total);
}

pub fn resolveTracks(in: InlineInput) Error!Tracks {
    const n = in.columns;
    if (n == 0 or n > max_columns or in.cells.len == 0 or in.cells.len % n != 0 or in.cells.len / n > max_rows)
        return error.InvalidAutoTable;
    var measure: [max_columns]Intrinsic = @splat(.{});
    for (in.cells, 0..) |cell, id| {
        if (cell.min > cell.max) return error.InvalidAutoTable;
        if (cell.max > limit) return error.TableGeometryLimit;
        const col = &measure[id % n];
        col.min = @max(col.min, cell.min);
        col.max = @max(col.max, cell.max);
    }
    var min: u32 = 0;
    var max: u32 = 0;
    for (measure[0..n]) |col| {
        min = try add(min, col.min);
        max = try add(max, col.max);
    }
    const preferred = switch (in.table_width) {
        .auto => |available| @min(max, available),
        .definite => |resolved| resolved,
    };
    const used = @max(@max(in.caption_min, min), preferred);
    if (used > limit) return error.TableGeometryLimit;

    // Absent percentages and explicit column lengths, there are only two
    // distinct sizing guesses. Interpolate min-content to max-content.
    // Beyond max-content, unconstrained tracks receive extra space in
    // proportion to max-content sizes; all-zero tracks divide it equally.
    const grows_past_max = used >= max;
    const extra = used - if (grows_past_max) max else min;
    const total_weight = if (grows_past_max) max else max - min;
    var widths: [max_columns]u32 = undefined;
    var assigned: u32 = 0;
    var last_eligible: usize = n - 1;
    for (measure[0..n], 0..) |col, i| {
        const base = if (grows_past_max) col.max else col.min;
        const weight = if (grows_past_max) col.max else col.max - col.min;
        if (weight != 0) last_eligible = i;
        widths[i] = base + if (total_weight != 0) proportion(extra, weight, total_weight) else extra / @as(u32, @intCast(n));
        assigned = try add(assigned, widths[i]);
    }
    // Chromium assigns the final subpixel remainder to the last eligible
    // unconstrained track, not to a fixed/empty zero-contribution track.
    widths[last_eligible] += used - assigned;
    var result: Tracks = .{ .len = n };
    result.columns[0] = 0;
    for (widths[0..n], 0..) |w, i| result.columns[i + 1] = result.columns[i] + w;
    return result;
}

pub const Row = struct {
    /// max of actual post-wrap laid-out cell heights, including padding.
    inner_height: u32,
    bottom_border: u32,
};
pub const Caption = struct {
    height: u32,
    side: enum { top, bottom },
};
pub const Rect = struct { x: u32, y: u32, width: u32, height: u32 };
pub const Geometry = struct {
    tracks: Tracks,
    wrapper: Rect,
    grid: Rect,
    caption: ?Rect,
    row_edges: [max_rows + 1]u32 = undefined,
    bottom_widths: [max_rows]u32 = undefined,
    rows: usize,

    pub fn cell(self: *const Geometry, row: usize, col: usize) ?Rect {
        if (row >= self.rows) return null;
        return .{
            .x = self.tracks.columns[if (col < self.tracks.len) col else return null],
            .y = self.row_edges[row],
            .width = self.tracks.trackWidth(col) orelse return null,
            .height = self.row_edges[row + 1] - self.row_edges[row],
        };
    }

    /// A horizontal winner covers the full table width. Its centre is the
    /// track boundary, independent of the content rectangles on either side.
    pub fn bottomEdge(self: *const Geometry, row: usize) ?Rect {
        if (row >= self.rows) return null;
        const width = self.bottom_widths[row];
        if (width == 0) return null;
        return .{ .x = 0, .y = self.row_edges[row + 1] - width / 2, .width = self.tracks.width(), .height = width };
    }
};

pub fn resolveBlock(tracks: Tracks, rows: []const Row, caption: ?Caption) Error!Geometry {
    if (tracks.len == 0 or tracks.len > max_columns or rows.len == 0 or rows.len > max_rows or tracks.columns[0] != 0)
        return error.InvalidAutoTable;
    for (0..tracks.len) |i| if (tracks.columns[i] > tracks.columns[i + 1] or tracks.columns[i + 1] > limit) return error.InvalidAutoTable;
    const top_caption = if (caption) |box| box.side == .top else false;
    const cap_h = if (caption) |box| box.height else 0;
    const top = if (top_caption) cap_h else 0;
    var result: Geometry = .{ .tracks = tracks, .wrapper = undefined, .grid = undefined, .caption = null, .rows = rows.len };
    result.row_edges[0] = try add(0, top);
    var previous: u32 = 0;
    for (rows, 0..) |row, r| {
        // Pixel widths naturally permit a half-pixel collapsed share. A
        // fractional border with quarter/sub-fixed share is unrepresented.
        if (row.bottom_border % 2 != 0) return error.InvalidAutoTable;
        result.bottom_widths[r] = row.bottom_border;
        const next = row.bottom_border / 2;
        const inner = try add(row.inner_height, try add(previous, next));
        result.row_edges[r + 1] = try add(result.row_edges[r], inner);
        previous = next;
    }
    const bottom = try add(result.row_edges[rows.len], previous);
    const width = tracks.width();
    result.grid = .{ .x = 0, .y = top, .width = width, .height = bottom - top };
    result.wrapper = .{ .x = 0, .y = 0, .width = width, .height = if (top_caption) bottom else try add(bottom, cap_h) };
    if (caption != null) result.caption = .{ .x = 0, .y = if (top_caption) 0 else bottom, .width = width, .height = cap_h };
    return result;
}

test "shape and arithmetic boundaries fail closed" {
    const t = std.testing;
    try t.expectError(error.InvalidAutoTable, resolveTracks(.{ .table_width = .{ .auto = 0 }, .columns = 2, .cells = &.{.{}} }));
    try t.expectError(error.InvalidAutoTable, resolveTracks(.{ .table_width = .{ .auto = 0 }, .columns = 1, .cells = &.{.{ .min = 2, .max = 1 }} }));
    try t.expectError(error.TableGeometryLimit, resolveTracks(.{ .table_width = .{ .definite = limit + 1 }, .columns = 1, .cells = &.{.{}} }));
    const valid = try resolveTracks(.{ .table_width = .{ .definite = 640 }, .columns = 1, .cells = &.{.{}} });
    try t.expectError(error.InvalidAutoTable, resolveBlock(valid, &.{.{ .inner_height = 640, .bottom_border = 1 }}, null));
    try t.expectError(error.TableGeometryLimit, resolveBlock(valid, &.{.{ .inner_height = limit, .bottom_border = 64 }}, null));
    const g = try resolveBlock(valid, &.{.{ .inner_height = 640, .bottom_border = 64 }}, null);
    try t.expectEqual(Rect{ .x = 0, .y = 640, .width = 640, .height = 64 }, g.bottomEdge(0).?);
    try t.expectEqual(null, g.cell(0, 1));
}
