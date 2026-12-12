const std = @import("std");
const layout = @import("layout");
const positioned = @import("positioned.zig");
const document_links = @import("document_layout_links.zig");

/// Real normal-flow slots retained for the existing positioned pass.
/// This lease does not authorize any new positioning or auto-port scope.
pub const Projection = struct {
    blocks: []layout.Block,
    boxes: []layout.Box,
    original_slots: []usize,
    any_positioned: bool,

    pub fn deinit(self: *Projection, a: std.mem.Allocator) void {
        a.free(self.original_slots);
        a.free(self.boxes);
        a.free(self.blocks);
        self.* = undefined;
    }
};

const bytes_per_normal = @sizeOf(layout.Block) + @sizeOf(layout.Box) + @sizeOf(usize);
pub const ordinary_lease_bytes = layout.max_blocks * (bytes_per_normal + document_links.bytes_per_owner);

pub noinline fn build(a: std.mem.Allocator, input: []const layout.Block, placements: []const positioned.Placement, ports: []const ?usize) !Projection {
    if (input.len != placements.len or input.len != ports.len) return error.UnsupportedPositionScope;
    if (input.len > layout.max_blocks) return error.InputLimit;
    var normal_count: usize = 0;
    var any_positioned = false;
    for (placements, ports) |placement, port| {
        any_positioned = any_positioned or placement.position != .static;
        if (!placement.position.outOfFlow() and port == null) normal_count += 1;
    }
    if (!any_positioned and normal_count == input.len) {
        // With no detached rows the old positional remap was identity.
        // Keep its actual forward/stale-owner check before borrowing the
        // full original document; don't allocate duplicate Blocks/Boxes.
        try document_links.validateIdentity(input);
        return .{ .blocks = &.{}, .boxes = &.{}, .original_slots = &.{}, .any_positioned = false };
    }
    const native_bytes = std.math.mul(usize, normal_count, bytes_per_normal) catch return error.InputLimit;
    const map_bytes = std.math.mul(usize, input.len, document_links.bytes_per_owner) catch return error.InputLimit;
    const total = std.math.add(usize, native_bytes, map_bytes) catch return error.InputLimit;
    if (total > ordinary_lease_bytes) return error.InputLimit;

    const normal_blocks = try a.alloc(layout.Block, normal_count);
    errdefer a.free(normal_blocks);
    const normal_boxes = try a.alloc(layout.Box, normal_count);
    errdefer a.free(normal_boxes);
    const original_slots = try a.alloc(usize, normal_count);
    errdefer a.free(original_slots);
    var links = try document_links.build(a, input, placements, ports, .{
        .bytes = map_bytes,
        .work = layout.max_blocks * document_links.work_per_owner,
    });
    defer links.deinit(a);
    std.debug.assert(links.survivor_count == normal_count);

    var count: usize = 0;
    for (input, placements, ports, 0..) |block, placement, port, index| {
        if (placement.position.outOfFlow() or port != null) continue;
        normal_blocks[count] = block;
        const owners = try links.projectedLinks(index);
        normal_blocks[count].flow_parent = owners.flow;
        normal_blocks[count].admitted_flex_owner = owners.flex;
        normal_blocks[count].grid_owner = owners.grid;
        original_slots[count] = index;
        count += 1;
    }
    std.debug.assert(count == normal_count);
    return .{ .blocks = normal_blocks, .boxes = normal_boxes, .original_slots = original_slots, .any_positioned = any_positioned };
}

test "published positioned projection keeps original slot identities across detached and relative owners" {
    const a = std.testing.allocator;
    var blocks = [_]layout.Block{
        .{ .id = 12, .text = "" },
        .{ .id = 30, .text = "" },
        .{ .id = 48, .text = "" },
        .{ .id = 76, .text = "", .flow_parent = 2 },
        .{ .id = 91, .text = "", .grid_owner = 2 },
    };
    const placements: [blocks.len]positioned.Placement = .{ .{}, .{ .position = .absolute }, .{ .position = .relative }, .{}, .{} };
    const ports: [blocks.len]?usize = @splat(null);
    var got = try build(a, &blocks, &placements, &ports);
    defer got.deinit(a);
    try std.testing.expect(got.any_positioned);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2, 3, 4 }, got.original_slots);
    try std.testing.expectEqual(got.blocks.len, got.boxes.len);
    try std.testing.expectEqual(@as(u32, 48), got.blocks[1].id);
    try std.testing.expectEqual(@as(?usize, 1), got.blocks[2].flow_parent);
    try std.testing.expectEqual(@as(?usize, 1), got.blocks[3].grid_owner);
    blocks[3].flow_parent = 1; // Not a normal-flow owner in this transaction.
    try std.testing.expectError(error.UnsupportedPositionScope, build(a, &blocks, &placements, &ports));
    blocks[3].flow_parent = null;
    blocks[3].admitted_flex_owner = blocks.len;
    try std.testing.expectError(error.UnsupportedPositionScope, build(a, &blocks, &placements, &ports));
}

test "each projection reservation unwinds before calling the actual layout engine" {
    const input = [_]layout.Block{.{ .id = 7, .text = "" }};
    for (0..4) |i| {
        var limited = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = i });
        try std.testing.expectError(error.OutOfMemory, build(limited.allocator(), &input, &.{.{ .position = .relative }}, &.{null}));
        try std.testing.expectEqual(limited.allocated_bytes, limited.freed_bytes);
    }
}

test "static single phase validates real owner links without a projected allocation" {
    var limited = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    const a = limited.allocator();
    var blocks = [_]layout.Block{
        .{ .id = 2, .text = "" },
        .{ .id = 8, .text = "", .flow_parent = 0 },
    };
    var result = try build(a, &blocks, &.{ .{}, .{} }, &.{ null, null });
    defer result.deinit(a);
    try std.testing.expect(!result.any_positioned and result.blocks.len == 0);
    try std.testing.expectEqual(@as(usize, 0), limited.allocations);
    blocks[1].flow_parent = 1;
    try std.testing.expectError(error.UnsupportedPositionScope, build(a, &blocks, &.{ .{}, .{} }, &.{ null, null }));
}
