const std = @import("std");

/// Count-sized transaction-private ordinary material scratch. Source order
/// survives through the original parallel slices; none is a Frame or a
/// publication capability. Charge the combined byte cost before allocation.
pub fn Material(comptime Block: type, comptime Position: type, comptime Span: type, comptime Mixed: type, comptime Glyph: type) type {
    return struct {
        blocks: []Block,
        placements: []Position,
        spans: []Span,
        mixed_runs: []?Mixed,
        positioned_runs: []?[]const Glyph,
        stack: []?i64,
        sticky_flex_owners: []?usize,
        sticky_absolute_owners: []?usize,
        containing_rtl: []bool,
        nested_owner: []bool,
        detached_owner: []bool,
        inside_measured_flex: []bool,
        inside_auto_scroll_fit: []bool,
        require_single_run_ink: []bool,
        sticky_inset_band: []bool,
        skipped_auto: []bool,
        sticky_item_counts: []u16,
        in_flow_child_counts: []u8,
        auto_scroll_ports: []?usize,

        const Self = @This();
        const owner_fields = std.meta.fieldNames(Self);
        const byte_budget: usize = 8 * 1024 * 1024;

        pub fn bytes(count: usize) !usize {
            const stride = comptime charge: {
                var sum: usize = 0;
                for (owner_fields) |field| sum += @sizeOf(std.meta.Child(@FieldType(Self, field)));
                break :charge sum;
            };
            const total = std.math.mul(usize, count, stride) catch return error.InputLimit;
            if (total > byte_budget) return error.InputLimit;
            return total;
        }

        pub fn init(a: std.mem.Allocator, count: usize) !Self {
            _ = try bytes(count);
            var result: Self = undefined;
            var n: usize = 0;
            errdefer inline for (owner_fields, 0..) |field, i| {
                if (i < n) a.free(@field(result, field));
            };
            inline for (owner_fields) |field| {
                const Element = std.meta.Child(@FieldType(Self, field));
                const row = try a.alloc(Element, count);
                @field(result, field) = row;
                n += 1;
                if (Element == bool) @memset(row, false) else if (Element == u8 or Element == u16) @memset(row, 0) else if (@typeInfo(Element) == .optional) @memset(row, null) else if (comptime std.mem.eql(u8, field, "spans")) @memset(row, .{});
            }
            return result;
        }

        pub fn deinit(self: *Self, a: std.mem.Allocator) void {
            inline for (owner_fields) |field| a.free(@field(self, field));
            self.* = undefined;
        }
    };
}

test "counted scratch keeps exactly one stable authored slot per field and releases interrupted allocations" {
    const a = std.testing.allocator;
    const M = Material(u32, i32, struct { start: usize = 0, len: usize = 0 }, u64, u32);
    try std.testing.expectError(error.InputLimit, M.bytes(std.math.maxInt(usize)));
    try std.testing.expectError(error.InputLimit, M.bytes(1024 * 1024));
    const charge = try M.bytes(263);
    // The only limit is `byte_budget`: the largest count that fits is accepted, the next refused.
    const largest = M.byte_budget / @divExact(charge, 263);
    try std.testing.expect(try M.bytes(largest) <= M.byte_budget);
    try std.testing.expectError(error.InputLimit, M.bytes(largest + 1));
    for (0..std.meta.fieldNames(M).len) |failed_field| {
        var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = failed_field });
        try std.testing.expectError(error.OutOfMemory, M.init(failing.allocator(), 263));
        try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
    var counting = std.testing.FailingAllocator.init(a, .{});
    var material = try M.init(counting.allocator(), 263);
    defer material.deinit(counting.allocator());
    try std.testing.expectEqual(charge, counting.allocated_bytes);
    try std.testing.expectEqual(@as(usize, 263), material.spans.len);
    try std.testing.expectEqual(@as(usize, 0), material.spans[262].len);
    try std.testing.expectEqual(@as(?i64, null), material.stack[262]);
    try std.testing.expectEqual(@as(u16, 0), material.sticky_item_counts[262]);
    try std.testing.expectEqual(@as(u8, 0), material.in_flow_child_counts[262]);
    try std.testing.expect(!material.skipped_auto[262]);
    material.blocks[262] = 1999;
    material.placements[262] = 48;
    material.skipped_auto[262] = true;
    try std.testing.expectEqual(@as(u32, 1999), material.blocks[262]);
    try std.testing.expectEqual(@as(i32, 48), material.placements[262]);
    try std.testing.expect(!material.skipped_auto[261]);
}
