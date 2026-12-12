//! Bounded Grid intrinsic axis arithmetic. Placement and the item's real
//! outer contributions are supplied by layout; this module never reads a
//! DOM, paints a box, or infers sizes from a viewport.
const std = @import("std");
const grid = @import("grid_tracks.zig");

const max_tracks = grid.max_tracks;
const max_items = grid.max_items;
const max_extent = grid.max_extent;

pub const Error = error{ UnsupportedGridScope, UnsupportedFractionalTrack, InputLimit };
pub const Track = union(enum) {
    fixed: u32,
    auto,
    // minmax(<fixed>, auto) has an automatic maximum, not an
    // intrinsic minimum. Do not inflate its base during the first phase.
    auto_above: u32,
};
pub const Contribution = struct { first: usize, span: usize, outer_64: u32 };
pub const Options = struct { gap_64: u32, available_64: ?u32, stretch: bool };

const Values = [max_tracks]u32;
const Limits = [max_tracks]?u32;
const Indices = struct {
    items: [max_tracks]usize = undefined,
    len: usize = 0,

    fn append(self: *Indices, index: usize) void {
        self.items[self.len] = index;
        self.len += 1;
    }

    fn slice(self: *const Indices) []const usize {
        return self.items[0..self.len];
    }
};

fn add(a: u32, b: u32) Error!u32 {
    const value = std.math.add(u32, a, b) catch return error.InputLimit;
    return if (value <= max_extent) value else error.InputLimit;
}

fn validate(len: usize, contributions: []const Contribution, gap_64: u32) Error!usize {
    if (len == 0 or len > max_tracks or contributions.len > max_items or
        @as(u64, gap_64) * (len - 1) > max_extent)
        return error.UnsupportedGridScope;
    var max_span: usize = 1;
    for (contributions) |demand| {
        if (demand.span == 0 or demand.first >= len or demand.span > len - demand.first or
            demand.outer_64 > max_extent)
            return error.UnsupportedGridScope;
        max_span = @max(max_span, demand.span);
    }
    return max_span;
}

fn extent(sizes: []const u32, gap_64: u32) u64 {
    var total = @as(u64, gap_64) * (sizes.len - 1);
    for (sizes) |size| total += size;
    return total;
}

fn earlier(lhs: ?u32, rhs: ?u32) bool {
    if (lhs) |lo| return if (rhs) |hi| lo < hi else true;
    return false;
}

/// Distribute while each finite track can freeze independently. Keep
/// equal-potential tracks in source axis order; integer layout-unit
/// remainders stay with the later unfrozen tracks.
fn share(amount: *u32, targets: []const usize, limits: *const Limits, increase: *Values) Error!void {
    var ranked: [max_tracks]usize = undefined;
    for (targets, 0..) |target, i| {
        var place = i;
        while (place != 0 and earlier(limits[target], limits[ranked[place - 1]])) : (place -= 1)
            ranked[place] = ranked[place - 1];
        ranked[place] = target;
    }
    for (ranked[0..targets.len], 0..) |track, i| {
        const each = amount.* / @as(u32, @intCast(targets.len - i));
        const gain = if (limits[track]) |limit| @min(each, limit) else each;
        increase[track] = try add(increase[track], gain);
        amount.* -= gain;
    }
}

fn deficit(wanted: u32, occupied: u64) u32 {
    return @intCast(@as(u64, wanted) -| occupied);
}

fn growBases(bases: *Values, growth: *Limits, tracks: []const Track, demands: []const Contribution, span: usize, gap_64: u32) Error!void {
    var planned: Values = @splat(0);
    for (demands) |demand| {
        if (demand.span != span) continue;
        const end = demand.first + span;
        var remaining = deficit(demand.outer_64, extent(bases[demand.first..end], gap_64));
        if (remaining == 0) continue;
        var targets: Indices = .{};
        var limits: Limits = @splat(null);
        for (demand.first..end) |at| {
            if (tracks[at] != .auto) continue;
            targets.append(at);
            if (growth[at]) |cap| limits[at] = cap - bases[at];
        }
        var item_raises: Values = @splat(0);
        try share(&remaining, targets.slice(), &limits, &item_raises);
        // All affected minimum tracks in this passive family also have
        // an intrinsic maximum. When frozen, they can grow beyond it.
        if (remaining != 0)
            try share(&remaining, targets.slice(), &@as(Limits, @splat(null)), &item_raises);
        for (targets.slice()) |at| planned[at] = @max(planned[at], item_raises[at]);
    }
    for (0..tracks.len) |at| {
        bases[at] = try add(bases[at], planned[at]);
        if (growth[at]) |cap| growth[at] = @max(cap, bases[at]);
    }
}

fn growLimits(bases: *const Values, growth: *Limits, tracks: []const Track, demands: []const Contribution, span: usize, gap_64: u32) Error!void {
    var planned: Limits = @splat(null);
    for (demands) |demand| {
        if (demand.span != span) continue;
        var occupied = @as(u64, gap_64) * (span - 1);
        var targets: Indices = .{};
        var limits: Limits = @splat(null);
        for (demand.first..demand.first + span) |at| {
            occupied += growth[at] orelse bases[at];
            if (tracks[at] == .fixed) continue;
            targets.append(at);
            if (growth[at] != null) limits[at] = 0;
        }
        var remaining = deficit(demand.outer_64, occupied);
        var item_raises: Values = @splat(0);
        try share(&remaining, targets.slice(), &limits, &item_raises);
        if (remaining != 0)
            try share(&remaining, targets.slice(), &@as(Limits, @splat(null)), &item_raises);
        // Even zero increase settles the affected track's infinite
        // limit. The later, longer spans must see that limit.
        for (targets.slice()) |at| planned[at] = @max(planned[at] orelse 0, item_raises[at]);
    }
    for (0..tracks.len) |at| if (planned[at]) |delta| {
        growth[at] = try add(growth[at] orelse bases[at], delta);
    };
}

/// The item contribution is a single real outer measure because its
/// minimum/min-content/max-content contributions were proved equal.
/// That property collapses the otherwise distinct maximum phases here.
/// The full legacy text/min-content path remains separate.
pub fn settlePassive(tracks: []const Track, demands: []const Contribution, options: Options, output: []u32) Error!void {
    const max_span = try validate(tracks.len, demands, options.gap_64);
    if (output.len < tracks.len or (options.available_64 orelse 0) > max_extent)
        return error.UnsupportedGridScope;
    var bases: Values = @splat(0);
    var growth: Limits = @splat(null);
    for (tracks, 0..) |track, i| switch (track) {
        .fixed => |v| {
            bases[i] = try add(0, v);
            growth[i] = v;
        },
        .auto => {},
        .auto_above => |v| bases[i] = try add(0, v),
    };
    for (demands) |demand| {
        if (demand.span != 1 or tracks[demand.first] == .fixed) continue;
        const at = demand.first;
        if (tracks[at] == .auto) bases[at] = @max(bases[at], demand.outer_64);
        growth[at] = @max(growth[at] orelse 0, @max(bases[at], demand.outer_64));
    }
    for (2..max_span + 1) |span| {
        try growBases(&bases, &growth, tracks, demands, span, options.gap_64);
        try growLimits(&bases, &growth, tracks, demands, span, options.gap_64);
    }
    const occupied = extent(bases[0..tracks.len], options.gap_64);
    if (occupied > max_extent) return error.InputLimit;
    var capacities: Limits = @splat(null);
    var stretch_targets: Indices = .{};
    var finite_room: u32 = 0;
    for (tracks, 0..) |track, i| {
        if (track == .fixed) continue;
        const cap = (growth[i] orelse bases[i]) - bases[i];
        finite_room = try add(finite_room, cap);
        capacities[i] = cap;
        stretch_targets.append(i);
    }
    var remaining = if (options.available_64) |basis| deficit(basis, occupied) else finite_room;
    var increase: Values = @splat(0);
    try share(&remaining, stretch_targets.slice(), &capacities, &increase);
    if (options.stretch and options.available_64 != null and remaining != 0)
        try share(&remaining, stretch_targets.slice(), &@as(Limits, @splat(null)), &increase);
    for (bases[0..tracks.len], increase[0..tracks.len]) |*base, plus|
        base.* = try add(base.*, plus);
    if (extent(bases[0..tracks.len], options.gap_64) > max_extent) return error.InputLimit;
    @memcpy(output[0..tracks.len], bases[0..tracks.len]);
}

/// Distinct minimum and maximum demands already collected from real,
/// single-span items into each auto track, including inherited subgrid
/// shims. Uses the same degree-of-freedom distribution as ordinary Grid.
pub fn settleNonSpanningAuto(
    minimums: []const u32,
    maximums: []const u32,
    options: Options,
    output: []u32,
) Error!u32 {
    const available = options.available_64 orelse return error.UnsupportedGridScope;
    if (minimums.len == 0 or minimums.len > max_tracks or maximums.len != minimums.len or
        output.len != minimums.len or available > max_extent or options.gap_64 > max_extent)
        return error.UnsupportedGridScope;
    const occupied = extent(minimums, options.gap_64);
    if (occupied > max_extent or extent(maximums, options.gap_64) > max_extent)
        return error.InputLimit;
    var capacities: Limits = @splat(null);
    var targets: Indices = .{};
    for (minimums, maximums, 0..) |base, limit, i| {
        if (limit < base) return error.UnsupportedGridScope;
        capacities[i] = limit - base;
        targets.append(i);
    }
    var remaining = deficit(available, occupied);
    var extra: Values = @splat(0);
    try share(&remaining, targets.slice(), &capacities, &extra);
    if (options.stretch and remaining != 0)
        try share(&remaining, targets.slice(), &@as(Limits, @splat(null)), &extra);
    for (minimums, extra[0..minimums.len]) |base, *raised|
        raised.* = try add(raised.*, base);
    const used = extent(extra[0..minimums.len], options.gap_64);
    if (used > max_extent) return error.InputLimit;
    @memcpy(output, extra[0..minimums.len]);
    return @intCast(used);
}

test "ordinary auto track bases, growth caps and span groups are separate" {
    const px = grid.subpixels_per_px;
    const tracks = [_]Track{ .auto, .auto, .auto, .auto };
    const demands = [_]Contribution{
        .{ .first = 0, .span = 1, .outer_64 = 12 * px },
        .{ .first = 0, .span = 2, .outer_64 = 32 * px },
        .{ .first = 2, .span = 2, .outer_64 = 45 * px },
        .{ .first = 0, .span = 3, .outer_64 = 68 * px },
        .{ .first = 0, .span = 4, .outer_64 = 105 * px },
    };
    var result: [4]u32 = undefined;
    try settlePassive(&tracks, &demands, .{ .gap_64 = 3 * px, .available_64 = 250 * px, .stretch = false }, &result);
    try std.testing.expectEqual([4]u32{ 1232, 1552, 1808, 1552 }, result);
    var reordered = demands;
    std.mem.swap(Contribution, &reordered[1], &reordered[2]);
    var second: [4]u32 = undefined;
    try settlePassive(&tracks, &reordered, .{ .gap_64 = 3 * px, .available_64 = 250 * px, .stretch = false }, &second);
    try std.testing.expectEqual(result, second);
}

test "fixed floors and fractional final residues use actual track axes" {
    const px = grid.subpixels_per_px;
    const floors = [_]Track{ .{ .auto_above = 14 * px }, .auto, .{ .auto_above = 29 * px } };
    const measurements = [_]Contribution{
        .{ .first = 0, .span = 3, .outer_64 = 92 * px },
        .{ .first = 1, .span = 1, .outer_64 = 12 * px },
    };
    var result: [3]u32 = undefined;
    try settlePassive(&floors, &measurements, .{ .gap_64 = 5 * px, .available_64 = 250 * px, .stretch = false }, &result);
    try std.testing.expectEqual([3]u32{ 14 * px, 39 * px, 29 * px }, result);
    const automatic = [_]Track{ .auto, .auto, .auto };
    try settlePassive(&automatic, &.{.{ .first = 0, .span = 3, .outer_64 = 0 }}, .{ .gap_64 = 0, .available_64 = 100 * px, .stretch = true }, &result);
    try std.testing.expectEqual([3]u32{ 2133, 2133, 2134 }, result);
    const last = result;
    try std.testing.expectError(error.UnsupportedGridScope, settlePassive(&automatic, &.{.{ .first = 1, .span = 3, .outer_64 = px }}, .{ .gap_64 = 0, .available_64 = 100 * px, .stretch = true }, &result));
    try std.testing.expectEqual(last, result);
}
