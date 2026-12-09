const std = @import("std");

pub const max_columns: usize = 128;
pub const scale: u32 = 64;
pub const Error = error{ UnsupportedColumnGeometry, ColumnFragmentLimit };
pub const Fill = enum { auto, balance };
pub const Break = enum { auto, column, avoid_column };

pub const Columns = struct {
    count: ?u16 = null,
    width: ?u32 = null,
    gap: u32,
    fill: Fill = .balance,
    orphans: u16 = 2,
    widows: u16 = 2,

    pub fn geometry(self: Columns, available: u32) Error!Geometry {
        if (self.count == null and self.width == null) return error.UnsupportedColumnGeometry;
        if (self.count == 0 or self.orphans == 0 or self.widows == 0)
            return error.UnsupportedColumnGeometry;
        if (available == 0) return error.UnsupportedColumnGeometry;
        const possible: u32 = if (self.width) |width|
            @intCast(@max(1, (@as(u64, available) + self.gap) / (@as(u64, @max(width, 1)) + self.gap)))
        else
            std.math.maxInt(u32);
        const count: u32 = @min(self.count orelse std.math.maxInt(u16), possible);
        if (count > max_columns) return error.ColumnFragmentLimit;
        const gaps = @as(u64, count - 1) * self.gap;
        // The surrounding block layout still models used horizontal widths
        // in whole CSS pixels. Never round a fractional column to a false pass.
        if (gaps >= available or (available - gaps) % count != 0)
            return error.UnsupportedColumnGeometry;
        const width: u32 = @intCast((available - gaps) / count);
        const pitch = std.math.add(u32, width, self.gap) catch return error.UnsupportedColumnGeometry;
        return .{ .count = @intCast(count), .width = width, .pitch = pitch };
    }
};

pub const Geometry = struct {
    count: usize,
    width: u32,
    pitch: u32,

    pub fn x(self: Geometry, column: usize) Error!u32 {
        if (column >= max_columns) return error.ColumnFragmentLimit;
        return std.math.mul(u32, self.pitch, @intCast(column)) catch error.ColumnFragmentLimit;
    }
};

pub const Placement = struct { column: usize, y_64: u32 };

/// Uniform line boxes are partitioned in source order. The finite capacity
/// can lead to overflow columns. An infeasible widow/orphan constraint is
/// refused rather than claiming the algorithm knows when to relax it.
pub const Lines = struct {
    per_column: usize = 0,
    total: usize,
    line_height_64: u32,
    height_64: u32,

    pub fn placement(self: Lines, index: usize) Placement {
        std.debug.assert(index < self.total and self.per_column > 0);
        return .{
            .column = index / self.per_column,
            .y_64 = @as(u32, @intCast(index % self.per_column)) * self.line_height_64,
        };
    }
};

pub fn planLines(cols: Columns, geometry: Geometry, lines: usize, line_height_64: u32, fixed_64: ?u32) Error!Lines {
    if (line_height_64 == 0) return error.UnsupportedColumnGeometry;
    if (lines == 0) return .{ .total = 0, .line_height_64 = line_height_64, .height_64 = fixed_64 orelse 0 };
    const cap = if (fixed_64) |fixed| @min(lines, fixed / line_height_64) else lines;
    if (cap == 0) return error.UnsupportedColumnGeometry;
    const per_column = if (cols.fill == .balance or fixed_64 == null)
        @min(cap, (lines + geometry.count - 1) / geometry.count)
    else
        cap;
    const tail = (lines - 1) % per_column + 1;
    if (per_column < lines and (per_column < cols.orphans or tail < cols.widows)) {
        // The reference may shrink a preceding fragment, balance at a
        // different height, or relax a boundary. Do not guess when those
        // constraints are actually binding; only ordinary fitting is modeled.
        return error.UnsupportedColumnGeometry;
    }
    if ((lines - 1) / per_column >= max_columns) return error.ColumnFragmentLimit;
    const height = std.math.mul(u32, @intCast(per_column), line_height_64) catch return error.ColumnFragmentLimit;
    return .{
        .per_column = per_column,
        .total = lines,
        .line_height_64 = line_height_64,
        .height_64 = fixed_64 orelse height,
    };
}

pub const FlowItem = struct {
    height_64: u32,
    before: Break = .auto,
    after: Break = .auto,
    sliceable: bool = false,
};

fn boundary(previous: Break, next: Break) Break {
    if (previous == .column or next == .column) return .column;
    if (previous == .avoid_column or next == .avoid_column) return .avoid_column;
    return .auto;
}

fn groupEnd(items: []const FlowItem, start: usize) usize {
    var end = start + 1;
    while (end < items.len and boundary(items[end - 1].after, items[end].before) == .avoid_column) end += 1;
    return end;
}

fn groupSize(items: []const FlowItem) Error!u32 {
    var height: u32 = 0;
    for (items) |item| height = std.math.add(u32, height, item.height_64) catch return error.ColumnFragmentLimit;
    return height;
}

/// An unfragmentable group is a rigid box or an adjacent run whose
/// boundary asks to avoid a column break. A forced break always wins.
fn maySlice(items: []const FlowItem) bool {
    return items.len == 1 and items[0].sliceable;
}
fn pack(items: []const FlowItem, height_64: u32, placements: ?[]Placement) Error!usize {
    var index: usize = 0;
    var column: usize = 0;
    var y: u32 = 0;
    while (index < items.len) {
        const end = groupEnd(items, index);
        const group = items[index..end];
        const group_height = try groupSize(group);
        const slice = maySlice(group);
        if ((!slice or height_64 == 0) and group_height > height_64)
            return error.UnsupportedColumnGeometry;
        const forced = index != 0 and boundary(items[index - 1].after, items[index].before) == .column;
        const advance = if (slice) y == height_64 and group_height > 0 else group_height > height_64 - y;
        if (forced or advance) {
            column += 1;
            y = 0;
        }
        if (slice and group_height != 0) {
            if (placements) |out| out[index] = .{ .column = column, .y_64 = y };
            const last_unit = @as(u64, y) + group_height - 1;
            column += @intCast(last_unit / height_64);
            y = @as(u32, @intCast(last_unit % height_64)) + 1;
            index = end;
        } else {
            while (index < end) : (index += 1) {
                if (placements) |out| out[index] = .{ .column = column, .y_64 = y };
                y += items[index].height_64;
            }
        }
    }
    return column + 1;
}

/// Place actual child boxes, not a raster copy of parent content. Search
/// for the smallest feasible balance height within the fragmentainer cap.
/// More forced-break groups than the declared count create overflow
/// columns; increasing the balance height cannot remove a forced break.
pub const Extent = struct { content_64: u32, column_64: u32, occupied: usize };

pub fn placeChildren(cols: Columns, geometry: Geometry, items: []const FlowItem, fixed_64: ?u32, out: []Placement) Error!Extent {
    if (items.len != out.len) return error.UnsupportedColumnGeometry;
    if (items.len == 0) return .{ .content_64 = fixed_64 orelse 0, .column_64 = 0, .occupied = 0 };
    var lower: u32 = 0;
    var upper: u32 = 0;
    var forced_count: usize = 1;
    var index: usize = 0;
    while (index < items.len) {
        const end = groupEnd(items, index);
        const height = try groupSize(items[index..end]);
        lower = @max(lower, if (maySlice(items[index..end]) and height != 0) scale else height);
        upper = std.math.add(u32, upper, height) catch return error.ColumnFragmentLimit;
        if (index != 0 and boundary(items[index - 1].after, items[index].before) == .column)
            forced_count += 1;
        index = end;
    }
    const capacity = fixed_64 orelse upper;
    if (lower > capacity) return error.UnsupportedColumnGeometry;
    if (cols.fill == .balance or fixed_64 == null) {
        upper = @min(upper, capacity);
        const target = @max(geometry.count, forced_count);
        while (lower < upper) {
            const middle = lower + (upper - lower) / 2;
            if (try pack(items, middle, null) > target) lower = middle + 1 else upper = middle;
        }
    } else lower = capacity;
    const required = try pack(items, lower, null);
    if (required > max_columns) return error.ColumnFragmentLimit;
    _ = try pack(items, lower, out);
    return .{ .content_64 = fixed_64 orelse lower, .column_64 = lower, .occupied = required };
}

test "count and preferred width select used columns; normal gaps are caller-resolved" {
    const input: Columns = .{ .count = 3, .width = 80, .gap = 20 };
    const used = try input.geometry(180);
    try std.testing.expectEqualDeep(Geometry{ .count = 2, .width = 80, .pitch = 100 }, used);
    try std.testing.expectEqual(@as(u32, 200), try used.x(2));
    try std.testing.expectError(error.UnsupportedColumnGeometry, input.geometry(181));
}

test "sequential text creates overflow columns and preserves line order" {
    const input: Columns = .{ .count = 2, .gap = 40, .fill = .auto, .orphans = 1, .widows = 1 };
    const used = try input.geometry(240);
    const plan = try planLines(input, used, 7, 1280, 3840);
    try std.testing.expectEqualDeep(Placement{ .column = 1, .y_64 = 0 }, plan.placement(3));
    try std.testing.expectEqualDeep(Placement{ .column = 2, .y_64 = 0 }, plan.placement(6));
}

test "default widows and orphans allow fitting chunks, refuse an unresolved binding boundary" {
    const input: Columns = .{ .count = 3, .gap = 0 };
    const geometry = try input.geometry(300);
    const plan = try planLines(input, geometry, 6, 1280, null);
    try std.testing.expectEqual(@as(u32, 2560), plan.height_64);
    try std.testing.expectEqualDeep(Placement{ .column = 1, .y_64 = 0 }, plan.placement(2));
    try std.testing.expectError(error.UnsupportedColumnGeometry, planLines(input, geometry, 5, 1280, null));
}

test "forced breaks cannot be removed by increasing the balance height" {
    const input: Columns = .{ .count = 2, .gap = 0 };
    const items: [3]FlowItem = .{
        .{ .height_64 = 6400 },
        .{ .height_64 = 5760, .before = .column },
        .{ .height_64 = 640, .before = .column },
    };
    var output: [3]Placement = undefined;
    try std.testing.expectEqual(Extent{ .content_64 = 6400, .column_64 = 6400, .occupied = 3 }, try placeChildren(input, try input.geometry(100), &items, null, &output));
    try std.testing.expectEqualDeep(Placement{ .column = 2, .y_64 = 0 }, output[2]);
}

test "sliceable box consumes the remaining space and continues across real columns" {
    const spec: Columns = .{ .count = 2, .gap = 10, .fill = .auto };
    const items: [3]FlowItem = .{
        .{ .height_64 = 20 * scale },
        .{ .height_64 = 100 * scale, .sliceable = true },
        .{ .height_64 = 10 * scale, .before = .column },
    };
    var places: [3]Placement = undefined;
    const extent = try placeChildren(spec, try spec.geometry(210), &items, 60 * scale, &places);
    try std.testing.expectEqual(Extent{ .content_64 = 60 * scale, .column_64 = 60 * scale, .occupied = 3 }, extent);
    try std.testing.expectEqualDeep(Placement{ .column = 0, .y_64 = 20 * scale }, places[1]);
    try std.testing.expectEqualDeep(Placement{ .column = 2, .y_64 = 0 }, places[2]);
}
