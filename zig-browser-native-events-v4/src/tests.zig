const std = @import("std");
const ev = @import("events.zig");
const t = std.testing;
const Host = struct {
    log: [ev.max_listeners]u32 = undefined,
    used: usize = 0,
    stop: ?u32 = null,
    immediate: bool = false,
    cancel: ?u32 = null,
    failure: ?u32 = null,
    enqueue_on: ?u32 = null,
    enqueue_event: ?ev.Event = null,

    fn callback(self: *Host, context: ev.Context) !ev.Flow {
        if (self.used < self.log.len) {
            self.log[self.used] = context.listener.id;
            self.used += 1;
        }
        if (self.failure == context.listener.id) return error.BadListener;
        return .{
            .prevent_default = self.cancel == context.listener.id,
            .stop_propagation = self.stop == context.listener.id,
            .stop_immediate = self.stop == context.listener.id and self.immediate,
            .enqueue = if (self.enqueue_on == context.listener.id) self.enqueue_event else null,
        };
    }
};

fn fixture() !ev.State {
    var s: ev.State = .{};
    try s.addNode(1, null);
    try s.addNode(2, 1);
    return s;
}

test "ordinary stop finishes current listener group but no subsequent targets" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .click, .id = 1 });
    try state.addListener(.{ .node = 2, .kind = .click, .id = 2 });
    try state.addListener(.{ .node = 1, .kind = .click, .id = 3 });
    var host: Host = .{ .stop = 1 };
    const result = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expect(result.propagation_stopped);
    try t.expectEqualSlices(u32, &.{ 1, 2 }, host.log[0..host.used]);
    host = .{ .stop = 1, .immediate = true };
    _ = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expectEqualSlices(u32, &.{1}, host.log[0..host.used]);
}

test "identity excludes option flags; removing and readding moves registration last" {
    var state = try fixture();
    const a: ev.Listener = .{ .node = 2, .kind = .click, .id = 1 };
    try state.addListener(a);
    try state.addListener(.{ .node = 2, .kind = .click, .id = 1, .once = true });
    try state.addListener(.{ .node = 2, .kind = .click, .id = 2 });
    try t.expectEqual(2, state.listener_count);
    var host: Host = .{};
    _ = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expectEqual(2, state.listener_count);
    try t.expect(state.removeListener(a));
    try t.expect(!state.removeListener(a));
    try state.addListener(a);
    host.used = 0;
    _ = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expectEqualSlices(u32, &.{ 2, 1 }, host.log[0..host.used]);
}

test "depth and capacity reject without adding entries" {
    var state: ev.State = .{};
    try t.expectError(error.UnknownParent, state.addNode(1, 8));
    for (1..ev.max_depth + 1) |i| try state.addNode(@intCast(i), if (i == 1) null else @intCast(i - 1));
    try t.expectError(error.DepthLimit, state.addNode(40, ev.max_depth));
    try t.expectEqual(ev.max_depth, state.node_count);
    for (0..ev.max_listeners) |i| try state.addListener(.{ .node = 1, .kind = .click, .id = @intCast(i + 1) });
    try t.expectError(error.ListenerLimit, state.addListener(.{ .node = 1, .kind = .click, .id = 500 }));
    for (0..ev.max_queued) |_| try state.enqueue(.{ .target = 1, .kind = .input });
    try t.expectError(error.QueueLimit, state.enqueue(.{ .target = 1, .kind = .input }));
    try t.expectEqual(ev.max_queued, state.queue_count);
    try t.expectEqual(ev.max_listeners, state.listener_count);
    state.assertInvariants();
}

test "actual queued kind selects listener in FIFO; callback errors roll back removals and queue" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .input, .id = 21, .once = true });
    try state.addListener(.{ .node = 2, .kind = .click, .id = 11 });
    try state.enqueue(.{ .target = 2, .kind = .input });
    try state.enqueue(.{ .target = 2, .kind = .click });
    var host: Host = .{ .failure = 21 };
    try t.expectError(error.BadListener, state.dispatchNext(&host, Host.callback));
    try t.expectEqual(2, state.queue_count);
    try t.expectEqual(2, state.listener_count);
    host = .{};
    _ = try state.dispatchNext(&host, Host.callback);
    _ = try state.dispatchNext(&host, Host.callback);
    try t.expectEqualSlices(u32, &.{ 21, 11 }, host.log[0..host.used]);
    try t.expectEqual(1, state.listener_count);
    try t.expectEqual(null, try state.dispatchNext(&host, Host.callback));
}

test "dispatchDrain orders follow-up events FIFO and isolates propagation and cancellation" {
    var state = try fixture();
    try state.addNode(3, 1);
    try state.addListener(.{ .node = 1, .kind = .click, .id = 10, .capture = true });
    try state.addListener(.{ .node = 2, .kind = .click, .id = 20 });
    try state.addListener(.{ .node = 1, .kind = .click, .id = 30 });
    try state.addListener(.{ .node = 3, .kind = .click, .id = 40 });
    try state.enqueue(.{ .target = 2, .kind = .click });
    var host: Host = .{
        .stop = 20,
        .cancel = 20,
        .enqueue_on = 20,
        .enqueue_event = .{ .target = 3, .kind = .click },
    };
    const drain = try state.dispatchDrain(4, &host, Host.callback);
    try t.expectEqual(@as(usize, 2), drain.dispatched);
    try t.expectEqual(@as(usize, 5), drain.invoked);
    try t.expect(drain.first_default_prevented);
    try t.expect(drain.any_default_prevented);
    try t.expect(drain.any_propagation_stopped);
    try t.expectEqualSlices(u32, &.{ 10, 20, 10, 40, 30 }, host.log[0..host.used]);
    try t.expectEqual(@as(usize, 0), state.queue_count);
    state.assertInvariants();
}

test "dispatchDrain budget exhaustion and mid-drain error roll back atomically" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .click, .id = 1, .once = true });
    try state.enqueue(.{ .target = 2, .kind = .click });
    var self_loop: Host = .{
        .enqueue_on = 1,
        .enqueue_event = .{ .target = 2, .kind = .click },
    };
    try t.expectError(error.DispatchBudgetExceeded, state.dispatchDrain(1, &self_loop, Host.callback));
    try t.expectEqual(@as(usize, 1), state.queue_count);
    try t.expectEqual(@as(usize, 1), state.listener_count);

    try state.addListener(.{ .node = 1, .kind = .input, .id = 2 });
    try state.enqueue(.{ .target = 1, .kind = .input });
    var fail_second: Host = .{ .failure = 2 };
    try t.expectError(error.BadListener, state.dispatchDrain(4, &fail_second, Host.callback));
    try t.expectEqual(@as(usize, 2), state.queue_count);
    try t.expectEqual(@as(usize, 2), state.listener_count);
    state.assertInvariants();
}

test "seeded adversarial sequence preserves state invariants across mutations and rollbacks" {
    var prng = std.Random.DefaultPrng.init(0x5eed_2026_1216);
    const rand = prng.random();
    var state: ev.State = .{};
    try state.addNode(1, null);
    var next_node: ev.NodeId = 2;
    var next_listener: ev.ListenerId = 1;
    for (0..250) |_| {
        const op = rand.uintLessThan(u8, 6);
        switch (op) {
            0 => {
                const parent_idx = rand.uintLessThan(usize, state.node_count);
                const parent_id = state.nodes[parent_idx].id;
                if (state.addNode(next_node, parent_id)) |_| {
                    next_node += 1;
                } else |_| {}
            },
            1 => {
                const target_idx = rand.uintLessThan(usize, state.node_count);
                const item: ev.Listener = .{
                    .node = state.nodes[target_idx].id,
                    .kind = @fromBackingInt(@intCast(rand.uintLessThan(u8, 8))),
                    .id = next_listener,
                    .capture = rand.boolean(),
                    .once = rand.boolean(),
                    .passive = rand.boolean(),
                };
                if (state.addListener(item)) |_| {
                    next_listener += 1;
                } else |_| {}
            },
            2 => {
                if (state.listener_count > 0) {
                    const idx = rand.uintLessThan(usize, state.listener_count);
                    _ = state.removeListener(state.listeners[idx]);
                }
            },
            3 => {
                const target_idx = rand.uintLessThan(usize, state.node_count);
                _ = state.enqueue(.{
                    .target = state.nodes[target_idx].id,
                    .kind = @fromBackingInt(@intCast(rand.uintLessThan(u8, 8))),
                    .cancelable = rand.boolean(),
                    .bubbles = rand.boolean(),
                }) catch {};
            },
            4 => {
                var host: Host = .{
                    .stop = if (rand.boolean() and next_listener > 1) rand.intRangeLessThan(u32, 1, next_listener) else null,
                    .immediate = rand.boolean(),
                    .cancel = if (rand.boolean() and next_listener > 1) rand.intRangeLessThan(u32, 1, next_listener) else null,
                    .failure = if (rand.uintLessThan(u8, 5) == 0 and next_listener > 1) rand.intRangeLessThan(u32, 1, next_listener) else null,
                };
                _ = state.dispatchNext(&host, Host.callback) catch {};
            },
            else => {
                var host: Host = .{
                    .failure = if (rand.uintLessThan(u8, 4) == 0 and next_listener > 1) rand.intRangeLessThan(u32, 1, next_listener) else null,
                };
                _ = state.dispatchDrain(4, &host, Host.callback) catch {};
            },
        }
        state.assertInvariants();
    }
}
