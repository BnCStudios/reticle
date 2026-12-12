//! Native Grid normal rule breaks. Tracks and spans come from the same
//! settled placement. This leaf owns topology and segment endpoints only;
//! it cannot authorize overlaps, paint order, or physical clipping.
const std = @import("std");

pub const unit = 64;
pub const max_axis_tracks = 33;
pub const max_spans = 256;
pub const Error = error{UnsupportedGapDecorationGeometry};
pub const Axis = enum { row, column };
pub const Track = struct { start_64: u32, size_64: u32 };
pub const Interval = struct { start_64: u32, end_64: u32 };
pub const Span = struct {
    source: u32,
    row: usize,
    column: usize,
    rows: usize,
    columns: usize,
};

pub const Occupancy = struct {
    rows: u8,
    columns: u8,
    owners: [max_axis_tracks * max_axis_tracks]u16 = @splat(0),

    pub fn fromSpans(rows: usize, columns: usize, spans: []const Span) Error!Occupancy {
        if (rows == 0 or columns == 0 or rows > max_axis_tracks or columns > max_axis_tracks or spans.len > max_spans)
            return error.UnsupportedGapDecorationGeometry;
        var result: Occupancy = .{ .rows = @intCast(rows), .columns = @intCast(columns) };
        for (spans, 0..) |span, i| {
            if (span.source == 0 or span.row >= rows or span.column >= columns or span.rows == 0 or span.columns == 0 or
                span.rows > rows - span.row or span.columns > columns - span.column)
                return error.UnsupportedGapDecorationGeometry;
            for (spans[0..i]) |prior| if (prior.source == span.source) return error.UnsupportedGapDecorationGeometry;
            const owner: u16 = @intCast(i + 1);
            for (span.row..span.row + span.rows) |row| {
                for (span.column..span.column + span.columns) |column| {
                    const pos = result.index(row, column);
                    if (result.owners[pos] != 0) return error.UnsupportedGapDecorationGeometry;
                    result.owners[pos] = owner;
                }
            }
        }
        return result;
    }

    fn index(self: *const Occupancy, row: usize, col: usize) usize {
        return row * @as(usize, self.columns) + col;
    }

    fn blocked(self: *const Occupancy, axis: Axis, gutter: usize, along: usize) bool {
        const before = switch (axis) {
            .column => self.owners[self.index(along, gutter)],
            .row => self.owners[self.index(gutter, along)],
        };
        const after = switch (axis) {
            .column => self.owners[self.index(along, gutter + 1)],
            .row => self.owners[self.index(gutter + 1, along)],
        };
        return before != 0 and before == after;
    }

    /// Normally an unbroken run passes through interior cross junctions.
    /// When an actual span interrupts it, cap the preceding run at that
    /// run's last track end and restart at the next unblocked track start.
    /// These are the two real edges of the junction, not its centre.
    pub fn clearIntervals(self: *const Occupancy, axis: Axis, gutter: usize, transverse: []const Track, output: *[max_axis_tracks]Interval) Error![]const Interval {
        const main_count: usize = if (axis == .column) self.columns else self.rows;
        const transverse_count: usize = if (axis == .column) self.rows else self.columns;
        if (main_count < 2 or main_count > max_axis_tracks or transverse_count == 0 or transverse_count > max_axis_tracks or
            gutter >= main_count - 1 or transverse.len != transverse_count)
            return error.UnsupportedGapDecorationGeometry;
        var cursor: usize = 0;
        var count: usize = 0;
        while (cursor < transverse_count) {
            if (self.blocked(axis, gutter, cursor)) {
                cursor += 1;
                continue;
            }
            const first = cursor;
            cursor += 1;
            while (cursor < transverse_count and !self.blocked(axis, gutter, cursor)) cursor += 1;
            const last = transverse[cursor - 1];
            const end = std.math.add(u32, last.start_64, last.size_64) catch return error.UnsupportedGapDecorationGeometry;
            if (transverse[first].start_64 >= end) return error.UnsupportedGapDecorationGeometry;
            output[count] = .{ .start_64 = transverse[first].start_64, .end_64 = end };
            count += 1;
        }
        return output[0..count];
    }
};

/// A simple, positive, start-aligned track plane. Do not interpret
/// zero gutters, collapsed tracks, inline phase or beyond-host paint.
pub fn validateAxis(tracks: []const Track, occupied_extent: u32, host_extent: u32) Error!void {
    if (tracks.len == 0 or tracks.len > max_axis_tracks or tracks[0].start_64 != 0 or occupied_extent == 0 or
        occupied_extent > host_extent or occupied_extent % unit != 0 or host_extent % unit != 0)
        return error.UnsupportedGapDecorationGeometry;
    var latest: ?u32 = null;
    for (tracks) |track| {
        if (track.start_64 % unit != 0 or track.size_64 == 0 or track.size_64 % unit != 0 or
            track.start_64 > occupied_extent or track.size_64 > occupied_extent - track.start_64 or
            (if (latest) |prior| prior >= track.start_64 else false))
            return error.UnsupportedGapDecorationGeometry;
        latest = track.start_64 + track.size_64;
    }
    if (latest.? != occupied_extent) return error.UnsupportedGapDecorationGeometry;
}

test "multiple spans open and close only the gutters that an item really crosses" {
    const rows = [_]Track{
        .{ .start_64 = 0, .size_64 = 50 * unit },
        .{ .start_64 = 60 * unit, .size_64 = 50 * unit },
        .{ .start_64 = 120 * unit, .size_64 = 50 * unit },
        .{ .start_64 = 180 * unit, .size_64 = 50 * unit },
    };
    try validateAxis(&rows, 230 * unit, 250 * unit);
    const shape = try Occupancy.fromSpans(4, 4, &.{
        .{ .source = 1, .row = 1, .column = 0, .rows = 1, .columns = 2 },
        .{ .source = 2, .row = 3, .column = 0, .rows = 1, .columns = 3 },
        .{ .source = 3, .row = 0, .column = 1, .rows = 1, .columns = 1 },
        .{ .source = 4, .row = 0, .column = 0, .rows = 1, .columns = 1 },
    });
    var runs: [max_axis_tracks]Interval = undefined;
    try std.testing.expectEqualSlices(Interval, &.{
        .{ .start_64 = 0, .end_64 = 50 * unit }, .{ .start_64 = 120 * unit, .end_64 = 170 * unit },
    }, try shape.clearIntervals(.column, 0, &rows, &runs));
    try std.testing.expectEqualSlices(Interval, &.{
        .{ .start_64 = 0, .end_64 = 170 * unit },
    }, try shape.clearIntervals(.column, 1, &rows, &runs));
    try std.testing.expectEqualSlices(Interval, &.{
        .{ .start_64 = 0, .end_64 = 230 * unit },
    }, try shape.clearIntervals(.column, 2, &rows, &runs));
    try std.testing.expectEqualSlices(Interval, &.{
        .{ .start_64 = 0, .end_64 = 230 * unit },
    }, try shape.clearIntervals(.row, 0, &rows, &runs));
}

test "grid segment ownership does not grant overlap or collapsed track paint" {
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, Occupancy.fromSpans(4, 4, &.{
        .{ .source = 1, .row = 0, .column = 0, .rows = 2, .columns = 2 },
        .{ .source = 2, .row = 1, .column = 1, .rows = 2, .columns = 2 },
    }));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, Occupancy.fromSpans(4, 4, &.{
        .{ .source = 1, .row = 0, .column = 0, .rows = 1, .columns = 1 },
        .{ .source = 1, .row = 1, .column = 1, .rows = 1, .columns = 1 },
    }));
    const touching = [_]Track{
        .{ .start_64 = 0, .size_64 = 50 * unit }, .{ .start_64 = 50 * unit, .size_64 = 50 * unit },
    };
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, validateAxis(&touching, 100 * unit, 100 * unit));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, validateAxis(&touching, 100 * unit, 50 * unit));
}
