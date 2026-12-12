//! Measured logical rows over a pinned leading-auto/equal-flex grid.
//! Callers supply resolved CSS lines, leading auto contribution, and
//! border-box block measurements at each item's actual content offer.
const std = @import("std");
const g = @import("grid_tracks.zig");

pub const Item = struct { lines: g.AuthoredLines, margin_inline: u32 = 0, margin_block: u32 = 0 };
pub const Measure = struct { ctx: *const anyopaque, at: *const fn (*const anyopaque, usize, u32) ?u32 };
pub const LayoutError = g.Error || error{ UnobservedTrackBoundary, MissingMeasurement };
pub const Result = struct { height: u32, first_track_width: u32 };

pub const InlineOffer = struct { x: u32, width: u32, content: u32 };
const Located = struct { count: usize, areas: [g.max_items]InlineOffer, rows: [g.max_items]usize, leading: u32 };
fn placeInline(available: u32, column_gap: u32, leading_auto: u32, sets: []const u8, source: []const Item) LayoutError!Located {
    if (source.len == 0 or source.len > g.max_items or sets.len == 0 or sets.len >= g.max_tracks)
        return error.Capacity;

    var boundaries: [g.max_tracks + 1]usize = undefined;
    boundaries[0] = 0;
    boundaries[1] = 1;
    for (sets, 0..) |s, i| boundaries[i + 2] = boundaries[i + 1] + s;
    const cuts = boundaries[0 .. sets.len + 2];

    var lines: [g.max_items]g.AuthoredLines = undefined;
    for (source, lines[0..source.len]) |m, *dest| {
        if (m.lines.row_start != .auto or m.lines.row_end != .auto) return error.UnsupportedPlacementMode;
        dest.* = m.lines;
    }
    var items: [g.max_items]g.Item = undefined;
    const leads = try g.canonicalAuthored(0, cuts[cuts.len - 1], lines[0..source.len], items[0..source.len]);
    if (leads.rows != 0 or leads.columns != 0) return error.UnsupportedPlacementMode;
    const located = try g.locateGrowing(0, cuts[cuts.len - 1], items[0..source.len], .row_sparse, .{ .rows = true });

    var columns: [g.max_tracks]g.Slice = undefined;
    _ = try g.sizeMeasuredLeadingAutoEqualFlex(available, column_gap, leading_auto, sets, &columns);

    var result: Located = .{ .count = located.rows, .areas = undefined, .rows = undefined, .leading = columns[0].size };
    // Finish validating each observable authored edge before any callback.
    for (source, items[0..source.len], located.cells[0..source.len], result.areas[0..source.len], result.rows[0..source.len]) |member, item, cell, *area, *row| {
        const first = std.mem.indexOfScalar(usize, cuts, cell.column) orelse return error.UnobservedTrackBoundary;
        const last = std.mem.indexOfScalar(usize, cuts, cell.column + item.column_span) orelse return error.UnobservedTrackBoundary;
        const x = columns[first].offset;
        const width = columns[last - 1].offset + columns[last - 1].size - x;
        if (member.margin_inline >= width) return error.MissingMeasurement;
        area.* = .{ .x = x, .width = width, .content = width - member.margin_inline };
        row.* = cell.row;
    }

    return result;
}

pub fn offerInline(available: u32, column_gap: u32, leading_auto: u32, sets: []const u8, source: []const Item, output: []InlineOffer) LayoutError!u32 {
    if (output.len < source.len) return error.Capacity;
    const ready = try placeInline(available, column_gap, leading_auto, sets, source);
    @memcpy(output[0..source.len], ready.areas[0..source.len]);
    return ready.leading;
}

pub fn format(available: u32, column_gap: u32, row_gap: u32, leading_auto: u32, sets: []const u8, source: []const Item, measure: Measure, output: []g.Rect) LayoutError!Result {
    if (output.len < source.len) return error.Capacity;
    const ready = try placeInline(available, column_gap, leading_auto, sets, source);
    var maxima: [g.max_tracks]u32 = @splat(0);
    for (source, ready.rows[0..source.len], ready.areas[0..source.len], 0..) |member, row, area, id| {
        const inner = measure.at(measure.ctx, id, area.content) orelse return error.MissingMeasurement;
        if (inner == 0 or inner > g.max_extent) return error.MissingMeasurement;
        const block = std.math.add(u32, inner, member.margin_block) catch return error.ExtentLimit;
        maxima[row] = @max(maxima[row], block);
    }
    var row_tracks: [g.max_tracks]g.Track = undefined;
    for (row_tracks[0..ready.count], maxima[0..ready.count]) |*track, block|
        track.* = .{ .fixed = .{ .px_64 = block } };
    var rows: [g.max_tracks]g.Slice = undefined;
    const height = try g.sizeTracks(.{ .tracks = row_tracks[0..ready.count], .gap = .{ .px_64 = row_gap } }, &rows);
    for (ready.areas[0..source.len], ready.rows[0..source.len], output[0..source.len]) |area, row, *out|
        out.* = .{ .x = area.x, .width = area.width, .y = rows[row].offset, .height = rows[row].size };
    return .{ .height = height, .first_track_width = ready.leading };
}

const test_span = g.AuthoredLines{ .column_start = .{ .span = 2 }, .column_end = .{ .span = 2 } };
const test_code = g.AuthoredLines{ .column_start = .{ .span = 3 }, .column_end = .{ .span = 3 } };
const full = g.AuthoredLines{ .column_start = .{ .positive = 1 }, .column_end = .{ .from_end = 1 } };
const TestBoxes = struct {
    seen: usize = 0,
    missing: ?usize = null,
    fn measure(input: *const anyopaque, slot: usize, offer: u32) ?u32 {
        const self: *TestBoxes = @ptrCast(@alignCast(@constCast(input)));
        self.seen += 1;
        if (self.missing == slot) return null;
        return if (slot % 3 == 0) 28 * 64 else 64 * (@as(u32, @intCast(slot + 1)) + offer / 350);
    }
};

test "six steps in both responsive modes come from canonical grid cells" {
    var got: [18]g.Rect = undefined;
    var boxes: TestBoxes = .{};
    for ([_]bool{ false, true }) |wide| {
        var source: [18]Item = undefined;
        for (&source, 0..) |*s, i| s.* = .{
            .lines = switch (i % 3) {
                0 => .{},
                1 => if (wide) test_span else .{ .column_start = .{ .span = 5 } },
                else => if (wide) test_code else full,
            },
            .margin_block = if (!wide and i % 3 == 2) 80 else 0,
        };
        const checked = try format(if (wide) 55296 else 39936, 1536, if (wide) 2560 else 0, 1792, if (wide) &.{ 2, 3 } else &.{5}, &source, .{ .ctx = &boxes, .at = TestBoxes.measure }, &got);
        for (0..6) |i| {
            const row = got[3 * i ..][0..3];
            try std.testing.expectEqual(row[0].y, row[1].y);
            try std.testing.expectEqual(row[0].height, row[1].height);
            try std.testing.expectEqual(row[0].width, checked.first_track_width);
            try std.testing.expectEqual(row[0].width + 1536, row[1].x);
            if (wide) {
                try std.testing.expectEqual(row[0].y, row[2].y);
                try std.testing.expectEqual(row[1].x + row[1].width + 1536, row[2].x);
            } else {
                try std.testing.expectEqual(row[0].y + row[0].height, row[2].y);
                try std.testing.expectEqual(@as(u32, 0), row[2].x);
            }
            if (i == 5) try std.testing.expectEqual(row[2].y + row[2].height, checked.height);
        }
    }
    try std.testing.expectEqual(@as(usize, 36), boxes.seen);
}

test "unobserved edge stops all measurement and refused children never publish" {
    const sentinel: g.Rect = .{ .x = 3, .y = 2, .width = 1, .height = 4 };
    var output: [2]g.Rect = @splat(sentinel);
    var offered: TestBoxes = .{};
    const cb: Measure = .{ .ctx = &offered, .at = TestBoxes.measure };
    try std.testing.expectError(error.UnobservedTrackBoundary, format(55296, 1536, 2560, 1792, &.{ 2, 3 }, &.{ .{ .lines = .{} }, .{ .lines = .{} } }, cb, &output));
    try std.testing.expectEqual(@as(usize, 0), offered.seen);
    offered.missing = 1;
    try std.testing.expectError(error.MissingMeasurement, format(55296, 1536, 2560, 1792, &.{ 2, 3 }, &.{ .{ .lines = .{} }, .{ .lines = test_span } }, cb, &output));
    try std.testing.expectEqualDeep([2]g.Rect{ sentinel, sentinel }, output);
}
