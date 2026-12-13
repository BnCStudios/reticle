//! CSS Grid §6.6 / §12.5. Single-track contributions on an axis with
//! fixed and auto-maximum tracks. Collection is independent of placement,
//! paint and controls; all lengths are already measured outer 1/64 px.
const std = @import("std");
const g = @import("grid_tracks.zig");
const intrinsic = @import("grid_intrinsic_tracks.zig");
const Error = g.Error || intrinsic.Error;

pub const Demand = struct {
    floor: u32 = 0,
    growth: u32 = 0,

    /// Non-replaced item with an auto preferred size, no preferred ratio,
    /// no cyclic sizing, and no maximum clamp. 'explicit' includes edges.
    /// Use computed overflow, not the presence of physical scrollbars.
    pub fn automatic(min_content: u32, max_content: u32, edges: u32, explicit: ?u32, scrollable: bool) Error!Demand {
        if (min_content < edges or max_content < min_content or max_content > g.max_extent or
            (explicit orelse edges) < edges or (explicit orelse 0) > g.max_extent)
            return error.UnsupportedGridScope;
        const floor = explicit orelse if (scrollable) edges else min_content;
        return .{ .floor = floor, .growth = @max(floor, max_content) };
    }

    pub fn exact(size: u32) Demand {
        return .{ .floor = size, .growth = size };
    }

    pub fn include(self: *Demand, item: Demand) void {
        self.floor = @max(self.floor, item.floor);
        self.growth = @max(self.growth, item.growth);
    }
};

/// Reserve fixed tracks and all original gutters before sharing growth.
/// A fixed minimum (even zero) ignores the item's automatic minimum, but
/// its auto maximum still participates in growth before final stretch.
/// Resolve into local scratch so unsupported inputs never partially settle.
pub fn settle(tracks: []g.Track, demands: []const Demand, options: intrinsic.Options) Error!void {
    if (tracks.len == 0 or tracks.len > g.max_tracks or tracks.len != demands.len or
        options.gap_64 > g.max_extent or (options.available_64 orelse 0) > g.max_extent)
        return error.UnsupportedGridScope;
    var reserved = @as(u64, options.gap_64) * (tracks.len - 1);
    var index: [g.max_tracks]usize = undefined;
    var floor: [g.max_tracks]u32 = undefined;
    var growth: [g.max_tracks]u32 = undefined;
    var result: [g.max_tracks]u32 = undefined;
    var n: usize = 0;
    for (tracks, demands, 0..) |track, d, i| {
        if (d.floor > d.growth or d.growth > g.max_extent) return error.UnsupportedGridScope;
        switch (track) {
            .fixed => |v| {
                reserved += try g.resolve(v, options.available_64);
                continue;
            },
            .auto => floor[n] = d.floor,
            .auto_above => |v| floor[n] = v,
            else => return error.UnsupportedGridScope,
        }
        index[n] = i;
        growth[n] = @max(floor[n], d.growth);
        n += 1;
    }
    if (n == 0) return error.UnsupportedGridScope;
    if (reserved > g.max_extent) return error.InputLimit;
    if (options.available_64) |available| {
        const used = try intrinsic.settleNonSpanningAuto(floor[0..n], growth[0..n], .{
            .available_64 = available -| @as(u32, @intCast(reserved)),
            .gap_64 = 0,
            .stretch = options.stretch,
        }, result[0..n]);
        if (reserved + used > g.max_extent) return error.InputLimit;
    } else {
        for (growth[0..n], result[0..n]) |limit, *size| {
            reserved += limit;
            if (reserved > g.max_extent) return error.InputLimit;
            size.* = limit;
        }
    }
    for (index[0..n], result[0..n]) |at, size| tracks[at] = .{ .fixed = .{ .px_64 = size } };
}

const unit = g.subpixels_per_px;
fn px(n: u32) g.Track {
    return .{ .fixed = .{ .px_64 = n * unit } };
}

test "Grid item minimum keeps scrolling and clipping distinct, including margins and edges" {
    const d = try Demand.automatic(176 * unit, 176 * unit, 6 * unit, null, false);
    const scroll = try Demand.automatic(176 * unit, 176 * unit, 6 * unit, null, true);
    const explicit = try Demand.automatic(176 * unit, 176 * unit, 6 * unit, 12 * unit, false);
    try std.testing.expectEqual(@as(u32, 6 * unit), scroll.floor);
    try std.testing.expectEqual(@as(u32, 12 * unit), explicit.floor);
    const margins = try Demand.automatic(186 * unit, 186 * unit, 16 * unit, null, false);
    for ([_]Demand{ d, scroll, explicit, margins }, [_]u32{ 176, 80, 80, 186 }) |item, expected| {
        var tracks = [_]g.Track{ px(7), .auto, px(3) };
        try settle(&tracks, &.{ .{}, item, .{} }, .{ .gap_64 = 5 * unit, .available_64 = 100 * unit, .stretch = true });
        try std.testing.expectEqual(px(expected), tracks[1]);
    }
}

test "Grid item minimum preserves explicit zero floor and maximizes before stretching" {
    const demands = [_]Demand{ .exact(200 * unit), .exact(40 * unit), .{} };
    const original = [_]g.Track{ .{ .auto_above = 0 }, .auto, px(20) };
    var tracks = original;
    const options = intrinsic.Options{ .gap_64 = 5 * unit, .available_64 = 150 * unit, .stretch = true };
    try settle(&tracks, &demands, options);
    try std.testing.expectEqualDeep([_]g.Track{ px(80), px(40), px(20) }, tracks);
    tracks = original;
    try settle(&tracks, &demands, .{ .gap_64 = 5 * unit, .available_64 = 290 * unit, .stretch = true });
    try std.testing.expectEqualDeep([_]g.Track{ px(210), px(50), px(20) }, tracks);
    tracks = original;
    try settle(&tracks, &demands, .{ .gap_64 = 5 * unit, .available_64 = null, .stretch = true });
    try std.testing.expectEqualDeep([_]g.Track{ px(200), px(40), px(20) }, tracks);
}

test "Grid item minimum groups competing items without losing independent growth limits" {
    var item = try Demand.automatic(40 * unit, 120 * unit, 0, null, false);
    item.include(.exact(60 * unit));
    try std.testing.expectEqual(Demand{ .floor = 60 * unit, .growth = 120 * unit }, item);
    var tracks = [_]g.Track{ .{ .fixed = .{ .percent = g.scale / 4 } }, .auto, .auto };
    try settle(&tracks, &.{ .{}, item, .exact(10 * unit) }, .{ .gap_64 = 5 * unit, .available_64 = 120 * unit, .stretch = false });
    try std.testing.expectEqual(px(70), tracks[1]);
    try std.testing.expectEqual(px(10), tracks[2]);
}

test "Grid item minimum unsupported values and unsafe extents are atomic" {
    const options = intrinsic.Options{ .gap_64 = 0, .available_64 = null, .stretch = false };
    var tracks = [_]g.Track{ .auto, px(1) };
    const before = tracks;
    try std.testing.expectError(error.InputLimit, settle(&tracks, &.{ .exact(g.max_extent), .{} }, options));
    try std.testing.expectError(error.UnsupportedGridScope, settle(&tracks, &.{ .{ .floor = 10, .growth = 9 }, .{} }, options));
    try std.testing.expectError(error.UnsupportedGridScope, Demand.automatic(1, 2, 3, null, false));
    try std.testing.expectEqualDeep(before, tracks);
}
