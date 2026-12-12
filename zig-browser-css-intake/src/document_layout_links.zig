const std = @import("std");
const layout = @import("layout");
const positioned = @import("positioned.zig");

/// Persistent source-order identities for one checked layout transaction,
/// not paint material and not a claim that the compatibility engine can
/// materialize all of these boxes. Zero is not a usable key.
pub const Key = struct { original_slot: u32, layout_id: u32 };
pub const Links = struct {
    flow: ?usize,
    flex: ?usize,
    grid: ?usize,
};
pub const Budget = struct { bytes: usize, work: usize };
const detached = std.math.maxInt(u32);
const Slot = struct { layout_id: u32, normal_slot: u32 };
pub const bytes_per_owner = @sizeOf(Slot);
// One classification, one slot write, and no more than three parent
// checks per row, with room for either bounded traversal of the roster.
pub const work_per_owner = 8;

pub const Graph = struct {
    // No copied style, text, line material, or foreign frame identities.
    input: []const layout.Block,
    slots: []Slot,
    survivor_count: usize,

    pub fn deinit(self: *Graph, a: std.mem.Allocator) void {
        a.free(self.slots);
        self.* = undefined;
    }

    pub fn resolve(self: Graph, key: Key) !?usize {
        if (key.layout_id == 0 or key.original_slot >= self.slots.len)
            return error.UnsupportedPositionScope;
        const at = self.slots[key.original_slot];
        if (at.layout_id != key.layout_id) return error.UnsupportedPositionScope;
        return if (at.normal_slot == detached) null else at.normal_slot;
    }

    fn parent(self: Graph, original: usize, target: ?usize) !?usize {
        const slot = target orelse return null;
        if (slot >= original) return error.UnsupportedPositionScope;
        const parent_slot = self.slots[slot].normal_slot;
        if (parent_slot == detached) return error.UnsupportedPositionScope;
        return parent_slot;
    }

    pub fn projectedLinks(self: Graph, original: usize) !Links {
        if (original >= self.slots.len or self.slots[original].normal_slot == detached)
            return error.UnsupportedPositionScope;
        const block = &self.input[original];
        return .{
            .flow = try self.parent(original, block.flow_parent),
            .flex = try self.parent(original, block.admitted_flex_owner),
            .grid = try self.parent(original, block.grid_owner),
        };
    }
};

/// Stable default fast path for an unprojected static roster; no duplicate
/// block array and no graph allocation. The same earlier-parent invariant
/// applies to all three actual registered dependency roles.
pub fn validateIdentity(input: []const layout.Block) !void {
    for (input, 0..) |*block, index| {
        for ([_]?usize{ block.flow_parent, block.admitted_flex_owner, block.grid_owner }) |owner| {
            if (owner) |parent| if (parent >= index) return error.UnsupportedPositionScope;
        }
    }
}

/// Counted topology allocation. The existing layout adapter still applies
/// its original owner ceiling; a larger standalone topology budget cannot
/// affect native layout, clipping, focus, paint or publication.
pub noinline fn build(a: std.mem.Allocator, input: []const layout.Block, placements: []const positioned.Placement, ports: []const ?usize, budget: Budget) !Graph {
    if (input.len != placements.len or input.len != ports.len) return error.UnsupportedPositionScope;
    if (input.len >= detached) return error.InputLimit;
    const bytes = std.math.mul(usize, input.len, bytes_per_owner) catch return error.InputLimit;
    const work = std.math.mul(usize, input.len, work_per_owner) catch return error.InputLimit;
    if (bytes > budget.bytes or work > budget.work) return error.InputLimit;
    const slots = try a.alloc(Slot, input.len);
    errdefer a.free(slots);
    var graph: Graph = .{ .input = input, .slots = slots, .survivor_count = 0 };
    for (input, placements, ports, 0..) |*block, place, port, original| {
        const kept = !place.position.outOfFlow() and port == null;
        slots[original] = .{
            .layout_id = block.id,
            .normal_slot = if (kept) @intCast(graph.survivor_count) else detached,
        };
        if (kept) {
            // Only inspect earlier rows, which are already initialized.
            _ = try graph.projectedLinks(original);
            graph.survivor_count += 1;
        }
    }
    return graph;
}

test "graph retains an earlier layout dependency past the default material ceiling" {
    const n = layout.max_blocks + 7;
    const first_real_parent = 2;
    const far_owner = n - 2;
    const far_child = n - 1;
    const a = std.testing.allocator;
    const blocks = try a.alloc(layout.Block, n);
    defer a.free(blocks);
    const places = try a.alloc(positioned.Placement, n);
    defer a.free(places);
    const ports = try a.alloc(?usize, n);
    defer a.free(ports);
    for (blocks, places, ports, 0..) |*block, *place, *port, i| {
        block.* = .{ .id = @intCast(10 + i * 3), .text = "" };
        place.* = .{};
        port.* = null;
    }
    // An unrelated absolute row changes the projected index but not either
    // stable input identity. The parent's off-aperture status is deliberately
    // not an input to building the layout dependency graph.
    places[1].position = .absolute;
    blocks[far_owner].grid_owner = first_real_parent;
    blocks[far_child].flow_parent = far_owner;
    const budget: Budget = .{ .bytes = n * bytes_per_owner, .work = n * work_per_owner };
    try std.testing.expectError(error.InputLimit, build(a, blocks, places, ports, .{ .bytes = budget.bytes - 1, .work = budget.work }));
    try std.testing.expectError(error.InputLimit, build(a, blocks, places, ports, .{ .bytes = budget.bytes, .work = budget.work - 1 }));
    var graph = try build(a, blocks, places, ports, budget);
    defer graph.deinit(a);
    try std.testing.expectEqual(@as(usize, n - 1), graph.survivor_count);
    try std.testing.expectEqual(@as(?usize, first_real_parent - 1), (try graph.projectedLinks(far_owner)).grid);
    try std.testing.expectEqual(@as(?usize, far_owner - 1), (try graph.projectedLinks(far_child)).flow);
    try std.testing.expectEqual(@as(?usize, far_child - 1), try graph.resolve(.{ .original_slot = far_child, .layout_id = blocks[far_child].id }));
    try std.testing.expectEqual(@as(?usize, null), try graph.resolve(.{ .original_slot = 1, .layout_id = blocks[1].id }));
    try std.testing.expectError(error.UnsupportedPositionScope, graph.resolve(.{ .original_slot = far_owner, .layout_id = blocks[far_child].id }));
    const opt: layout.Options = .{ .width = 180, .height = 96 };
    var boxes: [0]layout.Box = .{};
    var lines: [0]layout.Line = .{};
    try std.testing.expectError(error.InputLimit, layout.layout(blocks, opt, &boxes, &lines));
}
