//! Prototype: classify a backdrop filter as an identity operation on a
//! proved prior-paint domain. It does not decide CSS stacking or layout.
const std = @import("std");

pub const Rect = struct {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,

    fn valid(a: Rect) bool {
        return a.left < a.right and a.top < a.bottom;
    }
    fn overlaps(a: Rect, b: Rect) bool {
        return a.left < b.right and b.left < a.right and a.top < b.bottom and b.top < a.bottom;
    }
    fn contains(a: Rect, b: Rect) bool {
        return a.left <= b.left and a.top <= b.top and a.right >= b.right and a.bottom >= b.bottom;
    }
};
pub const RGB = [3]u8;

/// No unknown item may be represented by a narrower rectangle than its
/// true affected area (e.g. shadow, transform, antialias, effect outsets).
pub const Draw = union(enum) {
    opaque_integer_rect: struct { bounds: Rect, ink: RGB },
    unproved: ?Rect,
};
pub const EdgePolicy = enum { unproved, uniform_preserving_extend };
pub const Inputs = struct {
    /// The entire CSS kernel sample domain *after* correct backdrop-root and
    /// clipping resolution. This is not inferred from the target DOM box.
    sample_domain: Rect,
    /// Known opaque RGB at the start of the actual backdrop-root subgraph.
    initial_canvas: ?RGB,
    /// All previous draws in order within that subgraph.
    prior: []const Draw,
    /// A separate caller must prove that its scene includes every draw
    /// before the filter and excludes all consumer/descendant/future draws.
    exact_order_and_root: bool,
    /// This must mean a constant image remains constant at every sampled
    /// edge; transparent exterior pixels are NOT silently assumed constant.
    edge: EdgePolicy,
    /// Stacking and containing-block effects are already independently
    /// applied. This proof may only omit an identity pixel operation.
    layout_and_stacking_retained: bool,
    saturation_identity: bool = false,
};

/// Shared observed prefix. `exact_order_and_root` is not implied by only
/// having a list of draws: the scene builder must bind it to its actual order.
pub const Sample = struct {
    domain: Rect,
    initial_canvas: ?RGB,
    prior: []const Draw,
    exact_order_and_root: bool,
};

pub fn uniformOpaque(query: Sample) ?RGB {
    const region = query.domain;
    if (!region.valid() or !query.exact_order_and_root) return null;
    var known = query.initial_canvas;
    for (query.prior) |draw| switch (draw) {
        .opaque_integer_rect => |item| {
            if (!item.bounds.valid()) return null;
            if (!item.bounds.overlaps(region)) continue;
            if (item.bounds.contains(region)) {
                // A later wholly opaque cover establishes a fresh query
                // independent of every prior unknown draw.
                known = item.ink;
            } else if (known) |ink| {
                if (!std.mem.eql(u8, &ink, &item.ink)) known = null;
            }
        },
        .unproved => |bounds| {
            if (bounds) |b| {
                if (!b.valid()) return null;
                if (!b.overlaps(region)) continue;
            }
            known = null;
        },
    };
    return known;
}

pub fn provesIdentity(data: Inputs) bool {
    if (!data.layout_and_stacking_retained or data.edge != .uniform_preserving_extend) return false;
    const color = uniformOpaque(.{
        .domain = data.sample_domain,
        .initial_canvas = data.initial_canvas,
        .prior = data.prior,
        .exact_order_and_root = data.exact_order_and_root,
    }) orelse return false;
    return data.saturation_identity or (color[0] == color[1] and color[1] == color[2]);
}

const viewport: Rect = .{ .left = 0, .top = 0, .right = 128, .bottom = 64 };
const sample: Rect = .{ .left = 20, .top = 8, .right = 90, .bottom = 48 };
const patch: Rect = .{ .left = 20, .top = 8, .right = 25, .bottom = 10 };
const outside: Rect = .{ .left = 100, .top = 8, .right = 125, .bottom = 10 };
const white: RGB = @splat(255);
const gray: RGB = @splat(56);
const chromatic: RGB = .{ 226, 28, 52 };

fn example() Inputs {
    return .{
        .sample_domain = sample,
        .initial_canvas = white,
        .prior = &.{},
        .exact_order_and_root = true,
        .edge = .uniform_preserving_extend,
        .layout_and_stacking_retained = true,
    };
}
test "grayscale canvas, unrelated draws and identical partial coatings prove identity" {
    var q = example();
    q.prior = &.{ .{ .unproved = outside }, .{ .opaque_integer_rect = .{ .bounds = patch, .ink = white } } };
    try std.testing.expect(provesIdentity(q));
    q.initial_canvas = null;
    q.prior = &.{ .{ .unproved = null }, .{ .opaque_integer_rect = .{ .bounds = viewport, .ink = gray } } };
    try std.testing.expect(provesIdentity(q));
}
test "contrast and unknown prior effects cannot be removed" {
    var q = example();
    q.prior = &.{.{ .opaque_integer_rect = .{ .bounds = patch, .ink = gray } }};
    try std.testing.expect(!provesIdentity(q));
    q.prior = &.{.{ .unproved = sample }};
    try std.testing.expect(!provesIdentity(q));
    q.prior = &.{.{ .unproved = null }};
    try std.testing.expect(!provesIdentity(q));
}
test "colored backgrounds, uncertain edges and missing structural consequences refuse" {
    var q = example();
    q.initial_canvas = chromatic;
    try std.testing.expect(!provesIdentity(q));
    q.saturation_identity = true;
    try std.testing.expect(provesIdentity(q));
    q.edge = .unproved;
    try std.testing.expect(!provesIdentity(q));
    q = example();
    q.layout_and_stacking_retained = false;
    try std.testing.expect(!provesIdentity(q));
    q = example();
    q.exact_order_and_root = false;
    try std.testing.expect(!provesIdentity(q));
}

test "opaque color result binds exact known prefix, intersection and fresh paint order" {
    var q: Sample = .{ .domain = sample, .initial_canvas = white, .prior = &.{}, .exact_order_and_root = true };
    try std.testing.expectEqual(@as(?RGB, white), uniformOpaque(q));
    q.prior = &.{ .{ .opaque_integer_rect = .{ .bounds = viewport, .ink = chromatic } }, .{ .unproved = outside } };
    try std.testing.expectEqual(@as(?RGB, chromatic), uniformOpaque(q));
    q.prior = &.{ .{ .opaque_integer_rect = .{ .bounds = viewport, .ink = chromatic } }, .{ .unproved = patch } };
    try std.testing.expectEqual(@as(?RGB, null), uniformOpaque(q));
    q.prior = &.{ .{ .unproved = patch }, .{ .opaque_integer_rect = .{ .bounds = viewport, .ink = chromatic } } };
    try std.testing.expectEqual(@as(?RGB, chromatic), uniformOpaque(q));
    q.exact_order_and_root = false;
    try std.testing.expectEqual(@as(?RGB, null), uniformOpaque(q));
}
