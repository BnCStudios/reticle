//! Proof that one unresolved, layout-independent background route cannot
//! influence any paint in an immutable initial frame. This does not attest a
//! response body, produce a missing-resource outcome, or alter computed CSS.
//! The caller owns both the complete computed consumer census and final
//! native paint geometry; never construct them from the reference browser.
const std = @import("std");

/// Signed, outward-conservative edges in the same 1/64 CSS px coordinates.
pub const Rect64 = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,

    fn positive(r: Rect64) bool {
        return r.left < r.right and r.top < r.bottom;
    }
};

pub const Revision = enum(u64) { _ };
pub const Route = enum(u32) { _ };
pub const Source = enum(u32) { _ };
pub const Key = struct { source: Source, fragment: u16, layer: u8 };
pub const FrameMode = enum { initial_unscrolled, scrolled, scroll_unknown };
pub const Frame = struct { revision: Revision, viewport: Rect64, mode: FrameMode };

/// The only admissible bound is a fixed-boundary ordinary background with
/// no propagation, transform, overflow or ancestor effect that could move,
/// spread or relocate its pixels. Unsupported input is not empty ink.
pub const Extent = union(enum) {
    ordinary_clipped_border_upper_bound: Rect64,
    unproved_clip,
    unresolved_placement,
    overflow_or_effect,
    transformed_or_positioned,
    scroll_dependent,
    propagated_canvas,
};
pub const Placement = struct { frame: Frame, route: Route, consumer: Key, extent: Extent };
pub const Query = struct { frame: Frame, route: Route, expected: []const Key, final: []const Placement };
pub const Hold = error{ UnprovedFrame, IncompleteConsumerSet, UnprovedPlacement, MayPaint };
pub const Witness = struct { frame: Frame, route: Route, excluded_count: usize };

fn keyOrder(a: Key, b: Key) std.math.Order {
    for ([_][2]u32{ .{ @backingInt(a.source), @backingInt(b.source) }, .{ a.fragment, b.fragment }, .{ a.layer, b.layer } }) |field| {
        const order = std.math.order(field[0], field[1]);
        if (order != .eq) return order;
    }
    return .eq;
}

/// Whole paint bound only. A merely touching or fractionally adjacent
/// candidate is not a safe exclusion. Used by the census and known art.
pub fn outsideGuardedAperture(aperture_rect: Rect64, bounds: Rect64) bool {
    if (!aperture_rect.positive() or !bounds.positive()) return false;
    const guard = 64;
    return @as(i64, bounds.right) + guard < aperture_rect.left or
        @as(i64, bounds.bottom) + guard < aperture_rect.top or
        @as(i64, bounds.left) - guard > aperture_rect.right or
        @as(i64, bounds.top) - guard > aperture_rect.bottom;
}

pub fn prove(q: Query) Hold!Witness {
    const v = q.frame.viewport;
    if (q.frame.mode != .initial_unscrolled or v.left != 0 or v.top != 0 or !v.positive()) return error.UnprovedFrame;
    if (q.expected.len == 0 or q.expected.len != q.final.len) return error.IncompleteConsumerSet;
    for (q.expected, q.final, 0..) |want, got, index| {
        if (index != 0 and keyOrder(q.expected[index - 1], want) != .lt) return error.IncompleteConsumerSet;
        if (got.route != q.route or keyOrder(want, got.consumer) != .eq) return error.IncompleteConsumerSet;
        if (!std.meta.eql(q.frame, got.frame)) return error.UnprovedFrame;
        const bounds = switch (got.extent) {
            .ordinary_clipped_border_upper_bound => |r| r,
            else => return error.UnprovedPlacement,
        };
        if (!bounds.positive()) return error.UnprovedPlacement;
        if (!outsideGuardedAperture(v, bounds)) return error.MayPaint;
    }
    return .{ .frame = q.frame, .route = q.route, .excluded_count = q.expected.len };
}

const viewport: Frame = .{ .revision = @fromBackingInt(@intCast(2)), .mode = .initial_unscrolled, .viewport = .{ .left = 0, .top = 0, .right = 1280 * 64, .bottom = 800 * 64 } };
const route: Route = @fromBackingInt(@intCast(9));
fn key(source: u32) Key {
    return .{ .source = @fromBackingInt(@intCast(source)), .fragment = 0, .layer = 0 };
}
fn placement(source: u32, bounds: Rect64) Placement {
    return .{ .frame = viewport, .route = route, .consumer = key(source), .extent = .{ .ordinary_clipped_border_upper_bound = bounds } };
}
fn boxAtY64(y: i32) Rect64 {
    return .{ .left = 40 * 64, .top = y, .right = 1260 * 64, .bottom = y + 323 * 64 };
}

test "all four box positions allow only the initial 800px frame; taller frame is visible" {
    const keys = [_]Key{ key(198), key(323), key(496), key(714) };
    var final = [_]Placement{
        placement(198, boxAtY64(66065)),
        placement(323, boxAtY64(136298)),
        placement(496, boxAtY64(208720)),
        placement(714, boxAtY64(284598)),
    };
    var q: Query = .{ .frame = viewport, .route = route, .expected = &keys, .final = &final };
    try std.testing.expectEqual(@as(usize, 4), (try prove(q)).excluded_count);
    q.frame.viewport.bottom = 1200 * 64;
    try std.testing.expectError(error.UnprovedFrame, prove(q));
    for (&final) |*p| p.frame = q.frame;
    try std.testing.expectError(error.MayPaint, prove(q));
}

test "partial overlap, contact, and fractional fringes stay held" {
    for ([_]i32{ 799 * 64, 800 * 64, 800 * 64 + 1, 801 * 64 }) |y| {
        const final = [_]Placement{placement(7, boxAtY64(y))};
        try std.testing.expectError(error.MayPaint, prove(.{ .frame = viewport, .route = route, .expected = &.{key(7)}, .final = &final }));
    }
    const beyond = [_]Placement{placement(7, boxAtY64(801 * 64 + 1))};
    _ = try prove(.{ .frame = viewport, .route = route, .expected = &.{key(7)}, .final = &beyond });
}

test "no omission, duplicate source, mismatched fragment or different route" {
    const bounds = boxAtY64(1032 * 64);
    var final = [_]Placement{ placement(7, bounds), placement(9, bounds) };
    var q: Query = .{ .frame = viewport, .route = route, .expected = &.{ key(7), key(9) }, .final = final[0..1] };
    try std.testing.expectError(error.IncompleteConsumerSet, prove(q));
    q.final = &final;
    q.expected = &.{ key(7), key(7) };
    final[1].consumer = key(7);
    try std.testing.expectError(error.IncompleteConsumerSet, prove(q));
    q.expected = &.{ key(7), key(9) };
    final[1].consumer = key(9);
    final[1].consumer.fragment = 1;
    try std.testing.expectError(error.IncompleteConsumerSet, prove(q));
    final[1].consumer.fragment = 0;
    final[1].route = @fromBackingInt(@intCast(8));
    try std.testing.expectError(error.IncompleteConsumerSet, prove(q));
}

test "unknown extents, scroll, transforms, overflow and invalid bounds cannot certify" {
    var final = [_]Placement{placement(7, boxAtY64(1000 * 64))};
    var q: Query = .{ .frame = viewport, .route = route, .expected = &.{key(7)}, .final = &final };
    for ([_]Extent{ .unproved_clip, .unresolved_placement, .overflow_or_effect, .transformed_or_positioned, .scroll_dependent, .{ .ordinary_clipped_border_upper_bound = .{ .left = 1, .top = 2, .right = 1, .bottom = 3 } } }) |extent| {
        final[0].extent = extent;
        try std.testing.expectError(error.UnprovedPlacement, prove(q));
    }
    q.frame.mode = .scroll_unknown;
    final[0].frame = q.frame;
    try std.testing.expectError(error.UnprovedFrame, prove(q));
    q.frame.mode = .scrolled;
    final[0].frame = q.frame;
    try std.testing.expectError(error.UnprovedFrame, prove(q));
}

test "warm resize and return cannot reuse a previous frame certificate" {
    var final = [_]Placement{placement(7, boxAtY64(1032 * 64))};
    var q: Query = .{ .frame = viewport, .route = route, .expected = &.{key(7)}, .final = &final };
    const initial = try prove(q);
    // Keep the same route, consumer, initial viewport origin, and style geometry.
    q.frame.revision = @fromBackingInt(@intCast(3));
    q.frame.viewport.bottom = 1200 * 64;
    try std.testing.expectError(error.UnprovedFrame, prove(q));
    final[0].frame = q.frame;
    try std.testing.expectError(error.MayPaint, prove(q));

    // Returning to the same clip still requires fresh final-placement evidence.
    q.frame = viewport;
    q.frame.revision = @fromBackingInt(@intCast(4));
    try std.testing.expectError(error.UnprovedFrame, prove(q));
    final[0].frame = q.frame;
    const returned = try prove(q);
    try std.testing.expect(returned.frame.revision != initial.frame.revision);
    try std.testing.expectEqual(initial.route, returned.route);
}

test "a propagated canvas background cannot use the source box as an upper bound" {
    var final = [_]Placement{placement(7, boxAtY64(1032 * 64))};
    const q: Query = .{ .frame = viewport, .route = route, .expected = &.{key(7)}, .final = &final };
    _ = try prove(q);
    final[0].extent = .propagated_canvas;
    try std.testing.expectError(error.UnprovedPlacement, prove(q));
}
