//! Intrinsic base increases on a definite ordinary CSS Grid flexible axis.
//! The caller binds the actual placed span and its measured outer minimum.
//! This phase neither applies the final fr nor supplies a paint aperture.
const std = @import("std");
const grid = @import("grid_tracks.zig");

pub const Contribution = struct {
    first: usize,
    span: usize,
    outer_64: u32,
};

pub fn acceptsAxis(tracks: []const grid.Track) bool {
    if (tracks.len == 0 or tracks.len > grid.max_tracks) return false;
    for (tracks) |track| switch (track) {
        .fixed => |length| if (length != .px_64 or length.px_64 > grid.max_extent) return false,
        .flex => |flex| if (flex.minimum != .px_64 or flex.minimum.px_64 > grid.max_extent or
            (flex.minimum_is_auto and flex.minimum.px_64 != 0) or flex.factor > grid.max_factor)
            return false,
        else => return false,
    };
    return true;
}

/// Plan from the original base sizes for the entire flexible group,
/// including singleton items. Apply the largest requested increase per
/// track once. Definite minima and gutters pay down a demand but do
/// not receive an increase; unsupported track/weight bases fail closed.
///
/// No output mutation occurs on any failure. The resulting tracks retain
/// their flex factors so the existing definite-fr solver can freeze real
/// minima and distribute the available space independently.
pub fn resolve(tracks: []const grid.Track, demands: []const Contribution, gap_64: u32, output: []grid.Track) grid.Error!void {
    if (tracks.len > grid.max_tracks or demands.len > grid.max_items or output.len < tracks.len) return error.Capacity;
    if (!acceptsAxis(tracks)) return error.UnsupportedIntrinsicTrack;
    if (gap_64 > grid.max_extent) return error.ExtentLimit;
    var planned: [grid.max_tracks]u32 = @splat(0);
    for (demands) |demand| {
        if (demand.span == 0 or demand.first >= tracks.len or demand.span > tracks.len - demand.first) return error.InvalidSpan;
        if (demand.outer_64 > grid.max_extent) return error.ExtentLimit;
        const occupied = tracks[demand.first..][0..demand.span];
        var used = @as(u64, gap_64) * (demand.span - 1);
        var weight: u64 = 0;
        var count: u32 = 0;
        for (occupied) |track| switch (track) {
            .fixed => |px| used += px.px_64,
            .flex => |fr| {
                used += fr.minimum.px_64;
                if (fr.minimum_is_auto) {
                    weight += fr.factor;
                    count += 1;
                }
            },
            else => unreachable,
        };
        if (count == 0 or used >= demand.outer_64) continue;
        const extra = @as(u64, demand.outer_64) - used;
        // One participant receives the full deficit, without proportional
        // quantization. An all-zero factor set grows equally. Positive
        // sub-unit sums are a separately held spec/stock rounding policy.
        if (count > 1 and weight != 0 and weight < grid.scale) return error.UnsupportedFractionalTrack;
        const slot = planned[demand.first..][0..demand.span];
        for (occupied, slot) |track, *increase| {
            if (track != .flex or !track.flex.minimum_is_auto) continue;
            const add: u64 = if (count == 1)
                extra
            else if (weight == 0) equal: {
                if (extra % count != 0) return error.UnsupportedFractionalTrack;
                break :equal extra / count;
            } else proportional: {
                const binary_factor_unit = grid.scale / 4;
                // Exact quarter-fr factors and bounded intermediate
                // numerators keep a representable lattice share stable
                // even if equal adjacent tracks are coalesced into sets.
                if (track.flex.factor % binary_factor_unit != 0 or
                    extra * (weight / binary_factor_unit) > (1 << 24))
                    return error.UnsupportedFractionalTrack;
                const numerator = extra * track.flex.factor;
                if (numerator % weight != 0) return error.UnsupportedFractionalTrack;
                break :proportional numerator / weight;
            };
            increase.* = @max(increase.*, @as(u32, @intCast(add)));
        }
    }

    var staged: [grid.max_tracks]grid.Track = undefined;
    var extent: u64 = @as(u64, gap_64) * (tracks.len - 1);
    for (tracks, planned[0..tracks.len], staged[0..tracks.len]) |track, add, *write| {
        write.* = track;
        switch (track) {
            .fixed => |px| extent += px.px_64,
            .flex => |fr| {
                const base = @as(u64, fr.minimum.px_64) + add;
                if (base > grid.max_extent) return error.ExtentLimit;
                write.flex.minimum = .{ .px_64 = @intCast(base) };
                write.flex.minimum_is_auto = false;
                extent += base;
            },
            else => unreachable,
        }
    }
    if (extent > grid.max_extent) return error.ExtentLimit;
    @memcpy(output[0..tracks.len], staged[0..tracks.len]);
}

fn testFlexTrack(comptime units: u32) grid.Track {
    return .{ .flex = .{ .factor = units * grid.scale, .minimum = .{ .px_64 = 0 }, .minimum_is_auto = true } };
}

test "definite flexible Grid computes outer contributions from one base snapshot" {
    const t = [_]grid.Track{ testFlexTrack(1), testFlexTrack(1), testFlexTrack(1) };
    const authored = [_]Contribution{
        .{ .first = 0, .span = 1, .outer_64 = 20 * 64 },
        .{ .first = 0, .span = 2, .outer_64 = 32 * 64 },
        .{ .first = 1, .span = 2, .outer_64 = 64 * 64 },
    };
    var output: [3]grid.Track = undefined;
    try resolve(&t, &authored, 0, &output);
    var slots: [3]grid.Slice = undefined;
    _ = try grid.sizeTracks(.{ .tracks = &output, .available = 3 * 64 }, &slots);
    try std.testing.expectEqualSlices(u32, &.{ 20 * 64, 32 * 64, 32 * 64 }, &.{ slots[0].size, slots[1].size, slots[2].size });
    var shuffled: [3]grid.Track = undefined;
    try resolve(&t, &.{ authored[2], authored[1], authored[0] }, 0, &shuffled);
    try std.testing.expectEqualDeep(output, shuffled);
}

test "fixed breadths and gaps pay down a span before weighted auto minima grow" {
    const t = [_]grid.Track{ testFlexTrack(1), .{ .fixed = .{ .px_64 = 6 * 64 } }, testFlexTrack(2) };
    var result: [3]grid.Track = undefined;
    try resolve(&t, &.{.{ .first = 0, .span = 3, .outer_64 = 36 * 64 }}, 3 * 64, &result);
    try std.testing.expectEqual(@as(u32, 8 * 64), result[0].flex.minimum.px_64);
    try std.testing.expectEqual(@as(u32, 16 * 64), result[2].flex.minimum.px_64);
    const stiff = [_]grid.Track{ testFlexTrack(1), .{ .flex = .{ .factor = grid.scale * 2, .minimum = .{ .px_64 = 10 * 64 } } }, testFlexTrack(1) };
    try resolve(&stiff, &.{.{ .first = 0, .span = 2, .outer_64 = 36 * 64 }}, 0, &result);
    try std.testing.expectEqual(@as(u32, 26 * 64), result[0].flex.minimum.px_64);
    try std.testing.expectEqualDeep(stiff[1], result[1]);
}

test "edge-only demands can be carried by real gutters; quantization and invalid spans stay atomic" {
    const t = [_]grid.Track{ testFlexTrack(1), testFlexTrack(2) };
    var output = t;
    try resolve(&t, &.{.{ .first = 0, .span = 2, .outer_64 = 2 * 64 }}, 10 * 64, &output);
    try std.testing.expectEqual(@as(u32, 0), output[0].flex.minimum.px_64);
    try std.testing.expectEqual(@as(u32, 0), output[1].flex.minimum.px_64);
    const previous = output;
    try std.testing.expectError(error.UnsupportedFractionalTrack, resolve(&t, &.{.{ .first = 0, .span = 2, .outer_64 = 64 }}, 0, &output));
    try std.testing.expectError(error.InvalidSpan, resolve(&t, &.{.{ .first = 1, .span = 2, .outer_64 = 64 }}, 0, &output));
    try std.testing.expectEqualDeep(previous, output);
}
