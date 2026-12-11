//! Bounded intrinsic sizing for a source-owned nowrap flex subtree.
//! Fixed point lengths are in 1/64 CSS px. This module does not bind layout or paint.
const std = @import("std");
const flex = @import("flex_advanced.zig");

pub const Pair = struct { min: u32 = 0, max: u32 = 0 };
pub const Basis = union(enum) { auto, definite: u32, percent_zero };
pub const Kind = union(enum) {
    leaf: Pair,
    row: u32, // fixed gap; only zero-delta auto-basis members
    column, // intrinsic cross size, no aspect ratio or percentage transfer
    absent, // display:none; must not own any nodes in this graph
};
pub const Node = struct {
    owner: ?usize,
    kind: Kind,
    specified_content: ?u32 = null,
    min_content: ?u32 = null,
    max_content: ?u32 = null,
    inset: u32 = 0,
    before: i32 = 0,
    after: i32 = 0,
    basis: Basis = .auto,
    grow: f64 = 0,
    shrink: f64 = 1,
    // Opaque provenance: the caller has to prove shaping, replaced bounds,
    // absence of fragmentation/foreign formatting, and source ownership.
    certified: bool = false,
};
pub const Contribution = struct { raw: Pair, content: Pair, outer: Pair };
const limit = 1 << 24;
const capacity = 24;
pub const Error = error{ UnsupportedIntrinsicScope, InvalidIntrinsicOwner, IntrinsicLimit };

fn checked(value: i64) Error!u32 {
    if (value < 0 or value > limit) return error.IntrinsicLimit;
    return @intCast(value);
}

fn outerSize(size: u32, node: Node) Error!u32 {
    return checked(@max(0, @as(i64, size) + node.inset + node.before + node.after));
}

pub const Scope = struct {
    nodes: []const Node,

    pub fn measure(scope: Scope, output: []Contribution) Error!void {
        const nodes = scope.nodes;
        if (nodes.len == 0 or nodes.len > capacity or nodes.len != output.len) return error.IntrinsicLimit;
        var depth: [capacity]u8 = @splat(0);
        for (nodes, 0..) |node, i| {
            if (!node.certified) return error.UnsupportedIntrinsicScope;
            if (node.owner) |owner| {
                if (owner >= i or (nodes[owner].kind != .row and nodes[owner].kind != .column))
                    return error.InvalidIntrinsicOwner;
                depth[i] = depth[owner] + 1;
                if (depth[i] > 4) return error.IntrinsicLimit;
            }
        }
        var staged: [capacity]Contribution = undefined;
        var i = nodes.len;
        while (i > 0) {
            i -= 1;
            const node = nodes[i];
            var raw: Pair = switch (node.kind) {
                .leaf => |m| m,
                .row, .column, .absent => .{},
            };
            if (raw.min > raw.max or raw.max > limit) return error.IntrinsicLimit;
            if (node.kind == .absent) {
                staged[i] = .{ .raw = .{}, .content = .{}, .outer = .{} };
                continue;
            }
            if (node.kind == .row or node.kind == .column) {
                var count: usize = 0;
                for (nodes[i + 1 ..], i + 1..) |child, j| {
                    if (child.owner != i or child.kind == .absent) continue;
                    if (node.kind == .row) {
                        // Not the general Flexbox intrinsic sizing algorithm.
                        // Every member contributes exactly its flex base,
                        // so the ideal algorithm's desired flex fraction
                        // is zero even for a positive shrink factor. Negative margins also need signed
                        // placement support from the eventual renderer.
                        const trial_base = child.specified_content orelse staged[j].raw.max;
                        if (child.basis != .auto or child.grow != 0 or !std.math.isFinite(child.shrink) or child.shrink < 0 or
                            child.before < 0 or child.after < 0 or staged[j].outer.min != staged[j].outer.max or
                            staged[j].content.min != trial_base)
                            return error.UnsupportedIntrinsicScope;
                        const gap = if (count == 0) 0 else node.kind.row;
                        raw.min = try checked(@as(i64, raw.min) + gap + staged[j].outer.min);
                        raw.max = raw.min;
                    } else {
                        raw.min = @max(raw.min, staged[j].outer.min);
                        raw.max = @max(raw.max, staged[j].outer.max);
                    }
                    count += 1;
                }
            }
            const preferred = if (node.specified_content) |width| Pair{ .min = width, .max = width } else raw;
            const min = node.min_content orelse 0;
            const max = node.max_content orelse limit;
            if (preferred.max > limit or min > limit or max > limit or node.inset > limit)
                return error.IntrinsicLimit;
            const content: Pair = .{
                .min = @max(min, @min(max, preferred.min)),
                .max = @max(min, @min(max, preferred.max)),
            };
            staged[i] = .{ .raw = raw, .content = content, .outer = .{
                .min = try outerSize(content.min, node),
                .max = try outerSize(content.max, node),
            } };
        }
        @memcpy(output, staged[0..nodes.len]);
    }
};

/// Build one outer Flexbox item, separating raw content and the auto minimum
/// from the flex basis. This bounded placement bridge rejects signed margins,
/// which the existing flexible-length kernel cannot position.
pub fn item(node: Node, sizes: Contribution, definite_main: bool, cross: u32) Error!flex.Item {
    if (!node.certified or node.kind == .absent or node.before < 0 or node.after < 0)
        return error.UnsupportedIntrinsicScope;
    const base = switch (node.basis) {
        .auto => node.specified_content orelse sizes.raw.max,
        .definite => |w| w,
        .percent_zero => if (definite_main) 0 else sizes.raw.max,
    };
    // Non-replaced, overflow-visible only. No transferred size suggestion.
    const suggested = @min(node.specified_content orelse limit, sizes.raw.min);
    const min = node.min_content orelse @min(suggested, node.max_content orelse (limit -| node.inset));
    const max = @max(min, node.max_content orelse (limit -| node.inset));
    return .{
        .base = try checked(@as(i64, base) + node.inset),
        .inner_base = base,
        .min_main = try checked(@as(i64, min) + node.inset),
        .max_main = try checked(@as(i64, max) + node.inset),
        .cross = cross,
        .cross_auto = false,
        .grow = node.grow,
        .shrink = node.shrink,
        .order = 0,
        .main_before = @intCast(node.before),
        .main_after = @intCast(node.after),
        .cross_before = 0,
        .cross_after = 0,
        .alignment_override = null,
    };
}

fn px(comptime n: comptime_float) u32 {
    return @intFromFloat(n * 64);
}

test "six exact pinned Chromium intrinsic flex geometries" {
    for (0..6) |scenario| {
        const nodes = [_]Node{
            .{ .certified = true, .owner = null, .kind = .{ .row = 0 }, .basis = if (scenario == 2) .percent_zero else .auto, .grow = if (scenario == 2) 1 else 0, .min_content = if (scenario == 4) 0 else null },
            .{ .certified = true, .owner = 0, .kind = if (scenario == 1) .{ .leaf = .{ .min = px(22.609375), .max = px(22.609375) } } else .absent, .specified_content = px(48), .shrink = 0 },
            .{ .certified = true, .owner = 0, .kind = .{ .leaf = .{} }, .specified_content = px(48), .shrink = 0 },
            .{ .certified = true, .owner = 0, .kind = .column, .before = @intCast(px(4)), .shrink = 0 },
            .{ .certified = true, .owner = 3, .kind = .{ .leaf = .{} }, .specified_content = px(32.5) },
            .{ .certified = true, .owner = null, .kind = .{ .leaf = .{} }, .basis = .percent_zero, .grow = 1, .min_content = 0, .max_content = if (scenario == 2) px(160) else null },
            .{ .certified = true, .owner = null, .kind = .{ .leaf = .{} }, .basis = if (scenario == 2) .percent_zero else .auto, .grow = if (scenario == 2) 1 else 0, .shrink = if (scenario == 2) 1 else 0, .specified_content = if (scenario == 2) null else px(50) },
        };
        var sizes: [nodes.len]Contribution = undefined;
        try (Scope{ .nodes = &nodes }).measure(&sizes);
        try std.testing.expectEqual(if (scenario == 1) px(132.5) else px(84.5), sizes[0].raw.max);
        const items = [_]flex.Item{
            try item(nodes[0], sizes[0], true, px(48)),
            try item(nodes[5], sizes[5], true, px(40)),
            try item(nodes[6], sizes[6], true, px(48)),
        };
        var slots: [items.len]flex.Slot = undefined;
        const widths = [_]u32{ px(200), px(250), px(600), px(140), px(140), px(202) };
        _ = try flex.place(&items, .{ .main = widths[scenario], .cross = px(64), .main_gap = if (scenario == 5) px(13) else px(12), .justify = .space_between, .align_items = .center, .allow_visible_main_overflow = true, .allow_distributed_visible_main_overflow = true }, &slots);
        const expected = [_][3]u32{
            .{ px(84.5), px(41.5), px(50) },
            .{ px(132.5), px(43.5), px(50) },
            .{ px(208), px(160), px(208) },
            .{ px(84.5), 0, px(50) },
            .{ px(66), 0, px(50) },
            .{ px(84.5), px(41.5), px(50) },
        };
        for (slots, expected[scenario]) |slot, width| try std.testing.expectEqual(width, slot.main_size);
        const x = [_][3]u32{
            .{ 0, px(96.5), px(150) },
            .{ 0, px(144.5), px(200) },
            .{ 0, px(220), px(392) },
            .{ 0, px(96.5), px(108.5) },
            .{ 0, px(78), px(90) },
            .{ 0, px(97.5), px(152) },
        };
        for (slots, x[scenario]) |slot, offset| try std.testing.expectEqual(offset, slot.main);
        for (slots, [_]u32{ px(48), px(40), px(48) }) |slot, height|
            try std.testing.expectEqual(height, slot.cross_size);
        try std.testing.expectEqual(px(8), slots[0].cross);
        try std.testing.expectEqual(px(12), slots[1].cross);
        try std.testing.expectEqual(px(8), slots[2].cross);
    }
}

test "percentage basis preserves indefinite axis and graph failure is atomic" {
    const node: Node = .{ .certified = true, .owner = null, .kind = .{ .leaf = .{ .min = px(10), .max = px(30) } }, .basis = .percent_zero, .min_content = 0 };
    var nodes = [_]Node{node};
    var sizes: [1]Contribution = undefined;
    try (Scope{ .nodes = &nodes }).measure(&sizes);
    try std.testing.expectEqual(px(30), (try item(node, sizes[0], false, 0)).base);
    try std.testing.expectEqual(@as(u32, 0), (try item(node, sizes[0], true, 0)).base);
    try std.testing.expectEqual(px(10), sizes[0].raw.min);
    const old = sizes;
    nodes[0].owner = 0;
    try std.testing.expectError(error.InvalidIntrinsicOwner, (Scope{ .nodes = &nodes }).measure(&sizes));
    try std.testing.expectEqualDeep(old, sizes);
}

test "original leading-group contributions at menu and labeled-logo breakpoints" {
    // Only contributor inputs are transcribed from the independently pinned
    // reference. This is not a replay or proof of native shaping.
    for (0..3) |band| {
        const icon: u32 = if (band == 2) px(100) else px(48);
        const nodes = [_]Node{
            .{ .owner = null, .kind = .{ .row = 0 }, .certified = true },
            .{ .owner = 0, .kind = if (band == 0) .{ .leaf = .{ .min = px(22.609375), .max = px(22.609375) } } else .absent, .specified_content = px(48), .certified = true },
            .{ .owner = 0, .kind = .{ .row = 0 }, .certified = true },
            .{ .owner = 2, .kind = .{ .leaf = .{ .min = icon, .max = icon } }, .certified = true },
            .{ .owner = 0, .kind = .column, .certified = true },
            .{ .owner = 4, .kind = .{ .leaf = .{ .min = px(32.40625), .max = px(32.40625) } }, .before = @intCast(px(4)), .certified = true },
        };
        var sizes: [nodes.len]Contribution = undefined;
        try (Scope{ .nodes = &nodes }).measure(&sizes);
        const expected = [3]u32{ px(132.40625), px(84.40625), px(136.40625) };
        try std.testing.expectEqual(expected[band], sizes[0].raw.min);
        try std.testing.expectEqual(expected[band], sizes[0].raw.max);
        try std.testing.expectEqual(px(36.40625), sizes[4].raw.max);
    }
}

test "a clamp that changes flex base needs general intrinsic algorithm" {
    const nodes = [_]Node{
        .{ .owner = null, .kind = .{ .row = 0 }, .certified = true },
        .{ .owner = 0, .kind = .{ .leaf = .{ .min = px(20), .max = px(20) } }, .max_content = px(10), .certified = true },
    };
    var sizes: [nodes.len]Contribution = undefined;
    try std.testing.expectError(error.UnsupportedIntrinsicScope, (Scope{ .nodes = &nodes }).measure(&sizes));
}
