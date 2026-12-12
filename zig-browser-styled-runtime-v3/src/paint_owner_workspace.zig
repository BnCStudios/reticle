const std = @import("std");

/// Actual native frame traversal indices and eventual active-action output.
/// Logical geometry remains intact. A painter uses the same slot keys for
/// both slices and rejects all capacity failure before opening the writer.
pub fn Workspace(comptime Action: type) type {
    return struct {
        indices: []usize,
        actions: []Action,

        const Self = @This();

        pub fn init(a: std.mem.Allocator, logical: usize, owner_limit: usize, byte_limit: usize) !Self {
            const bytes = std.math.mul(usize, logical, @sizeOf(usize) + @sizeOf(Action)) catch return error.PresentationOwnerCapacity;
            if (logical > owner_limit or bytes > byte_limit) return error.PresentationOwnerCapacity;
            const indices = try a.alloc(usize, logical);
            errdefer a.free(indices);
            return .{ .indices = indices, .actions = try a.alloc(Action, logical) };
        }

        pub fn deinit(self: *Self, a: std.mem.Allocator) void {
            a.free(self.actions);
            a.free(self.indices);
            self.* = undefined;
        }
    };
}

test "paint workspace charges the complete original count and rolls back late allocation failure" {
    const a = std.testing.allocator;
    const Work = Workspace(u64);
    const count = 263;
    const bytes = count * (@sizeOf(usize) + @sizeOf(u64));
    try std.testing.expectError(error.PresentationOwnerCapacity, Work.init(a, count, count - 1, bytes));
    try std.testing.expectError(error.PresentationOwnerCapacity, Work.init(a, count, count, bytes - 1));
    var failure = std.testing.FailingAllocator.init(a, .{ .fail_index = 1 });
    try std.testing.expectError(error.OutOfMemory, Work.init(failure.allocator(), count, count, bytes));
    try std.testing.expectEqual(failure.allocated_bytes, failure.freed_bytes);
    var work = try Work.init(a, count, count, bytes);
    defer work.deinit(a);
    try std.testing.expectEqual(@as(usize, count), work.indices.len);
    try std.testing.expectEqual(@as(usize, count), work.actions.len);
}
