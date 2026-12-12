const std = @import("std");
const document_owner_lease = @import("document_owner_lease.zig");

/// Logical source/owner lifetime only. No visibility, action, or output
/// capability is conveyed by a complete collection. Counts refer to the
/// actual collector's source preorder, not a guessed render set.
pub fn Storage(comptime Plan: type, comptime State: type) type {
    return struct {
        slots: []Plan,
        source_states: []State,

        const Self = @This();

        pub const Budget = struct { plan_bytes: usize, state_bytes: usize, total_bytes: usize };

        pub fn reserve(a: std.mem.Allocator, owner_capacity: usize, source_count: usize, budget: Budget) !Self {
            const plan_bytes = std.math.mul(usize, owner_capacity, @sizeOf(Plan)) catch return error.InputLimit;
            const state_bytes = std.math.mul(usize, source_count, @sizeOf(State)) catch return error.InputLimit;
            const charge = std.math.add(usize, plan_bytes, state_bytes) catch return error.InputLimit;
            if (plan_bytes > budget.plan_bytes or state_bytes > budget.state_bytes or charge > budget.total_bytes)
                return error.InputLimit;
            const slots = try a.alloc(Plan, owner_capacity);
            errdefer a.free(slots);
            return .{ .slots = slots, .source_states = try a.alloc(State, source_count) };
        }

        pub fn deinit(self: *Self, a: std.mem.Allocator) void {
            a.free(self.source_states);
            a.free(self.slots);
            self.* = undefined;
        }

        pub const Completed = struct {
            plans: []const Plan,
            states: []const State,
        };

        pub const Expanded = struct {
            source: Completed,
            lease: document_owner_lease.Lease,
        };

        /// Only an achieved collector termination can birth a count-sized
        /// lease. This is opt-in; the old borrow and its ABI stay untouched.
        /// Layout, final paper geometry and paint are deliberately not
        /// authorized by this returned pair.
        pub fn completeExpanded(self: *const Self, visited: usize, owners: usize, page: *document_owner_lease.Account, generation: u64, comptime identify: anytype) !Expanded {
            const tape = try self.complete(visited, owners);
            const lease = try document_owner_lease.Lease.acquire(page, generation, .{ .owners = tape.plans.len, .sources = tape.states.len }, tape.plans, identify);
            return .{ .source = tape, .lease = lease };
        }

        /// Called only from the owning collector's actual terminal return.
        /// A yielded prefix or failed specialized continuation cannot be fed
        /// into finish or reported as a document-wide count.
        pub fn complete(self: *const Self, visited: usize, owners: usize) !Completed {
            if (visited != self.source_states.len or owners > self.slots.len)
                return error.IncompleteRenderOwnerTape;
            return .{ .plans = self.slots[0..owners], .states = self.source_states };
        }
    };
}

test "collector storage charges both buffers and never hands back a partial source collection" {
    const a = std.testing.allocator;
    const Own = Storage(u32, u64);
    const budgets: Own.Budget = .{ .plan_bytes = 12, .state_bytes = 32, .total_bytes = 44 };
    try std.testing.expectError(error.InputLimit, Own.reserve(a, 3, 4, .{ .plan_bytes = 12, .state_bytes = 32, .total_bytes = 43 }));
    var limited = std.testing.FailingAllocator.init(a, .{ .fail_index = 1 });
    try std.testing.expectError(error.OutOfMemory, Own.reserve(limited.allocator(), 3, 4, budgets));
    try std.testing.expectEqual(limited.allocated_bytes, limited.freed_bytes);
    var roster = try Own.reserve(a, 3, 4, budgets);
    defer roster.deinit(a);
    @memcpy(roster.slots, &[_]u32{ 4, 8, 10 });
    @memset(roster.source_states, 2);
    try std.testing.expectError(error.IncompleteRenderOwnerTape, roster.complete(3, 3));
    try std.testing.expectError(error.IncompleteRenderOwnerTape, roster.complete(4, 4));
    const proof = try roster.complete(4, 2);
    try std.testing.expectEqualSlices(u32, &.{ 4, 8 }, proof.plans);
    try std.testing.expectEqual(@as(usize, 4), proof.states.len);
    try std.testing.expect(proof.plans.ptr == roster.slots.ptr and proof.states.ptr == roster.source_states.ptr);
}

fn testOwnerIdentity(raw: *const u32) !document_owner_lease.Identity {
    return .{ .source = raw.*, .geometry = raw.*, .role = .authored };
}

test "only the same complete collector can hand over an expanded owner lease" {
    const a = std.testing.allocator;
    const Own = Storage(u32, u8);
    const n = 262;
    var roster = try Own.reserve(a, n, n, .{ .plan_bytes = n * @sizeOf(u32), .state_bytes = n, .total_bytes = n * 5 });
    defer roster.deinit(a);
    for (roster.slots, 0..) |*id, i| id.* = @intCast(i + 1);
    @memset(roster.source_states, 0);
    const request = try document_owner_lease.requirements(n);
    var page: document_owner_lease.Account = .{ .backing = a, .byte_limit = request.bytes, .work_limit = request.work };
    try std.testing.expectError(error.IncompleteRenderOwnerTape, roster.completeExpanded(n - 1, n, &page, 5, testOwnerIdentity));
    try std.testing.expectError(error.IncompleteRenderOwnerTape, roster.completeExpanded(n, n + 1, &page, 5, testOwnerIdentity));
    try std.testing.expectEqual(@as(usize, 0), page.high_bytes);
    var complete_tape = try roster.completeExpanded(n, n, &page, 5, testOwnerIdentity);
    defer complete_tape.lease.deinit();
    try std.testing.expect(complete_tape.source.plans.ptr == roster.slots.ptr and complete_tape.source.states.ptr == roster.source_states.ptr);
    try std.testing.expectEqual(@as(usize, n), complete_tape.lease.view().keys.len);
    try std.testing.expectEqual(@as(usize, n - 1), (try complete_tape.lease.view().forGeometry(n)).slot);
}
