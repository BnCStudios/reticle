//! Bounded CSS flex-row packing over already measured, definite item widths.
//! No intrinsic size guesses, grow/shrink, reverse direction or overflow
//! policy belongs in this helper. The caller certifies those restrictions.
const std = @import("std");
const gap_rules = @import("gap_rule_geometry.zig");

pub const Error = error{ InvalidFlex, UnsupportedFlexOverflow, UnsupportedFractionalFlexGap, FlexLimit };
pub const max_items = 256;
const scale = 64;
const max_axis = 32_768;

pub const Justify = enum { start, center, end, space_between, space_around, space_evenly };
pub const Align = enum { start, center, end, stretch, baseline };
pub const Direction = enum { row, row_reverse, column, column_reverse };
pub const Distribute = enum { stretch, start, end, center, space_between, space_around, space_evenly };
pub const Row = struct {
    direction: Direction = .row,
    wrap: bool = false,
    wrap_reverse: bool = false,
    align_content: ?Distribute = null,
    justify_physical: bool = false,
    column_gap: u32 = 0,
    row_gap: u32 = 0,
    justify: Justify = .start,
    alignment: Align = .stretch,
};

pub const Item = struct {
    width: u32,
    height_64: u32,
    auto_height: bool = false,
    margin_left: u32 = 0,
    margin_right: u32 = 0,
    margin_top: u32 = 0,
    margin_bottom: u32 = 0,

    fn outerWidth(self: Item) ?u32 {
        const width = @as(u64, self.width) + self.margin_left + self.margin_right;
        if (width > std.math.maxInt(u32)) return null;
        return @intCast(width);
    }

    fn outerHeight64(self: Item) ?u32 {
        const height = @as(u64, self.height_64) + (@as(u64, self.margin_top) + self.margin_bottom) * scale;
        if (height > std.math.maxInt(u32)) return null;
        return @intCast(height);
    }
};
pub const Slot = struct {
    x: u32,
    y_64: u32,
    height_64: u32,
};

const Line = struct { start: usize, end: usize, width: u32, height_64: u32 };

/// Atomic: `out` is untouched if any row or item cannot be represented.
/// `cross_size_64` is the optional definite content cross size of the
/// container. In this scope align-content is the flex default (stretch),
/// including with several lines; unresolved fractional distributions refuse.
pub fn place(items: []const Item, width: u32, cross_size_64: ?u32, row: Row, out: []Slot) Error!u32 {
    return placeObserved(items, width, cross_size_64, row, out, null);
}

pub fn placeObserved(items: []const Item, width: u32, cross_size_64: ?u32, row: Row, out: []Slot, observation: ?*gap_rules.FlexLines) Error!u32 {
    if (row.alignment == .baseline) return error.InvalidFlex; // Advanced path owns baseline groups.
    if (width > max_axis or row.column_gap > max_axis or row.row_gap > max_axis) return error.InvalidFlex;
    if (items.len > max_items or out.len < items.len) return error.FlexLimit;
    if (items.len == 0) return cross_size_64 orelse 0;
    if (width == 0) return error.InvalidFlex;

    var lines: [max_items]Line = undefined;
    var count: usize = 0;
    var natural_cross_64: u64 = 0;
    var start: usize = 0;
    while (start < items.len) {
        var end = start;
        var used: u32 = 0;
        var height_64: u32 = 0;
        while (end < items.len) : (end += 1) {
            const item = items[end];
            if (item.width == 0) return error.InvalidFlex;
            const outer_width = item.outerWidth() orelse return error.FlexLimit;
            if (outer_width > width) return error.UnsupportedFlexOverflow;
            const next = used + outer_width + (if (end == start) @as(u32, 0) else row.column_gap);
            if (next > width) {
                if (!row.wrap) return error.UnsupportedFlexOverflow;
                break;
            }
            used = next;
            height_64 = @max(height_64, item.outerHeight64() orelse return error.FlexLimit);
        }
        if (count != 0) natural_cross_64 += @as(u64, row.row_gap) * scale;
        natural_cross_64 += height_64;
        lines[count] = .{ .start = start, .end = end, .width = used, .height_64 = height_64 };
        count += 1;
        start = end;
    }
    if (natural_cross_64 > std.math.maxInt(u32)) return error.FlexLimit;
    const target_cross_64 = cross_size_64 orelse @as(u32, @intCast(natural_cross_64));
    if (target_cross_64 < natural_cross_64) return error.UnsupportedFlexOverflow;
    const extra_cross_64 = @as(u32, @intCast(target_cross_64 - natural_cross_64));
    if (extra_cross_64 % count != 0) return error.UnsupportedFractionalFlexGap;
    const stretch_cross_64: u32 = @intCast(extra_cross_64 / count);

    var staged: [max_items]Slot = undefined;
    var observed: gap_rules.FlexLines = .{};
    var y_64: u32 = 0;
    for (lines[0..count], 0..) |line, line_index| {
        const height_64 = line.height_64 + stretch_cross_64;
        const free = width - line.width;
        const num: u32 = @intCast(line.end - line.start);
        var gap = row.column_gap;
        const first: u32 = switch (row.justify) {
            .start => 0,
            .end => free,
            .center => if (free % 2 == 0) free / 2 else return error.UnsupportedFractionalFlexGap,
            .space_between => distribution: {
                if (num > 1) {
                    if (free % (num - 1) != 0) return error.UnsupportedFractionalFlexGap;
                    gap += free / (num - 1);
                }
                break :distribution 0;
            },
            .space_around => distribution: {
                if (free % (2 * num) != 0) return error.UnsupportedFractionalFlexGap;
                const edge = free / (2 * num);
                gap += 2 * edge;
                break :distribution edge;
            },
            .space_evenly => distribution: {
                if (free % (num + 1) != 0) return error.UnsupportedFractionalFlexGap;
                const edge = free / (num + 1);
                gap += edge;
                break :distribution edge;
            },
        };
        if (observation != null) observed.append(line.start, line.end, .{ .start_64 = y_64, .size_64 = height_64 }) catch return error.FlexLimit;
        var x = first;
        for (items[line.start..line.end], staged[line.start..line.end]) |item, *slot| {
            const outer_height_64 = item.outerHeight64() orelse unreachable;
            const cross_free = height_64 - outer_height_64;
            const offset: u32 = switch (row.alignment) {
                .start, .stretch => 0,
                .center => cross_free / 2,
                .end => cross_free,
                .baseline => unreachable,
            };
            slot.* = .{
                .x = x + item.margin_left,
                .y_64 = y_64 + offset + item.margin_top * scale,
                .height_64 = if (row.alignment == .stretch and item.auto_height) item.height_64 + cross_free else item.height_64,
            };
            x += (item.outerWidth() orelse unreachable) + gap;
        }
        y_64 += height_64;
        if (line_index + 1 < count) y_64 += row.row_gap * scale;
    }
    std.debug.assert(y_64 == target_cross_64);
    @memcpy(out[0..items.len], staged[0..items.len]);
    if (observation) |witness| witness.* = observed;
    return target_cross_64;
}

test "row wrapping aligns definite sizes and stretches only auto cross sizes" {
    const items = [_]Item{
        .{ .width = 50, .height_64 = 640 },
        .{ .width = 30, .height_64 = 320, .auto_height = true },
        .{ .width = 45, .height_64 = 128 },
    };
    var out: [3]Slot = undefined;
    const height = try place(&items, 100, null, .{ .wrap = true, .column_gap = 5, .row_gap = 3 }, &out);
    try std.testing.expectEqual(@as(u32, 960), height);
    try std.testing.expectEqualDeep(Slot{ .x = 55, .y_64 = 0, .height_64 = 640 }, out[1]);
    try std.testing.expectEqualDeep(Slot{ .x = 0, .y_64 = 832, .height_64 = 128 }, out[2]);
}

test "space-between and cross center are deterministic and errors leave slots untouched" {
    const items = [_]Item{ .{ .width = 20, .height_64 = 641 }, .{ .width = 20, .height_64 = 320 } };
    var out: [2]Slot = undefined;
    _ = try place(&items, 80, null, .{ .column_gap = 4, .justify = .space_between, .alignment = .center }, &out);
    try std.testing.expectEqualDeep(Slot{ .x = 60, .y_64 = 160, .height_64 = 320 }, out[1]);
    const before = out;
    try std.testing.expectError(error.UnsupportedFlexOverflow, place(&items, 40, null, .{ .column_gap = 4 }, &out));
    try std.testing.expectError(error.UnsupportedFractionalFlexGap, place(&items, 81, null, .{ .justify = .center }, &out));
    try std.testing.expectEqualDeep(before, out);
}

test "empty definite height and bounded multi-line align-content preserve cross size" {
    var empty: [0]Slot = .{};
    try std.testing.expectEqual(@as(u32, 128), try place(&.{}, 20, 128, .{ .justify = .space_around }, &empty));
    try std.testing.expectEqual(@as(u32, 0), try place(&.{}, 20, null, .{}, &empty));
    const items = [_]Item{
        .{ .width = 60, .height_64 = 640, .margin_top = 1, .margin_bottom = 1 },
        .{ .width = 60, .height_64 = 1280, .auto_height = true },
    };
    var out: [2]Slot = undefined;
    try std.testing.expectEqual(@as(u32, 3456), try place(&items, 100, 3456, .{ .wrap = true, .row_gap = 2 }, &out));
    try std.testing.expectEqualDeep(Slot{ .x = 0, .y_64 = 64, .height_64 = 640 }, out[0]);
    try std.testing.expectEqualDeep(Slot{ .x = 0, .y_64 = 1536, .height_64 = 1920 }, out[1]);
}
