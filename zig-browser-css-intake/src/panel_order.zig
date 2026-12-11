//! Bounded paint ordering witness for a single isolated, source-owned panel.
//! Separate CSS containing blocks (relative auto included) from true stacks.
const std = @import("std");

const cap = 32;
pub const Error = error{ InvalidOwnership, UnprovedPaint, OutputCapacity };
pub const Rect = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    fn contains(self: Rect, other: Rect) bool {
        return other.x >= self.x and other.y >= self.y and
            @as(u64, other.x) + other.width <= @as(u64, self.x) + self.width and
            @as(u64, other.y) + other.height <= @as(u64, self.y) + self.height;
    }
};
pub const Phase = union(enum) {
    /// Single already-proved isolation context at the lexical root.
    isolated_root,
    ordinary,
    relative_auto,
    /// Absolute leaf with z-index auto, resolved independently from paint.
    absolute_auto: u32,
    relative_positive_stack: u16,
};
pub const Node = struct {
    id: u32,
    parent: ?usize,
    phase: Phase,
    rect: Rect,
    primitive: bool = true,
    /// Supplied only for source-backed bounded opaque rectangles or
    /// independently certified ink; no transformed/overflow/opacity groups.
    ink_confined: bool = true,
};
const Tree = struct {
    owners: [cap]?usize = @splat(null),
    real_stack: [cap]?usize = @splat(null),
    nearest_positioned: [cap]?usize = @splat(null),

    fn build(nodes: []const Node) Error!Tree {
        if (nodes.len == 0 or nodes.len > cap or nodes[0].phase != .isolated_root or nodes[0].parent != null)
            return error.InvalidOwnership;
        var t: Tree = .{};
        for (nodes, 0..) |n, i| {
            if (n.id == 0 or (i != 0 and n.id <= nodes[i - 1].id)) return error.InvalidOwnership;
            if (!n.ink_confined or n.rect.width == 0 or n.rect.height == 0) return error.UnprovedPaint;
            if (i == 0) continue;
            const p = n.parent orelse return error.InvalidOwnership;
            // Lexical preorder: cannot reopen a prior sibling branch.
            if (p >= i or n.phase == .isolated_root) return error.InvalidOwnership;
            var ancestor: ?usize = i - 1;
            while (ancestor != null and ancestor.? != p) ancestor = nodes[ancestor.?].parent;
            if (ancestor == null or nodes[p].phase == .absolute_auto) return error.InvalidOwnership;
            if (!nodes[0].rect.contains(n.rect)) return error.UnprovedPaint;
            t.real_stack[i] = switch (nodes[p].phase) {
                .isolated_root, .relative_positive_stack => p,
                else => t.real_stack[p],
            };
            t.owners[i] = switch (nodes[p].phase) {
                .ordinary => t.owners[p],
                else => p,
            };
            t.nearest_positioned[i] = switch (nodes[p].phase) {
                .relative_auto, .relative_positive_stack => p,
                else => t.nearest_positioned[p],
            };
            switch (n.phase) {
                .absolute_auto => |source| {
                    const at = t.nearest_positioned[i] orelse return error.InvalidOwnership;
                    if (source != nodes[at].id) return error.InvalidOwnership;
                    if (!nodes[at].rect.contains(n.rect)) return error.UnprovedPaint;
                },
                .relative_positive_stack => |z| if (z == 0) return error.UnprovedPaint,
                else => {},
            }
        }
        return t;
    }
};

fn emitOne(nodes: []const Node, i: usize, staged: *[cap]u32, used: *usize) void {
    if (!nodes[i].primitive) return;
    staged[used.*] = nodes[i].id;
    used.* += 1;
}

fn emitOrdinary(nodes: []const Node, t: *const Tree, owner: usize, staged: *[cap]u32, used: *usize) void {
    emitOne(nodes, owner, staged, used);
    for (nodes[owner + 1 ..], owner + 1..) |node, i|
        if (node.phase == .ordinary and t.owners[i] == owner) emitOne(nodes, i, staged, used);
}

fn emitContext(nodes: []const Node, tree: *const Tree, scope: usize, staged: *[cap]u32, used: *usize) void {
    emitOrdinary(nodes, tree, scope, staged, used);
    var levels: [cap]usize = undefined;
    var groups: usize = 0;
    for (nodes[scope + 1 ..], scope + 1..) |node, i| {
        if (tree.real_stack[i] != scope) continue;
        switch (node.phase) {
            .relative_auto, .absolute_auto => emitOrdinary(nodes, tree, i, staged, used),
            .relative_positive_stack => |z| {
                var at = groups;
                // Stable at equal z; do not elevate a nested context above
                // another outer stack by numerically comparing their z's.
                while (at != 0 and nodes[levels[at - 1]].phase.relative_positive_stack > z) : (at -= 1)
                    levels[at] = levels[at - 1];
                levels[at] = i;
                groups += 1;
            },
            else => {},
        }
    }
    for (levels[0..groups]) |i| emitContext(nodes, tree, i, staged, used);
}

/// Returns actual source IDs, not inferred ranks that accidentally leak a
/// nested z-value outside its context. Caller output remains intact on error.
pub fn order(nodes: []const Node, out: []u32) Error!usize {
    const t = try Tree.build(nodes);
    var stage: [cap]u32 = undefined;
    var used: usize = 0;
    emitContext(nodes, &t, 0, &stage, &used);
    if (out.len < used) return error.OutputCapacity;
    @memcpy(out[0..used], stage[0..used]);
    return used;
}

const panel: Rect = .{ .x = 352, .y = 329, .width = 864, .height = 230 };
const upper: Rect = .{ .x = 352, .y = 329, .width = 864, .height = 90 };
const badge: Rect = .{ .x = 360, .y = 339, .width = 25, .height = 12 };
const prose: Rect = .{ .x = 352, .y = 443, .width = 768, .height = 56 };

test "relative non-stack panel and two equal z contexts preserve source groups" {
    const nodes: []const Node = &.{
        .{ .id = 810, .parent = null, .phase = .isolated_root, .rect = panel },
        .{ .id = 821, .parent = 0, .phase = .relative_auto, .rect = panel },
        .{ .id = 822, .parent = 1, .phase = .{ .relative_positive_stack = 10 }, .rect = upper },
        .{ .id = 823, .parent = 2, .phase = .ordinary, .rect = badge },
        .{ .id = 824, .parent = 2, .phase = .{ .relative_positive_stack = 30 }, .rect = badge },
        .{ .id = 830, .parent = 1, .phase = .{ .relative_positive_stack = 10 }, .rect = prose },
        .{ .id = 831, .parent = 5, .phase = .{ .absolute_auto = 830 }, .rect = prose },
        .{ .id = 840, .parent = 1, .phase = .ordinary, .rect = panel },
    };
    var got: [8]u32 = undefined;
    try std.testing.expectEqual(@as(usize, 8), try order(nodes, &got));
    try std.testing.expectEqualSlices(u32, &.{ 810, 821, 840, 822, 823, 824, 830, 831 }, &got);
    const before = got;
    var copy = nodes[0..8].*;
    copy[6].phase.absolute_auto = 821;
    try std.testing.expectError(error.InvalidOwnership, order(&copy, &got));
    try std.testing.expectEqualDeep(before, got);
    copy[6].phase.absolute_auto = 830;
    copy[6].rect = panel;
    try std.testing.expectError(error.UnprovedPaint, order(&copy, &got));
    try std.testing.expectEqualDeep(before, got);
}

test "positive contexts escape relative-auto pseudo group but cannot reopen a source branch" {
    var nodes = [_]Node{
        .{ .id = 1, .parent = null, .phase = .isolated_root, .rect = panel },
        .{ .id = 2, .parent = 0, .phase = .relative_auto, .rect = panel },
        .{ .id = 3, .parent = 1, .phase = .{ .relative_positive_stack = 12 }, .rect = badge },
        .{ .id = 4, .parent = 0, .phase = .{ .relative_positive_stack = 8 }, .rect = badge },
        .{ .id = 5, .parent = 0, .phase = .ordinary, .rect = panel },
    };
    var got: [5]u32 = undefined;
    _ = try order(&nodes, &got);
    try std.testing.expectEqualSlices(u32, &.{ 1, 5, 2, 4, 3 }, &got);
    const before = got;
    nodes[4].parent = 1;
    try std.testing.expectError(error.InvalidOwnership, order(&nodes, &got));
    try std.testing.expectEqualDeep(before, got);
    nodes[4].parent = 0;
    try std.testing.expectError(error.OutputCapacity, order(&nodes, got[0..4]));
    try std.testing.expectEqualDeep(before, got);
}

test "native rectangle paint probes match pinned Chromium overlapping panel witnesses" {
    const nodes: []const Node = &.{
        .{ .id = 1, .parent = null, .phase = .isolated_root, .rect = .{ .x = 0, .y = 5, .width = 145, .height = 90 } },
        .{ .id = 2, .parent = 0, .phase = .relative_auto, .rect = .{ .x = 5, .y = 5, .width = 112, .height = 58 } },
        .{ .id = 3, .parent = 1, .phase = .{ .relative_positive_stack = 10 }, .rect = .{ .x = 5, .y = 5, .width = 80, .height = 40 } },
        .{ .id = 4, .parent = 2, .phase = .ordinary, .rect = .{ .x = 12, .y = 5, .width = 60, .height = 30 } },
        .{ .id = 5, .parent = 2, .phase = .{ .relative_positive_stack = 30 }, .rect = .{ .x = 22, .y = 5, .width = 43, .height = 22 } },
        .{ .id = 6, .parent = 1, .phase = .{ .relative_positive_stack = 10 }, .rect = .{ .x = 35, .y = 17, .width = 42, .height = 26 } },
        .{ .id = 7, .parent = 5, .phase = .{ .absolute_auto = 6 }, .rect = .{ .x = 39, .y = 19, .width = 14, .height = 12 } },
        .{ .id = 8, .parent = 1, .phase = .ordinary, .rect = .{ .x = 5, .y = 13, .width = 90, .height = 35 } },
    };
    const rgb = [_]u24{ 0xeeeeee, 0x5678aa, 0x924433, 0x872759, 0xcc9900, 0x00638a, 0x33aa66, 0x7645bb };
    var sequence: [8]u32 = undefined;
    try std.testing.expectEqual(@as(usize, 8), try order(nodes, &sequence));
    for ([_]struct { x: u32, y: u32, expected: u24 }{
        .{ .x = 26, .y = 18, .expected = 0xcc9900 },
        .{ .x = 55, .y = 20, .expected = 0x00638a },
        .{ .x = 43, .y = 23, .expected = 0x33aa66 },
        .{ .x = 11, .y = 16, .expected = 0x924433 },
        .{ .x = 92, .y = 32, .expected = 0x7645bb },
    }) |sample| {
        var pixel: ?u24 = null;
        for (sequence) |id| {
            const box = nodes[id - 1].rect;
            if (box.contains(.{ .x = sample.x, .y = sample.y, .width = 1, .height = 1 }))
                pixel = rgb[id - 1];
        }
        try std.testing.expectEqual(@as(?u24, sample.expected), pixel);
    }
}
