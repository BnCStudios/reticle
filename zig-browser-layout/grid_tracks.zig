//! Bounded CSS Grid Level 2 explicit-track geometry, in 1/64 CSS-pixel units.
//! No CSS grammar, intrinsic measurement, or painting in this module.
const std = @import("std");

pub const subpixels_per_px = 64;
pub const scale = 1_000_000; // 1,000,000 = 100% or 1fr.
pub const max_tracks = 64;
pub const max_items = 256;
pub const max_extent: u32 = 1 << 28;
pub const max_factor: u32 = 1_000 * scale;

pub const Length = union(enum) {
    px_64: u32,
    percent: u32,
};

pub const Track = union(enum) {
    min_content,
    fixed: Length,
    bounded: struct { minimum: Length, maximum: Length },
    /// An authored auto minimum must be resolved by the item's formatting
    /// context before the geometry-only track sizing pass.
    flex: struct { minimum: Length, factor: u32, minimum_is_auto: bool = false },
    intrinsic: void,
    auto: void,
    auto_above: u32, // a definite pixel minimum, in the subpixel lattice
};

pub const AutoRepeat = struct { start: usize, len: usize, collapse: bool = false };

pub const Alignment = enum { start, end, center, space_between, space_around, space_evenly };

pub const Axis = struct {
    tracks: []const Track,
    available: ?u32 = null,
    gap: Length = .{ .px_64 = 0 },
    alignment: Alignment = .start,
    /// Opt-in by the stock offline capture profile, not generic CSS
    /// arithmetic. Only explicit equal 1fr tracks with zero resolved minima.
    pinned_equal_flex_rounding: bool = false,
    equal_half_partition_witnessed: bool = false,
};

pub const Mode = enum { row_sparse, row_dense, column_sparse, column_dense };
pub const Options = struct {
    columns: Axis,
    rows: Axis,
    mode: Mode = .row_sparse,
};

/// Positions are canonical zero-based explicit track starts, not raw CSS
/// grid-line tokens. The caller resolves negative lines and line names first
/// or rejects their input.
pub const Line = union(enum) { auto, positive: u8, from_end: u8, span: u8 };
pub const AuthoredLines = struct {
    row_start: Line = .auto,
    row_end: Line = .auto,
    column_start: Line = .auto,
    column_end: Line = .auto,
};
pub const Item = struct {
    // Keep CSS lines unresolved until automatic repetition and the
    // original explicit-grid line count have been measured.
    authored: ?AuthoredLines = null,
    row_start: ?usize = null,
    column_start: ?usize = null,
    row_span: usize = 1,
    column_span: usize = 1,
};

pub const SignedGridAxis = struct { start: ?i32 = null, span: usize = 1 };

fn numericGridLine(line: Line, explicit_count: usize) ?i32 {
    return switch (line) {
        .positive => |n| @as(i32, n) - 1,
        .from_end => |n| @as(i32, @intCast(explicit_count)) + 1 - @as(i32, n),
        else => null,
    };
}

pub fn resolveGridAxis(start: Line, end: Line, explicit_count: usize) SignedGridAxis {
    const a = numericGridLine(start, explicit_count);
    const b = numericGridLine(end, explicit_count);
    if (a) |pos| {
        if (b) |other| return .{ .start = @min(pos, other), .span = @max(1, @abs(pos - other)) };
        return .{ .start = pos, .span = if (end == .span) end.span else 1 };
    }
    const span = if (start == .span) start.span else if (end == .span) end.span else 1;
    return .{ .start = if (b) |position| position - @as(i32, span) else null, .span = span };
}

pub const Leads = struct { rows: usize = 0, columns: usize = 0 };

/// Project numeric authored lines against the expanded explicit grid.
/// Retain origin shifts for used-track serialization before auto-fit compaction.
pub fn canonicalAuthored(rows: usize, columns: usize, source: []const AuthoredLines, output: []Item) Error!Leads {
    if (rows > max_tracks or columns > max_tracks or source.len > max_items or source.len != output.len)
        return error.Capacity;
    var lead: Leads = .{};
    for (source) |item| {
        const row = resolveGridAxis(item.row_start, item.row_end, rows);
        const column = resolveGridAxis(item.column_start, item.column_end, columns);
        if (row.start) |n| if (n < 0) {
            lead.rows = @max(lead.rows, @abs(n));
        };
        if (column.start) |n| if (n < 0) {
            lead.columns = @max(lead.columns, @abs(n));
        };
    }
    if (lead.rows + rows > max_tracks or lead.columns + columns > max_tracks) return error.Capacity;
    for (source, output) |item, *slot| {
        const row = resolveGridAxis(item.row_start, item.row_end, rows);
        const column = resolveGridAxis(item.column_start, item.column_end, columns);
        slot.* = .{
            .row_start = if (row.start) |n| @intCast(n + @as(i32, @intCast(lead.rows))) else null,
            .column_start = if (column.start) |n| @intCast(n + @as(i32, @intCast(lead.columns))) else null,
            .row_span = row.span,
            .column_span = column.span,
        };
    }
    return lead;
}

pub const Cell = struct { row: usize, column: usize };
pub const Rect = struct { x: u32, y: u32, width: u32, height: u32 };
pub const Placed = struct { cell: Cell, area: Rect };
pub const Extent = struct { width: u32, height: u32 };
pub const Slice = struct { offset: u32, size: u32 };

pub const Error = error{
    Capacity,
    InvalidSpan,
    InvalidFactor,
    ExtentLimit,
    ImplicitTrackRequired,
    UnsupportedPlacementMode,
    UnsupportedIntrinsicTrack,
    UnsupportedIndefiniteTrack,
    UnsupportedFractionalTrack,
};

const AxisResult = struct {
    slots: [max_tracks]Slice = undefined,
    extent: u32,
};

fn sum(a: u32, b: u32) Error!u32 {
    const result = @as(u64, a) + b;
    if (result > max_extent) return error.ExtentLimit;
    return @intCast(result);
}

pub fn resolve(length: Length, basis: ?u32) Error!u32 {
    const px: u64 = switch (length) {
        .px_64 => |px| px,
        .percent => |fraction| blk: {
            const available = basis orelse return error.UnsupportedIndefiniteTrack;
            const product = @as(u64, fraction) * available;
            // An unrepresentable value is not silently rounded. The
            // browser-wide quantization policy belongs above this kernel.
            if (product % scale != 0) return error.UnsupportedFractionalTrack;
            break :blk product / scale;
        },
    };
    if (px > max_extent) return error.ExtentLimit;
    return @intCast(px);
}

fn alignAxis(result: *AxisResult, axis: Axis) Error!void {
    if (axis.alignment == .start) return;
    const available = axis.available orelse return;
    if (result.extent >= available) {
        // Distributed alignment falls back to safe start on overflow.
        // Unsafe positional end/center can require negative coordinates.
        if (result.extent > available and (axis.alignment == .center or axis.alignment == .end))
            return error.UnsupportedPlacementMode;
        return;
    }
    const room: u64 = available - result.extent;
    const n: u64 = @intCast(axis.tracks.len);
    var last: u32 = 0;
    for (result.slots[0..axis.tracks.len], 0..) |*slot, index| {
        const k: u64 = @intCast(index);
        const numerator, const denominator = switch (axis.alignment) {
            .start => unreachable,
            .end => .{ room, 1 },
            .center => .{ room, 2 },
            .space_between => if (n <= 1) .{ 0, 1 } else .{ room * k, n - 1 },
            .space_around => .{ room * (2 * k + 1), 2 * n },
            .space_evenly => .{ room * (k + 1), n + 1 },
        };
        if (numerator % denominator != 0) return error.UnsupportedFractionalTrack;
        last = @intCast(numerator / denominator);
        slot.offset = try sum(slot.offset, last);
    }
    result.extent = try sum(result.extent, last);
}

fn pinnedEqualFlex(axis: Axis, gap: u32, all_gaps: u32) Error!?AxisResult {
    const available = axis.available orelse return null;
    if (!axis.pinned_equal_flex_rounding or axis.alignment != .start or
        axis.tracks.len < 2 or axis.gap != .px_64 or
        available <= all_gaps or available > 32768 * subpixels_per_px)
        return null;
    for (axis.tracks) |track| {
        if (track != .flex or track.flex.factor != scale or track.flex.minimum_is_auto or
            track.flex.minimum != .px_64)
            return null;
    }
    const free = available - all_gaps;
    const n: u32 = @intCast(axis.tracks.len);
    // Keep the old exact rational path when nothing needs quantization.
    if (free % n == 0) return null;
    const step: f32 = @as(f32, @floatFromInt(free)) / @as(f32, @floatFromInt(n));
    var result: AxisResult = .{ .extent = 0 };
    var before: u32 = 0;
    for (result.slots[0..n], 0..) |*slot, i| {
        // Pinned Chromium widens the rounded flex step before each
        // accumulated edge is converted to the 1/64 layout unit grid.
        const ideal = @as(f64, step) * @as(f64, @floatFromInt(i + 1));
        const end: u32 = @intFromFloat(@floor(ideal));
        if (end < before or end > free) return error.UnsupportedFractionalTrack;
        // A measured auto minimum may be positive. This equal-fraction
        // algorithm applies only when no actual track would freeze.
        if (end - before < axis.tracks[i].flex.minimum.px_64) return null;
        const offset: u32 = @as(u32, @intCast(i)) * gap;
        slot.* = .{ .offset = try sum(before, offset), .size = end - before };
        before = end;
    }
    if (free - before > 1) return error.UnsupportedFractionalTrack;
    result.extent = try sum(before, all_gaps);
    return result;
}

fn axes(axis: Axis) Error!AxisResult {
    if (axis.tracks.len == 0) return error.ImplicitTrackRequired;
    if (axis.tracks.len > max_tracks) return error.Capacity;
    if ((axis.available orelse 0) > max_extent) return error.ExtentLimit;
    const gap = try resolve(axis.gap, axis.available);
    const gaps = @as(u64, gap) * (axis.tracks.len - 1);
    if (gaps > max_extent) return error.ExtentLimit;
    if (axis.equal_half_partition_witnessed) {
        const available = axis.available orelse return error.UnsupportedIndefiniteTrack;
        if (axis.tracks.len != 12 or axis.alignment != .start or available <= gaps or
            (available - gaps) % 2 != 0) return error.UnsupportedFractionalTrack;
        for (axis.tracks) |track| {
            if (track != .flex or track.flex.factor != scale or track.flex.minimum_is_auto or
                track.flex.minimum != .px_64 or track.flex.minimum.px_64 != 0)
                return error.UnsupportedIntrinsicTrack;
        }
        const free = available - @as(u32, @intCast(gaps));
        var result: AxisResult = .{ .extent = available };
        var before: u32 = 0;
        for (result.slots[0..12], 0..) |*slot, i| {
            // The sole observable internal edge is the exact halfway
            // edge. Retain all 12 indices but carry the residual to each
            // partition boundary without floating accumulated drift.
            const end = @as(u32, @intCast(@as(u64, free) * (i + 1) / 12));
            slot.* = .{ .offset = try sum(before, @as(u32, @intCast(i)) * gap), .size = end - before };
            before = end;
        }
        return result;
    }
    if (try pinnedEqualFlex(axis, gap, @intCast(gaps))) |pinned| return pinned;
    var result: AxisResult = .{ .extent = 0 };
    var factors: [max_tracks]u32 = @splat(0);
    var frozen: [max_tracks]bool = @splat(true);
    var growth: [max_tracks]u32 = @splat(0);
    var any_bounded = false;
    var any_flex = false;
    var base_sum: u32 = @intCast(gaps);
    var fixed_sum: u32 = base_sum;
    for (axis.tracks, 0..) |track, i| {
        const size = switch (track) {
            .fixed => |value| try resolve(value, axis.available),
            .bounded => |caps| blk: {
                const minimum = try resolve(caps.minimum, axis.available);
                const maximum = try resolve(caps.maximum, axis.available);
                growth[i] = maximum -| minimum;
                any_bounded = any_bounded or growth[i] != 0;
                break :blk minimum;
            },
            .flex => |flex| blk: {
                any_flex = true;
                if (flex.minimum_is_auto) return error.UnsupportedIntrinsicTrack;
                if (axis.available == null) return error.UnsupportedIndefiniteTrack;
                if (flex.factor > max_factor) return error.InvalidFactor;
                frozen[i] = false;
                factors[i] = flex.factor;
                break :blk try resolve(flex.minimum, axis.available);
            },
            .intrinsic, .auto, .auto_above, .min_content => return error.UnsupportedIntrinsicTrack,
        };
        if (frozen[i]) fixed_sum = try sum(fixed_sum, size);
        base_sum = try sum(base_sum, size);
        result.slots[i] = .{ .offset = 0, .size = size };
    }
    if (any_bounded) {
        // Finite caps maximize before flexible distribution. Their
        // interaction is unproved here, rather than allocating free space
        // twice or treating growth caps as original fixed track sizes.
        if (any_flex) return error.UnsupportedIntrinsicTrack;
        if (axis.available) |available| {
            var remaining = available -| base_sum;
            while (remaining != 0) {
                var expandable: u32 = 0;
                for (growth[0..axis.tracks.len]) |room| if (room != 0) {
                    expandable += 1;
                };
                if (expandable == 0) break;
                const share = remaining / expandable;
                var hit_limit = false;
                for (growth[0..axis.tracks.len], result.slots[0..axis.tracks.len]) |*room, *slot| {
                    if (room.* == 0 or room.* > share) continue;
                    slot.size = try sum(slot.size, room.*);
                    remaining -= room.*;
                    room.* = 0;
                    hit_limit = true;
                }
                if (hit_limit) continue;
                if (remaining % expandable != 0) return error.UnsupportedFractionalTrack;
                for (growth[0..axis.tracks.len], result.slots[0..axis.tracks.len]) |room, *slot| if (room != 0) {
                    slot.size = try sum(slot.size, share);
                };
                break;
            }
        } else {
            for (growth[0..axis.tracks.len], result.slots[0..axis.tracks.len]) |room, *slot| {
                slot.size = try sum(slot.size, room);
            }
        }
    }
    if (axis.available) |available| {
        // If bases and gaps already consume available size, CSS Grid uses
        // a zero flex fraction; the minima can overflow without shrink.
        if (available > base_sum) {
            while (true) {
                var factor_sum: u64 = 0;
                for (factors[0..axis.tracks.len], frozen[0..axis.tracks.len]) |factor, is_frozen| {
                    if (!is_frozen) factor_sum += factor;
                }
                if (factor_sum == 0) break;
                const denominator = @max(scale, factor_sum);
                const free = available - fixed_sum;
                var grew_frozen_set = false;
                for (result.slots[0..axis.tracks.len], factors[0..axis.tracks.len], frozen[0..axis.tracks.len]) |slot, factor, *is_frozen| {
                    if (is_frozen.* or @as(u64, free) * factor >= @as(u64, slot.size) * denominator) continue;
                    fixed_sum = try sum(fixed_sum, slot.size);
                    is_frozen.* = true;
                    grew_frozen_set = true;
                }
                if (grew_frozen_set) continue;
                for (result.slots[0..axis.tracks.len], factors[0..axis.tracks.len], frozen[0..axis.tracks.len]) |*slot, factor, is_frozen| {
                    if (is_frozen) continue;
                    const ideal = @as(u64, free) * factor;
                    if (ideal % denominator != 0) return error.UnsupportedFractionalTrack;
                    slot.size = @intCast(ideal / denominator);
                }
                break;
            }
        }
    }
    for (result.slots[0..axis.tracks.len], 0..) |*slot, i| {
        slot.offset = result.extent;
        result.extent = try sum(result.extent, slot.size);
        if (i + 1 != axis.tracks.len) result.extent = try sum(result.extent, gap);
    }
    try alignAxis(&result, axis);
    return result;
}

/// Output slots remain unchanged on every error.
pub fn sizeTracks(axis: Axis, output: []Slice) Error!u32 {
    if (output.len < axis.tracks.len) return error.Capacity;
    const result = try axes(axis);
    @memcpy(output[0..axis.tracks.len], result.slots[0..axis.tracks.len]);
    return result.extent;
}

/// Size one measured leading auto track and a tail of equal, zero-minimum
/// 1fr tracks in a definite available width. Each input set describes a
/// contiguous group of equally sized tracks with no observed intermediate
/// line. The caller proves the grouping from grid-item coverage and supplies
/// the leading track's intrinsic contribution. Returned slices are the
/// observable set spans, including their internal gaps, not per-track sizes.
pub fn sizeMeasuredLeadingAutoEqualFlex(available: u32, gap: u32, auto_minimum: u32, sets: []const u8, output: []Slice) Error!u32 {
    if (sets.len == 0 or sets.len >= max_tracks or output.len <= sets.len) return error.Capacity;
    if (available > 32768 * subpixels_per_px or auto_minimum == 0)
        return error.UnsupportedFractionalTrack;
    var track_count: u32 = 0;
    for (sets) |set| {
        if (set == 0) return error.InvalidSpan;
        track_count += set;
    }
    if (track_count < 2 or track_count >= max_tracks) return error.Capacity;
    const fixed_extent = @as(u64, auto_minimum) + @as(u64, gap) * track_count;
    if (fixed_extent >= available) return error.UnsupportedFractionalTrack;
    const free = available - @as(u32, @intCast(fixed_extent));
    const fraction = @as(f32, @floatFromInt(free)) / @as(f32, @floatFromInt(track_count));
    var leftover: f32 = 0;
    var filled: u32 = 0;
    var staged: [max_tracks]Slice = undefined;
    for (sets, staged[1 .. sets.len + 1]) |set, *slot| {
        // Round once per independently sized breadth set. Preserve its
        // fractional remainder for the next set, rather than widening
        // and rounding at every physical track edge.
        const base: f32 = fraction * @as(f32, @floatFromInt(set));
        const share: f32 = base + leftover;
        const size: u32 = @intFromFloat(share + std.math.floatEps(f32));
        leftover = @max(0, share - @as(f32, @floatFromInt(size)));
        filled = try sum(filled, size);
        slot.size = try sum(size, gap * (set - 1));
    }
    if (filled > free or free - filled > 1) return error.UnsupportedFractionalTrack;
    const leading = auto_minimum + free - filled;
    staged[0] = .{ .offset = 0, .size = leading };
    var end = leading;
    for (staged[1 .. sets.len + 1]) |*slot| {
        slot.offset = try sum(end, gap);
        end = try sum(slot.offset, slot.size);
    }
    if (end != available) return error.UnsupportedFractionalTrack;
    @memcpy(output[0 .. sets.len + 1], staged[0 .. sets.len + 1]);
    return available;
}

/// Expand the authored repeat's native track sequence. CSSOM and paint
/// share repeat counting but may consume different views of empty auto-fit.
/// A UI may witness its minimum repeat counting breadth independently.
pub fn expandAutoRepeat(tracks: []const Track, repeat: ?AutoRepeat, basis: ?u32, gap: u32, repeat_floor: u32, out: *[max_tracks]Track) (Error || error{UnsupportedGridScope})!usize {
    if (tracks.len > out.len) return error.Capacity;
    const region = repeat orelse {
        @memcpy(out[0..tracks.len], tracks);
        return tracks.len;
    };
    if (region.len == 0 or region.start >= tracks.len or region.len > tracks.len - region.start)
        return error.UnsupportedGridScope;
    var outside_repeat: u64 = 0;
    var cycle: u64 = 0;
    for (tracks, 0..) |track, i| {
        const definite: Length = switch (track) {
            .fixed => |length| length,
            .bounded => |caps| caps.maximum,
            .auto_above => |minimum| .{ .px_64 = minimum },
            .flex => |flex| if (flex.minimum_is_auto) return error.UnsupportedGridScope else flex.minimum,
            else => return error.UnsupportedGridScope,
        };
        if (definite != .px_64) return error.UnsupportedGridScope;
        if (i >= region.start and i < region.start + region.len) {
            cycle += @as(u64, @max(definite.px_64, repeat_floor)) + gap;
        } else outside_repeat += @as(u64, definite.px_64) + gap;
    }
    if (cycle == 0) return error.UnsupportedGridScope;
    const repeat_count: u64 = if (basis) |available| @max(1, ((@as(u64, available) + gap) -| outside_repeat) / cycle) else 1;
    const expanded = tracks.len - region.len + repeat_count * region.len;
    if (expanded > out.len) return error.Capacity;
    @memcpy(out[0..region.start], tracks[0..region.start]);
    var written = region.start;
    for (0..repeat_count) |_| {
        @memcpy(out[written..][0..region.len], tracks[region.start..][0..region.len]);
        written += region.len;
    }
    @memcpy(out[written..@intCast(expanded)], tracks[region.start + region.len ..]);
    return @intCast(expanded);
}

fn mask(column: usize, span: usize) u64 {
    if (span == 64) return std.math.maxInt(u64);
    const width: u6 = @intCast(span);
    const start: u6 = @intCast(column);
    return ((@as(u64, 1) << width) - 1) << start;
}

fn validate(item: Item, rows: usize, columns: usize) Error!void {
    if (item.authored != null) return error.UnsupportedPlacementMode;
    if (item.row_span == 0 or item.column_span == 0) return error.InvalidSpan;
    if (item.row_span > rows or item.column_span > columns) return error.ImplicitTrackRequired;
    if (item.row_start) |r| if (r > rows - item.row_span) return error.ImplicitTrackRequired;
    if (item.column_start) |c| if (c > columns - item.column_span) return error.ImplicitTrackRequired;
}

const Occupancy = [max_tracks]u64;

fn freeAt(occupied: *const Occupancy, item: Item, row: usize, column: usize) bool {
    const bits = mask(column, item.column_span);
    for (occupied[row .. row + item.row_span]) |cells| if (cells & bits != 0) return false;
    return true;
}

fn reserve(occupied: *Occupancy, item: Item, row: usize, column: usize) Cell {
    const bits = mask(column, item.column_span);
    for (occupied[row .. row + item.row_span]) |*cells| cells.* |= bits;
    return .{ .row = row, .column = column };
}

pub const Placement = struct { cells: [max_items]Cell = undefined, rows: usize, columns: usize };
pub const Growth = struct { rows: bool = false, columns: bool = false };

fn transpose(item: Item) Item {
    return .{ .row_start = item.column_start, .column_start = item.row_start, .row_span = item.column_span, .column_span = item.row_span };
}
fn transposeGrowth(growth: Growth) Growth {
    return .{ .rows = growth.columns, .columns = growth.rows };
}

/// Grid §8.5 in the logical progression direction, with bounded implicit
/// tracks after the explicit grid. Transpose both axes for column flow.
/// Retain source indices when explicitly positioned items reserve first.
pub fn locateGrowing(explicit_rows: usize, explicit_columns: usize, items: []const Item, mode: Mode, growth: Growth) Error!Placement {
    if (explicit_rows > max_tracks or explicit_columns > max_tracks or items.len > max_items) return error.Capacity;
    const column_mode = mode == .column_sparse or mode == .column_dense;
    const grow = if (column_mode) transposeGrowth(growth) else growth;
    const dense = mode == .row_dense or mode == .column_dense;
    var row_count = if (column_mode) explicit_columns else explicit_rows;
    var col_count = if (column_mode) explicit_rows else explicit_columns;
    const row_cap = if (grow.rows) max_tracks else row_count;
    const col_cap = if (grow.columns) max_tracks else col_count;
    var occupied: Occupancy = @splat(0);
    var result: Placement = undefined;
    for (items, 0..) |source, i| {
        if (source.authored != null) return error.UnsupportedPlacementMode;
        const item = if (column_mode) transpose(source) else source;
        try validate(item, row_cap, col_cap);
        if (item.row_start) |row| {
            row_count = @max(row_count, row + item.row_span);
        }
        if (item.column_start) |col| {
            col_count = @max(col_count, col + item.column_span);
        }
        if (item.row_start) |row| if (item.column_start) |col| {
            result.cells[i] = reserve(&occupied, item, row, col);
        };
    }
    var row_cursor: [max_tracks]usize = @splat(0);
    for (items, 0..) |source, i| {
        const item = if (column_mode) transpose(source) else source;
        const row = item.row_start orelse continue;
        if (item.column_start != null) continue;
        var col = if (dense) 0 else row_cursor[row];
        while (col <= col_cap - item.column_span and !freeAt(&occupied, item, row, col)) col += 1;
        if (col > col_cap - item.column_span) return error.ImplicitTrackRequired;
        result.cells[i] = reserve(&occupied, item, row, col);
        row_cursor[row] = col + item.column_span;
        col_count = @max(col_count, row_cursor[row]);
    }
    // The remaining phase flows along the minor axis. Clamp that axis
    // after phase 3: only the progression axis may grow in phase 4.
    for (items) |source| {
        const item = if (column_mode) transpose(source) else source;
        if (item.column_start == null) col_count = @max(col_count, item.column_span);
    }
    var row: usize = 0;
    var col: usize = 0;
    for (items, 0..) |source, i| {
        const item = if (column_mode) transpose(source) else source;
        if (item.row_start != null) continue;
        if (dense) {
            row = 0;
            col = 0;
        }
        if (item.column_start) |locked| {
            if (locked < col) row += 1;
            col = locked;
            while (row <= row_cap - item.row_span and !freeAt(&occupied, item, row, col)) row += 1;
            if (row > row_cap - item.row_span) return error.ImplicitTrackRequired;
            result.cells[i] = reserve(&occupied, item, row, col);
        } else {
            while (row <= row_cap - item.row_span) {
                if (col > col_count - item.column_span) {
                    col = 0;
                    row += 1;
                } else if (freeAt(&occupied, item, row, col)) {
                    result.cells[i] = reserve(&occupied, item, row, col);
                    break;
                } else {
                    col += 1;
                }
            } else return error.ImplicitTrackRequired;
        }
        row_count = @max(row_count, row + item.row_span);
    }
    if (column_mode) for (result.cells[0..items.len]) |*cell| {
        const old_row = cell.row;
        cell.row = cell.column;
        cell.column = old_row;
    };
    result.rows = if (column_mode) col_count else row_count;
    result.columns = if (column_mode) row_count else col_count;
    return result;
}

pub fn locate(rows: usize, columns: usize, items: []const Item) Error![max_items]Cell {
    if (rows == 0 or columns == 0) return error.ImplicitTrackRequired;
    return (try locateGrowing(rows, columns, items, .row_sparse, .{})).cells;
}

fn areaBetween(start: Slice, end: Slice) u32 {
    return end.offset - start.offset + end.size;
}

/// Geometry only. The caller must resolve CSS syntax, writing mode,
/// order-modified source order, margins/alignment, and each item's layout
/// within its returned area. Output remains untouched on all errors.
pub fn place(options: Options, items: []const Item, output: []Placed) Error!Extent {
    const rows = options.rows.tracks.len;
    const columns = options.columns.tracks.len;
    if (rows > max_tracks or columns > max_tracks or items.len > max_items or output.len < items.len) return error.Capacity;
    if (rows == 0 or columns == 0) return error.ImplicitTrackRequired;
    const positions = try locateGrowing(rows, columns, items, options.mode, .{});
    return placeResolved(options, items, positions.cells[0..items.len], output);
}

/// Consume already attested placement without restarting sparse cursors
/// after auto tracks and the implicit extents have become definite.
pub fn placeResolved(options: Options, items: []const Item, positions: []const Cell, output: []Placed) Error!Extent {
    if (positions.len != items.len or output.len < items.len) return error.Capacity;
    for (items, positions) |item, cell| {
        if (item.column_span == 0 or item.row_span == 0 or cell.column >= options.columns.tracks.len or cell.row >= options.rows.tracks.len or
            item.column_span > options.columns.tracks.len - cell.column or item.row_span > options.rows.tracks.len - cell.row)
            return error.ImplicitTrackRequired;
    }
    const x_axis = try axes(options.columns);
    const y_axis = try axes(options.rows);

    for (items, positions, output[0..items.len]) |item, cell, *out| {
        const x = x_axis.slots[cell.column];
        const y = y_axis.slots[cell.row];
        out.* = .{
            .cell = cell,
            .area = .{
                .x = x.offset,
                .y = y.offset,
                .width = areaBetween(x, x_axis.slots[cell.column + item.column_span - 1]),
                .height = areaBetween(y, y_axis.slots[cell.row + item.row_span - 1]),
            },
        };
    }
    return .{ .width = x_axis.extent, .height = y_axis.extent };
}

fn cssPx(value: u32) Length {
    return .{ .px_64 = value * subpixels_per_px };
}

fn fixed(value: u32) Track {
    return .{ .fixed = cssPx(value) };
}

fn fr(minimum: u32, factor: u32) Track {
    return .{ .flex = .{ .minimum = cssPx(minimum), .factor = factor } };
}

const test_tracks: [max_tracks]Track = @splat(fixed(10));

fn gridForTest(columns: usize, rows: usize) Options {
    return .{ .columns = .{ .tracks = test_tracks[0..columns], .gap = cssPx(2) }, .rows = .{ .tracks = test_tracks[0..rows], .gap = cssPx(3) } };
}

test "fixed percentage and fr sizes subtract independent gaps and preserve non-filling fractions" {
    const track_spec = [_]Track{
        fixed(30),
        .{ .fixed = .{ .percent = 200_000 } },
        fr(0, 250_000),
        fr(0, 250_000),
    };
    var tracks: [track_spec.len]Slice = undefined;
    try std.testing.expectEqual(@as(u32, 168 * 64), try sizeTracks(.{ .tracks = &track_spec, .available = 240 * 64, .gap = cssPx(6) }, &tracks));
    try std.testing.expectEqualSlices(Slice, &.{
        .{ .offset = 0, .size = 30 * 64 },
        .{ .offset = 36 * 64, .size = 48 * 64 },
        .{ .offset = 90 * 64, .size = 36 * 64 },
        .{ .offset = 132 * 64, .size = 36 * 64 },
    }, &tracks);
}

test "iterative freeze recomputes leftover and denominator from remaining tracks" {
    const spec = [_]Track{
        fr(90, scale), fr(60, scale), fr(0, scale), fr(0, 2 * scale),
    };
    var tracks: [spec.len]Slice = undefined;
    try std.testing.expectEqual(@as(u32, 249 * 64), try sizeTracks(.{ .tracks = &spec, .available = 249 * 64, .gap = cssPx(1) }, &tracks));
    try std.testing.expectEqualSlices(Slice, &.{
        .{ .offset = 0, .size = 90 * 64 },
        .{ .offset = 91 * 64, .size = 60 * 64 },
        .{ .offset = 152 * 64, .size = 32 * 64 },
        .{ .offset = 185 * 64, .size = 64 * 64 },
    }, &tracks);
}

test "overflowing explicit minimums keep their bases, and zero factors are not divided" {
    const spec = [_]Track{ fr(40, 0), fr(50, scale), fixed(30) };
    var tracks: [spec.len]Slice = undefined;
    try std.testing.expectEqual(@as(u32, 130 * 64), try sizeTracks(.{ .tracks = &spec, .available = 100 * 64, .gap = cssPx(5) }, &tracks));
    try std.testing.expectEqual(@as(u32, 40 * 64), tracks[0].size);
    try std.testing.expectEqual(@as(u32, 50 * 64), tracks[1].size);
    const zero = [_]Track{ fr(15, 0), fr(25, 0) };
    try std.testing.expectEqual(@as(u32, 40 * 64), try sizeTracks(.{ .tracks = &zero, .available = 100 * 64 }, &tracks));
    try std.testing.expectEqual(@as(u32, 15 * 64), tracks[0].size);
}

test "lengths and gaps retain exact subpixels and fully fixed indefinite axes are known" {
    var tracks: [2]Slice = undefined;
    const a = Axis{
        .tracks = &.{ .{ .fixed = .{ .px_64 = 5 * 64 + 39 } }, .{ .fixed = .{ .px_64 = 80 } } },
        .gap = .{ .px_64 = 5 },
    };
    try std.testing.expectEqual(@as(u32, 444), try sizeTracks(a, &tracks));
    try std.testing.expectEqual(Slice{ .offset = 364, .size = 80 }, tracks[1]);
    const b = Axis{
        .tracks = &.{ .{ .fixed = .{ .percent = 100_000 } }, fr(0, scale) },
        .available = 25 * 64,
        .gap = .{ .percent = 50_000 },
    };
    try std.testing.expectEqual(@as(u32, 1600), try sizeTracks(b, &tracks));
    try std.testing.expectEqual(Slice{ .offset = 240, .size = 1360 }, tracks[1]);
}

test "sparse row cursor leaves holes, starts a new row for a backward column lock" {
    const spec = [_]Item{
        .{ .row_start = 0, .column_start = 1 },
        .{ .column_span = 2 },
        .{ .column_start = 0 },
        .{},
    };
    var found: [spec.len]Placed = undefined;
    const ext = try place(gridForTest(4, 3), &spec, &found);
    try std.testing.expectEqual(Extent{ .width = 46 * 64, .height = 36 * 64 }, ext);
    try std.testing.expectEqual(Placed{ .cell = .{ .row = 0, .column = 2 }, .area = .{
        .x = 24 * 64,
        .y = 0,
        .width = 22 * 64,
        .height = 10 * 64,
    } }, found[1]);
    try std.testing.expectEqual(Cell{ .row = 1, .column = 0 }, found[2].cell);
    try std.testing.expectEqual(Cell{ .row = 1, .column = 1 }, found[3].cell);
}

test "row locks run ahead of automatic placement with starting-row sparse cursors" {
    const spec = [_]Item{
        .{},
        .{ .row_start = 0, .column_start = 0 },
        .{ .row_start = 0, .row_span = 2 },
        .{ .row_start = 1 },
        .{ .row_start = 0 },
    };
    var found: [spec.len]Placed = undefined;
    _ = try place(gridForTest(4, 3), &spec, &found);
    try std.testing.expectEqual(Cell{ .row = 0, .column = 3 }, found[0].cell);
    try std.testing.expectEqual(Cell{ .row = 0, .column = 1 }, found[2].cell);
    try std.testing.expectEqual(@as(u32, 23 * 64), found[2].area.height);
    try std.testing.expectEqual(Cell{ .row = 1, .column = 0 }, found[3].cell);
    try std.testing.expectEqual(Cell{ .row = 0, .column = 2 }, found[4].cell);
}

test "explicit overlap reserves the union, including an extreme 64-column span" {
    const spec = [_]Item{
        .{ .row_start = 0, .column_start = 0, .column_span = 64 },
        .{ .row_start = 0, .column_start = 63, .row_span = 2 },
        .{},
    };
    var found: [spec.len]Placed = undefined;
    _ = try place(gridForTest(64, 2), &spec, &found);
    try std.testing.expectEqual(@as(u32, 766 * 64), found[0].area.width);
    try std.testing.expectEqual(Cell{ .row = 1, .column = 0 }, found[2].cell);
}

test "no output is committed when placement, any axis sizing, or profile validation fails" {
    const blank = Placed{ .cell = .{ .row = 9, .column = 9 }, .area = .{ .x = 7, .y = 7, .width = 7, .height = 7 } };
    var found: [2]Placed = @splat(blank);
    const spec = [_]Item{ .{}, .{} };
    try std.testing.expectError(error.ImplicitTrackRequired, place(gridForTest(1, 1), &spec, &found));
    var opts = gridForTest(2, 1);
    opts.rows = .{ .tracks = &.{.{ .intrinsic = {} }} };
    try std.testing.expectError(error.UnsupportedIntrinsicTrack, place(opts, &spec, &found));
    opts.rows = .{ .tracks = &.{fr(0, scale)} };
    try std.testing.expectError(error.UnsupportedIndefiniteTrack, place(opts, &spec, &found));
    opts.rows = .{ .tracks = &.{fixed(20)} };
    opts.mode = .column_dense;
    try std.testing.expectError(error.Capacity, place(opts, &spec, found[0..1]));
    try std.testing.expectEqualSlices(Placed, &.{ blank, blank }, &found);
}

test "fractional unsupported cases and malformed tracks leave previous tracks intact" {
    const blank = Slice{ .offset = 77, .size = 88 };
    var tracks: [3]Slice = @splat(blank);
    const wrong = [_]Track{ fr(0, scale), fr(0, scale), fr(0, scale) };
    try std.testing.expectError(error.UnsupportedFractionalTrack, sizeTracks(.{ .tracks = &wrong, .available = 100 * 64 }, &tracks));
    try std.testing.expectError(error.InvalidFactor, sizeTracks(.{ .tracks = &.{fr(0, max_factor + 1)}, .available = 100 * 64 }, &tracks));
    try std.testing.expectError(error.ExtentLimit, sizeTracks(.{ .tracks = &.{
        .{ .fixed = .{ .px_64 = max_extent } }, fixed(1),
    } }, &tracks));
    try std.testing.expectEqualSlices(Slice, &.{ blank, blank, blank }, &tracks);
}

test "distributed free space changes a spanned area without resizing member tracks" {
    const tracks = [_]Track{ fixed(20), fixed(20), fixed(20) };
    const rows = [_]Track{fixed(10)};
    const items = [_]Item{
        .{ .row_start = 0, .column_start = 0, .column_span = 2 },
        .{ .row_start = 0, .column_start = 2 },
    };
    var got: [items.len]Placed = undefined;
    const extent = try place(.{
        .columns = .{ .tracks = &tracks, .available = 100 * 64, .gap = cssPx(5), .alignment = .space_between },
        .rows = .{ .tracks = &rows },
    }, &items, &got);
    try std.testing.expectEqual(@as(u32, 100 * 64), extent.width);
    try std.testing.expectEqual(@as(u32, 60 * 64), got[0].area.width);
    try std.testing.expectEqual(@as(u32, 80 * 64), got[1].area.x);
    try std.testing.expectEqual(@as(u32, 20 * 64), got[1].area.width);
}

test "distributed overflow uses start but unproved unsafe alignment stays atomic" {
    const tracks = [_]Track{fixed(100)};
    const prior: Slice = .{ .offset = 77, .size = 99 };
    var got: [1]Slice = .{prior};
    var axis: Axis = .{ .tracks = &tracks, .available = 50 * 64, .alignment = .space_around };
    try std.testing.expectEqual(@as(u32, 100 * 64), try sizeTracks(axis, &got));
    try std.testing.expectEqual(Slice{ .offset = 0, .size = 100 * 64 }, got[0]);
    got[0] = prior;
    axis.alignment = .center;
    try std.testing.expectError(error.UnsupportedPlacementMode, sizeTracks(axis, &got));
    try std.testing.expectEqual(prior, got[0]);
}

test "pinned equal flex rounds native cumulative edges without inventing min or max" {
    const track: Track = .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = scale } };
    var tracks: [12]Track = @splat(track);
    var result: [12]Slice = undefined;
    const a = Axis{ .tracks = &tracks, .available = 1232 * 64, .gap = .{ .px_64 = 12 * 64 }, .pinned_equal_flex_rounding = true };
    try std.testing.expectEqual(@as(u32, 1232 * 64 - 1), try sizeTracks(a, &result));
    try std.testing.expectEqualDeep(@as(Slice, .{ .offset = 6634, .size = 5867 }), result[1]);
    try std.testing.expectEqualDeep(@as(Slice, .{ .offset = 53077, .size = 5866 }), result[8]);
    const before = result;
    tracks[0].flex.factor = scale * 2;
    try std.testing.expectError(error.UnsupportedFractionalTrack, sizeTracks(a, &result));
    try std.testing.expectEqualDeep(before, result);
    tracks[0] = track;
    tracks[1].flex.minimum = .{ .px_64 = 120 * 64 };
    try std.testing.expectError(error.UnsupportedFractionalTrack, sizeTracks(a, &result));
    try std.testing.expectEqualDeep(before, result);
}

test "measured leading auto and observed flex groups preserve pinned rounding" {
    var got: [3]Slice = @splat(.{ .offset = 99, .size = 99 });
    try std.testing.expectEqual(@as(u32, 55296), try sizeMeasuredLeadingAutoEqualFlex(55296, 1536, 1792, &.{ 2, 3 }, &got));
    try std.testing.expectEqualDeep([3]Slice{
        .{ .offset = 0, .size = 1793 },
        .{ .offset = 3329, .size = 19865 },
        .{ .offset = 24730, .size = 30566 },
    }, got);
    try std.testing.expectEqual(@as(u32, 10002), try sizeMeasuredLeadingAutoEqualFlex(10002, 1536, 2048, &.{ 2, 3 }, &got));
    try std.testing.expectEqualDeep([3]Slice{
        .{ .offset = 0, .size = 2048 },
        .{ .offset = 3584, .size = 1645 },
        .{ .offset = 6765, .size = 3237 },
    }, got);
    const before = got;
    try std.testing.expectError(error.UnsupportedFractionalTrack, sizeMeasuredLeadingAutoEqualFlex(9472, 1536, 1792, &.{5}, &got));
    try std.testing.expectError(error.Capacity, sizeMeasuredLeadingAutoEqualFlex(55296, 1536, 1792, &.{ 2, 1, 2 }, &got));
    try std.testing.expectError(error.InvalidSpan, sizeMeasuredLeadingAutoEqualFlex(55296, 1536, 1792, &.{ 0, 5 }, &got));
    try std.testing.expectError(error.UnsupportedFractionalTrack, sizeMeasuredLeadingAutoEqualFlex(55296, 1536, 0, &.{5}, &got));
    try std.testing.expectEqualDeep(before, got);
}
