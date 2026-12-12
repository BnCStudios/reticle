//! Transaction-private measurement handoff. Selecting a source may enqueue
//! once; the expensive producer runs only after the collector returns.
const std = @import("std");
const mismatch = error.UnprovedArchivedSectionResume;

pub const Ticket = struct {
    revision: u32,
    source: usize,
    plan_count: usize,
};

pub fn Work(comptime Payload: type) type {
    // This is a single lazy reusable arena slot, not per-node state.
    comptime {
        if (@sizeOf(Payload) > 256 * 1024) @compileError("archive handoff payload exceeds its one-slot budget");
    }
    return struct {
        const Self = @This();
        const Pending = struct { ticket: Ticket, value: *Payload };

        revision: u32 = 0,
        pending: ?Ticket = null,
        storage: ?*Payload = null,

        pub fn begin(self: *Self, a: std.mem.Allocator, source: usize, plan_count: usize) !*Payload {
            if (self.pending != null) return mismatch;
            const revision = std.math.add(u32, self.revision, 1) catch return mismatch;
            const slot = self.storage orelse try a.create(Payload);
            self.storage = slot;
            self.revision = revision;
            self.pending = .{ .revision = revision, .source = source, .plan_count = plan_count };
            return slot;
        }

        pub fn ready(self: *Self, cursor_next: usize, plan_count: usize, source_limit: usize) !?Pending {
            const ticket = self.pending orelse return null;
            const slot = self.storage orelse return mismatch;
            if (ticket.revision == 0 or ticket.revision != self.revision or ticket.source >= source_limit or
                cursor_next != ticket.source + 1 or plan_count != ticket.plan_count)
                return mismatch;
            return .{ .ticket = ticket, .value = slot };
        }

        pub fn finish(self: *Self, completed: Ticket) !void {
            const ticket = self.pending orelse return mismatch;
            if (ticket.revision != self.revision or !std.meta.eql(ticket, completed)) return mismatch;
            self.pending = null;
        }
    };
}

test "archive render handoff binds cursor source slot and version before reusing storage" {
    const a = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    var stage: Work(u32) = .{};
    var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, stage.begin(failing.allocator(), 2, 5));
    try std.testing.expect(stage.storage == null and stage.pending == null and stage.revision == 0);
    const slot = try stage.begin(arena.allocator(), 2, 5);
    slot.* = 23;
    try std.testing.expectError(mismatch, stage.begin(arena.allocator(), 3, 6));
    try std.testing.expectError(mismatch, stage.ready(4, 5, 10));
    try std.testing.expectError(mismatch, stage.ready(3, 6, 10));
    try std.testing.expectError(mismatch, stage.ready(3, 5, 2));
    const first = (try stage.ready(3, 5, 10)).?;
    try std.testing.expectEqual(@as(u32, 23), first.value.*);
    try stage.finish(first.ticket);
    try std.testing.expect((try stage.ready(3, 5, 10)) == null);
    const reused = try stage.begin(failing.allocator(), 7, 6);
    try std.testing.expect(slot == reused);
    reused.* = 31;
    try std.testing.expectError(mismatch, stage.finish(first.ticket));
    const second = (try stage.ready(8, 6, 10)).?;
    try std.testing.expectEqual(@as(u32, 31), second.value.*);
    try stage.finish(second.ticket);
}
