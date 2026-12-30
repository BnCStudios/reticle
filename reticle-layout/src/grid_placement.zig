//! Which cells the items of a grid take (CSS Grid 8.3 and 8.5).

const std = @import("std");
const box = @import("box.zig");
const grid_template = @import("grid_template.zig");
const style = @import("style.zig");

const LayoutError = box.LayoutError;
const Template = grid_template.Template;

/// Lines this far from the grid count as the farthest one.
const max_line: i32 = box.max_grid_tracks;

/// The names of the lines that an item asks for. An empty one leaves the number alone.
pub const LineNames = struct {
    column_start: []const u8 = "",
    column_end: []const u8 = "",
    row_start: []const u8 = "",
    row_end: []const u8 = "",
    /// Those of the lines that a span counts.
    column_span: []const u8 = "",
    row_span: []const u8 = "",
};

const LineSet = std.StaticBitSet(box.max_grid_tracks + 1);

/// The explicit tracks of one axis, and what names their lines have.
pub const Axis = struct {
    count: usize,
    template: *const Template,
    /// How often the repeated tracks of the template appear.
    repeats: usize,
    areas: []const grid_template.Area,
    of_rows: bool,

    /// The explicit lines with a name.
    fn linesNamed(self: *const Axis, name: []const u8) LineSet {
        var out: LineSet = .empty;
        for (self.areas) |area| {
            const start, const end = if (self.of_rows) .{ area.row, area.row_end } else .{ area.col, area.col_end };
            if (isEdgeOf(name, area.name, "-start")) out.set(start);
            if (isEdgeOf(name, area.name, "-end")) out.set(end);
        }
        for (self.template.nameGroups(self.repeats)) |group| {
            var buf: [box.max_grid_tracks + 1]u32 = undefined;
            for (linesWith(group.names, name, null, &buf)) |line| for (0..group.times) |i| {
                const at = group.shift + group.step * i + line;
                if (at >= out.capacity()) break;
                out.set(at);
            };
        }
        return out;
    }

    /// Line `number` with a name, counted from 1, or from -1 at the end.
    fn named(self: *const Axis, name: []const u8, number: i32, at_end: bool) i32 {
        for (self.areas) |area| {
            const plain = std.mem.eql(u8, area.name, name);
            const start = plain and !at_end or isEdgeOf(name, area.name, "-start");
            const end = plain and at_end or isEdgeOf(name, area.name, "-end");
            if (start or end) {
                const line = if (self.of_rows) (if (start) area.row else area.row_end) else if (start) area.col else area.col_end;
                return @intCast(line);
            }
        }
        const backwards = number < 0;
        var left: u32 = @max(1, @abs(number));
        var last: ?usize = null;
        var groups = self.template.nameGroups(self.repeats);
        if (backwards) std.mem.reverse(grid_template.Template.Group, &groups);
        for (groups) |group| {
            var buf: [box.max_grid_tracks + 1]u32 = undefined;
            const lines = linesWith(group.names, name, if (number != 0) null else if (at_end) "-end" else "-start", &buf);
            if (lines.len == 0) continue;
            for (0..group.times) |i| {
                const before = group.shift + group.step * if (backwards) group.times - 1 - i else i;
                for (0..lines.len) |k| {
                    const line = before + lines[if (backwards) lines.len - 1 - k else k];
                    // The end of one repetition is the start of the next.
                    if (last == line) continue;
                    last = line;
                    left -= 1;
                    if (left == 0) return @intCast(line);
                }
            }
        }
        // All implicit lines have every name.
        const missing: i32 = @intCast(@min(left, box.max_grid_tracks));
        return if (backwards) -missing else @as(i32, @intCast(self.count)) + missing;
    }
};

/// How far it is from line `from` to the line where a span ends that counts those with a name.
fn spanTo(axis: *const Axis, from: i32, name: []const u8, count: i32, backwards: bool) i32 {
    if (name.len == 0) return count;
    const lines = axis.linesNamed(name);
    var left = count;
    var line = from;
    while (left > 0 and @abs(line - from) < max_line) {
        line += if (backwards) -1 else 1;
        // All implicit lines have every name.
        if (line < 0 or line > axis.count or lines.isSet(@intCast(line))) left -= 1;
    }
    return @intCast(@abs(line - from));
}

/// The lines with a name, or with it and `edge` after it.
fn linesWith(names: []const grid_template.NamedLine, name: []const u8, edge: ?[]const u8, buf: []u32) []const u32 {
    var len: usize = 0;
    for (names) |n| {
        if (!std.mem.eql(u8, n.name, name) and (edge == null or !isEdgeOf(n.name, name, edge.?))) continue;
        if (len > 0 and buf[len - 1] == n.line) continue;
        if (len == buf.len) break;
        buf[len] = n.line;
        len += 1;
    }
    return buf[0..len];
}

/// Whether `text` is `name` with `suffix` after it.
fn isEdgeOf(text: []const u8, name: []const u8, suffix: []const u8) bool {
    return text.len == name.len + suffix.len and std.mem.startsWith(u8, text, name) and std.mem.endsWith(u8, text, suffix);
}

/// Where an item asks to be along one axis: at a line, or anywhere. Lines count from 0 at the
/// start of the explicit tracks.
pub const Lines = struct {
    start: ?i32,
    span: u32,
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

/// Turns grid lines into tracks. Numbers count from 1, or from -1 back from the end of the
/// explicit tracks, and 0 without a name is `auto`.
pub fn resolveLines(start: i16, end: i16, span: u16, start_name: []const u8, end_name: []const u8, span_name: []const u8, axis: *const Axis) Lines {
    const count: i32 = @max(1, @min(span, max_line));
    const first = lineIndex(start, start_name, axis, false);
    const last = lineIndex(end, end_name, axis, true);
    if (first) |a| if (last) |b| {
        if (a == b) return .{ .start = a, .span = 1 };
        return .{ .start = @min(a, b), .span = @abs(a - b) };
    };
    if (last) |b| {
        const width = spanTo(axis, b, span_name, count, true);
        return .{ .start = b - width, .span = @intCast(width) };
    }
    // A box that may be anywhere has no line to count names from.
    const width = if (first) |a| spanTo(axis, a, span_name, count, false) else if (span_name.len > 0) 1 else count;
    return .{ .start = first, .span = @intCast(width) };
}

/// The lines between which an absolutely positioned child lies, counted from the first of `count`
/// tracks, of which `before` are implicit ones ahead of the explicit ones. Null where it says
/// nothing or names a line that the grid does not have.
pub fn resolveOuterLines(start: i16, end: i16, span: u16, start_name: []const u8, end_name: []const u8, span_name: []const u8, axis: *const Axis, before: usize, count: usize) [2]?usize {
    var first = lineIndex(start, start_name, axis, false);
    var last = lineIndex(end, end_name, axis, true);
    if (span > 0) {
        const count_wanted: i32 = @min(span, max_line);
        if (first == null) {
            if (last) |b| first = b - spanTo(axis, b, span_name, count_wanted, true);
        } else if (last == null) last = first.? + spanTo(axis, first.?, span_name, count_wanted, false);
    }
    if (first) |a| if (last) |b| {
        if (a == b) last = a + 1 else {
            first = @min(a, b);
            last = @max(a, b);
        }
    };
    var out: [2]?usize = undefined;
    for (&out, [_]?i32{ first, last }) |*line, wanted| {
        const at = (wanted orelse {
            line.* = null;
            continue;
        }) + @as(i32, @intCast(before));
        line.* = if (at < 0 or at > count) null else @intCast(at);
    }
    return out;
}

fn lineIndex(line: i16, name: []const u8, axis: *const Axis, at_end: bool) ?i32 {
    if (name.len == 0 and line == 0) return null;
    const count: i32 = @intCast(axis.count);
    const at = if (name.len > 0) axis.named(name, line, at_end) else if (line > 0) line - 1 else count + 1 + line;
    return std.math.clamp(at, -max_line, max_line);
}

/// The columns and rows of a grid after its items found their places.
pub const Extent = struct {
    cols: usize,
    rows: usize,
    /// Implicit tracks before the explicit ones.
    cols_before: usize,
    rows_before: usize,
};

pub fn place(allocator: std.mem.Allocator, cols: usize, rows: usize, flow: style.GridFlow, items: []const Request, out: []Cell) LayoutError!Extent {
    // The rest speaks of rows that fill one after the other. By column it is the other way round.
    if (flow.by_column) {
        const turned = try allocator.dupe(Request, items);
        defer allocator.free(turned);
        for (turned) |*it| std.mem.swap(Lines, &it.col, &it.row);
        const extent = try placeInRows(allocator, rows, cols, flow.dense, turned, out);
        for (out) |*cell| {
            std.mem.swap(usize, &cell.col, &cell.row);
            std.mem.swap(usize, &cell.col_span, &cell.row_span);
        }
        return .{ .cols = extent.rows, .rows = extent.cols, .cols_before = extent.rows_before, .rows_before = extent.cols_before };
    }
    return placeInRows(allocator, cols, rows, flow.dense, items, out);
}

fn placeInRows(allocator: std.mem.Allocator, cols: usize, rows: usize, dense: bool, items: []const Request, out: []Cell) LayoutError!Extent {
    var first_col: i32 = 0;
    var first_row: i32 = 0;
    var col_count: i32 = @intCast(cols);
    for (items) |it| {
        first_col = @min(first_col, it.col.start orelse 0);
        first_row = @min(first_row, it.row.start orelse 0);
        col_count = @max(col_count, (it.col.start orelse 0) + @as(i32, @intCast(it.col.span)));
    }
    const width: usize = @intCast(col_count - first_col);
    var taken: Taken = .{ .allocator = allocator, .cols = width, .stride = width, .rows = @as(usize, @intCast(-first_row)) + rows };
    defer taken.bits.deinit(allocator);
    const col_shift: usize = @intCast(-first_col);
    const row_shift: usize = @intCast(-first_row);

    // Items with a row of their own: first those with a column too.
    for (items, out) |it, *cell| {
        const col = shifted(it.col, col_shift) orelse continue;
        const row = shifted(it.row, row_shift) orelse continue;
        cell.* = try taken.take(it, col, row);
    }
    var row_ends: std.AutoHashMapUnmanaged(usize, usize) = .empty;
    defer row_ends.deinit(allocator);
    for (items, out) |it, *cell| {
        const row = shifted(it.row, row_shift) orelse continue;
        if (it.col.start != null) continue;
        const known = try row_ends.getOrPutValue(allocator, row, 0);
        const from = if (dense) 0 else known.value_ptr.*;
        const col = taken.freeCol(it, from, row, max_tracks) orelse @max(from, taken.cols);
        known.value_ptr.* = @min(max_tracks, col + it.col.span);
        try taken.widen(known.value_ptr.*);
        cell.* = try taken.take(it, col, row);
    }

    // The rest, behind a cursor that only a dense grid moves back.
    var row: usize = 0;
    var col: usize = 0;
    var last_span: [2]u32 = .{ 0, 0 };
    for (items, out) |it, *cell| {
        if (it.row.start != null) continue;
        const fixed = shifted(it.col, col_shift);
        if (dense and (fixed != null or !std.meta.eql(last_span, .{ it.col.span, it.row.span }))) {
            // What found no place before for the same spans finds none now.
            row = 0;
            col = 0;
        }
        last_span = if (fixed == null) .{ it.col.span, it.row.span } else .{ 0, 0 };
        if (fixed) |at| {
            if (at < col) row += 1;
            col = at;
            row = taken.freeRow(it, at, row);
        } else while (true) {
            if (taken.freeCol(it, col, row, taken.cols)) |found| {
                col = found;
                break;
            }
            row = if (taken.isPastEnd(it, row)) taken.bottom else row + 1;
            col = 0;
        }
        cell.* = try taken.take(it, col, row);
    }
    return .{ .cols = taken.cols, .rows = taken.rows, .cols_before = col_shift, .rows_before = row_shift };
}

fn shifted(lines: Lines, by: usize) ?usize {
    const start = lines.start orelse return null;
    return @intCast(start + @as(i32, @intCast(by)));
}

/// Allow large implicit grids while bounding both axes before allocating tracks.
pub const max_tracks = 1 << 16;

/// The cells in use, row by row.
const Taken = struct {
    allocator: std.mem.Allocator,
    cols: usize,
    rows: usize,
    /// The columns that a row of `bits` has room for.
    stride: usize,
    /// Whether each cell is in use, as 0 or 1.
    bits: std.ArrayList(u8) = .empty,
    /// Where the items end that reach past the rows that are kept.
    bottom: usize = 0,

    const max_cells = 1 << 22;
    const max_rows = 1 << 13;

    fn mostRows(self: *const Taken) usize {
        return @min(max_rows, max_cells / self.stride);
    }

    fn take(self: *Taken, it: Request, start_col: usize, start_row: usize) LayoutError!Cell {
        // Clip a crossing span and let items wholly beyond the grid share its last track.
        const col: usize = @min(start_col, max_tracks - 1);
        const row: usize = @min(start_row, max_tracks - 1);
        const col_span = @min(it.col.span, max_tracks - col);
        const row_span = @min(it.row.span, max_tracks - row);
        self.rows = @max(self.rows, row + row_span);
        const kept = @min(row + row_span, self.mostRows());
        if (kept < row + row_span) self.bottom = @max(self.bottom, row + row_span);
        if (kept * self.stride > self.bits.items.len) {
            try self.bits.appendNTimes(self.allocator, 0, kept * self.stride - self.bits.items.len);
        }
        for (@min(row, kept)..kept) |r| @memset(self.bits.items[r * self.stride + col ..][0..col_span], 1);
        return .{ .col = col, .col_span = col_span, .row = row, .row_span = row_span };
    }

    /// Whether an item would reach rows that are not kept, among items that are there.
    fn isPastEnd(self: *const Taken, it: Request, row: usize) bool {
        return row < self.bottom and row + it.row.span > self.mostRows();
    }

    fn line(self: *const Taken, row: usize) []const u8 {
        const start = row * self.stride;
        return if (start >= self.bits.items.len) &.{} else self.bits.items[start..][0..self.stride];
    }

    /// The first column from `from` on, and before `limit`, where an item fits into its rows.
    fn freeCol(self: *const Taken, it: Request, from: usize, row: usize, limit: usize) ?usize {
        if (self.isPastEnd(it, row)) return null;
        var col = from;
        search: while (col <= limit -| it.col.span) {
            for (row..row + it.row.span) |r| {
                const cells = self.line(r);
                if (cells.len == 0) break;
                if (col >= cells.len) return col;
                const found = std.mem.findScalarLast(u8, cells[col..@min(cells.len, col + it.col.span)], 1) orelse continue;
                col += found + 1;
                col = std.mem.findScalarPos(u8, cells, @min(col, cells.len), 0) orelse @max(col, cells.len);
                continue :search;
            }
            return col;
        }
        return null;
    }

    /// The first row from `from` on where an item fits into its columns.
    fn freeRow(self: *const Taken, it: Request, col: usize, from: usize) usize {
        var row = from;
        search: while (true) {
            if (self.isPastEnd(it, row)) return self.bottom;
            var r = row + it.row.span;
            while (r > row) {
                r -= 1;
                const cells = self.line(r);
                if (cells.len == 0) continue;
                if (std.mem.findScalar(u8, cells[col..][0..it.col.span], 1) == null) continue;
                row = r + 1;
                continue :search;
            }
            return row;
        }
    }

    fn widen(self: *Taken, cols: usize) LayoutError!void {
        std.debug.assert(cols <= max_tracks);
        self.cols = @max(self.cols, cols);
        if (cols <= self.stride) return;
        const old = self.stride;
        const old_rows = self.bits.items.len / old;
        self.stride = @min(max_tracks, 2 * cols);
        const kept = @min(old_rows, self.mostRows());
        var wider: std.ArrayList(u8) = .empty;
        try wider.appendNTimes(self.allocator, 0, kept * self.stride);
        for (0..kept) |r| @memcpy(wider.items[r * self.stride ..][0..old], self.bits.items[r * old ..][0..old]);
        if (kept < old_rows) self.bottom = @max(self.bottom, old_rows);
        self.bits.deinit(self.allocator);
        self.bits = wider;
    }
};
