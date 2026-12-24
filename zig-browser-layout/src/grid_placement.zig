//! Which cells the items of a grid take (CSS Grid 8.5, sparse packing in row order).

const std = @import("std");
const box = @import("box.zig");

const LayoutError = box.LayoutError;

/// Where an item asks to be along one axis: at a line, counted from 0, or anywhere.
pub const Lines = struct {
    start: ?usize,
    span: usize,
};

pub const Request = struct {
    col: Lines,
    row: Lines,
};

pub const Cell = struct {
    col: usize = 0,
    col_span: usize = 1,
    row: usize = 0,
    row_span: usize = 1,
};

/// Turns grid lines into tracks. Lines count from 1, or from -1 back from the end of the
/// `explicit` tracks, and 0 is `auto`. A line before the grid counts as the first one, because
/// there are no implicit tracks before it.
pub fn resolveLines(start: i16, end: i16, span: u16, explicit: usize) Lines {
    const width: usize = @max(1, span);
    const first = lineIndex(start, explicit);
    const last = lineIndex(end, explicit);
    if (first) |a| if (last) |b| {
        if (a == b) return .{ .start = a, .span = 1 };
        return .{ .start = @min(a, b), .span = @max(a, b) - @min(a, b) };
    };
    if (last) |b| return .{ .start = b -| width, .span = @max(1, @min(b, width)) };
    return .{ .start = first, .span = width };
}

fn lineIndex(line: i16, explicit: usize) ?usize {
    if (line == 0) return null;
    if (line > 0) return @intCast(line - 1);
    return (explicit + 1) -| @abs(line);
}

/// The cells taken so far.
pub const Placement = struct {
    cols: usize,
    rows: usize,
    /// Row by row.
    taken: std.ArrayList(bool) = .empty,

    pub fn init(allocator: std.mem.Allocator, cols: usize, rows: usize) LayoutError!Placement {
        var self: Placement = .{ .cols = cols, .rows = 0 };
        errdefer self.deinit(allocator);
        if (cols > box.max_grid_tracks) return error.TooManyTracks;
        try self.ensureRows(allocator, rows);
        return self;
    }

    pub fn deinit(self: *Placement, allocator: std.mem.Allocator) void {
        self.taken.deinit(allocator);
    }

    pub fn place(self: *Placement, allocator: std.mem.Allocator, items: []const Request, out: []Cell) LayoutError!void {
        for (items) |item| try self.ensureCols(allocator, (item.col.start orelse 0) + item.col.span);

        // Items with a place of their own.
        for (items, out) |item, *cell| {
            const col = item.col.start orelse continue;
            const row = item.row.start orelse continue;
            cell.* = try self.take(allocator, item, col, row);
        }

        // Items locked to a row, each after the last one that this step put there.
        for (items, out, 0..) |item, *cell, i| {
            const row = item.row.start orelse continue;
            if (item.col.start != null) continue;
            var col: usize = 0;
            for (items[0..i], out[0..i]) |earlier, before| {
                if (earlier.col.start == null and earlier.row.start == row) col = @max(col, before.col + before.col_span);
            }
            try self.ensureRows(allocator, row + item.row.span);
            while (true) : (col += 1) {
                try self.ensureCols(allocator, col + item.col.span);
                if (self.isFree(col, row, item)) break;
            }
            cell.* = try self.take(allocator, item, col, row);
        }

        // The rest, behind a cursor that never moves back.
        var row: usize = 0;
        var col: usize = 0;
        for (items, out) |item, *cell| {
            if (item.row.start != null) continue;
            if (item.col.start) |fixed| {
                if (fixed < col) row += 1;
                col = fixed;
            }
            while (true) {
                if (col + item.col.span <= self.cols) {
                    try self.ensureRows(allocator, row + item.row.span);
                    if (self.isFree(col, row, item)) break;
                    if (item.col.start == null) {
                        col += 1;
                        continue;
                    }
                }
                row += 1;
                col = item.col.start orelse 0;
            }
            cell.* = try self.take(allocator, item, col, row);
        }
    }

    fn take(self: *Placement, allocator: std.mem.Allocator, item: Request, col: usize, row: usize) LayoutError!Cell {
        try self.ensureRows(allocator, row + item.row.span);
        for (row..row + item.row.span) |r| @memset(self.taken.items[r * self.cols + col ..][0..item.col.span], true);
        return .{ .col = col, .col_span = item.col.span, .row = row, .row_span = item.row.span };
    }

    fn isFree(self: *const Placement, col: usize, row: usize, item: Request) bool {
        for (row..row + item.row.span) |r| {
            for (self.taken.items[r * self.cols + col ..][0..item.col.span]) |taken| if (taken) return false;
        }
        return true;
    }

    fn ensureRows(self: *Placement, allocator: std.mem.Allocator, rows: usize) LayoutError!void {
        if (rows <= self.rows) return;
        if (rows * self.cols > box.max_grid_cells) return error.TooManyCells;
        try self.taken.appendNTimes(allocator, false, (rows - self.rows) * self.cols);
        self.rows = rows;
    }

    fn ensureCols(self: *Placement, allocator: std.mem.Allocator, cols: usize) LayoutError!void {
        if (cols <= self.cols) return;
        if (cols > box.max_grid_tracks) return error.TooManyTracks;
        if (self.rows * cols > box.max_grid_cells) return error.TooManyCells;
        const old = self.cols;
        try self.taken.appendNTimes(allocator, false, self.rows * (cols - old));
        var r = self.rows;
        while (r > 0) {
            r -= 1;
            const from = self.taken.items[r * old ..][0..old];
            const to = self.taken.items[r * cols ..][0..cols];
            std.mem.copyBackwards(bool, to[0..old], from);
            @memset(to[old..], false);
        }
        self.cols = cols;
    }
};
