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
    mt_on: ?u32 = null,
    mt_req: ?ev.MicrotaskRequest = null,
    cancel_mt_id: ?ev.MicrotaskId = null,
    cancel_mt_on: ?u32 = null,
    cancel_node_on: ?u32 = null,
    cancel_node_id: ?ev.NodeId = null,
    add_listener_on: ?u32 = null,
    add_listener: ?ev.Listener = null,
    remove_listener_on: ?u32 = null,
    remove_listener: ?ev.Listener = null,
    mt_fail_tag: ?u32 = null,
    mt_spawn_on_tag: ?u32 = null,
    mt_spawn_req: ?ev.MicrotaskRequest = null,
    mt_enqueue_on_tag: ?u32 = null,
    mt_enqueue_ev: ?ev.Event = null,
    mt_cancel_id_on_tag: ?u32 = null,
    mt_cancel_id: ?ev.MicrotaskId = null,
    mt_cancel_node_on_tag: ?u32 = null,
    mt_cancel_node: ?ev.NodeId = null,
    last_modality: ?ev.Modality = null,

    fn record(self: *Host, id: u32) void {
        if (self.used < self.log.len) {
            self.log[self.used] = id;
            self.used += 1;
        }
    }

    fn callback(self: *Host, context: ev.Context) !ev.Flow {
        self.record(context.listener.id);
        self.last_modality = context.event.modality;
        if (self.failure == context.listener.id) return error.BadListener;
        return .{
            .prevent_default = self.cancel == context.listener.id,
            .stop_propagation = self.stop == context.listener.id,
            .stop_immediate = self.stop == context.listener.id and self.immediate,
            .enqueue = if (self.enqueue_on == context.listener.id) self.enqueue_event else null,
            .enqueue_microtask = if (self.mt_on == context.listener.id) self.mt_req else null,
            .cancel_microtask = if (self.cancel_mt_on == context.listener.id) self.cancel_mt_id else null,
            .cancel_node_microtasks = if (self.cancel_node_on == context.listener.id) self.cancel_node_id else null,
            .add_listener = if (self.add_listener_on == context.listener.id) self.add_listener else null,
            .remove_listener = if (self.remove_listener_on == context.listener.id) self.remove_listener else null,
        };
    }

    fn onMicrotask(self: *Host, context: ev.MicrotaskContext) !ev.MicrotaskFlow {
        self.record(context.microtask.tag);
        if (self.mt_fail_tag == context.microtask.tag) return error.BadMicrotask;
        return .{
            .enqueue_microtask = if (self.mt_spawn_on_tag == context.microtask.tag) self.mt_spawn_req else null,
            .enqueue_event = if (self.mt_enqueue_on_tag == context.microtask.tag) self.mt_enqueue_ev else null,
            .cancel_microtask = if (self.mt_cancel_id_on_tag == context.microtask.tag) self.mt_cancel_id else null,
            .cancel_node_microtasks = if (self.mt_cancel_node_on_tag == context.microtask.tag) self.mt_cancel_node else null,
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
    for (0..ev.max_microtasks) |i| _ = try state.enqueueMicrotask(.{ .node = 1, .tag = @intCast(i + 1) });
    try t.expectError(error.MicrotaskQueueLimit, state.enqueueMicrotask(.{ .node = 1, .tag = 999 }));
    try t.expectEqual(ev.max_queued, state.queue_count);
    try t.expectEqual(ev.max_listeners, state.listener_count);
    try t.expectEqual(ev.max_microtasks, state.microtask_count);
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

test "microtask checkpoint runs between queued events and honors id, node, and all cancellation" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .click, .id = 10 });
    try state.addListener(.{ .node = 2, .kind = .change, .id = 20 });

    const m1 = try state.enqueueMicrotask(.{ .node = 1, .tag = 101 });
    const m2 = try state.enqueueMicrotask(.{ .node = 2, .tag = 102 });
    const m3 = try state.enqueueMicrotask(.{ .node = 2, .tag = 103 });
    try t.expect(state.cancelMicrotask(m2));
    try t.expect(!state.cancelMicrotask(m2));
    try t.expect(m1 != m3);

    try state.enqueue(.{ .target = 2, .kind = .click });
    try state.enqueue(.{ .target = 2, .kind = .change });

    var host: Host = .{
        .mt_on = 10,
        .mt_req = .{ .node = 2, .tag = 104 },
    };
    const turn = try state.dispatchDrainWithMicrotasks(4, 8, &host, Host.callback, Host.onMicrotask);
    try t.expectEqual(@as(usize, 2), turn.dispatched);
    try t.expectEqual(@as(usize, 2), turn.invoked);
    try t.expectEqual(@as(usize, 3), turn.microtasks_executed);
    try t.expectEqual(@as(usize, 1), turn.microtasks_cancelled);
    try t.expectEqualSlices(u32, &.{ 10, 101, 103, 104, 20 }, host.log[0..host.used]);
    try t.expectEqual(@as(usize, 0), state.microtask_count);

    _ = try state.enqueueMicrotask(.{ .node = 1, .tag = 201 });
    _ = try state.enqueueMicrotask(.{ .node = 2, .tag = 202 });
    _ = try state.enqueueMicrotask(.{ .node = 2, .tag = 203 });
    try t.expectEqual(@as(usize, 2), state.cancelMicrotasksForNode(2));
    try t.expectEqual(@as(usize, 1), state.cancelAllMicrotasks());
    host = .{};
    const drained = try state.drainMicrotasks(8, &host, Host.onMicrotask);
    try t.expectEqual(@as(usize, 0), drained.executed);
    try t.expectEqual(@as(usize, 3), drained.cancelled_skipped);
    state.assertInvariants();
}

test "microtask budget exhaustion and callback error roll back entire turn atomically" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .click, .id = 10, .once = true });
    try state.enqueue(.{ .target = 2, .kind = .click });

    var runaway: Host = .{
        .mt_on = 10,
        .mt_req = .{ .node = 2, .tag = 500 },
        .mt_spawn_on_tag = 500,
        .mt_spawn_req = .{ .node = 2, .tag = 500 },
    };
    try t.expectError(
        error.MicrotaskBudgetExceeded,
        state.dispatchDrainWithMicrotasks(4, 2, &runaway, Host.callback, Host.onMicrotask),
    );
    try t.expectEqual(@as(usize, 1), state.queue_count);
    try t.expectEqual(@as(usize, 1), state.listener_count);
    try t.expectEqual(@as(usize, 0), state.microtask_count);

    var failing: Host = .{
        .mt_on = 10,
        .mt_req = .{ .node = 2, .tag = 600 },
        .mt_fail_tag = 600,
    };
    try t.expectError(
        error.BadMicrotask,
        state.dispatchDrainWithMicrotasks(4, 4, &failing, Host.callback, Host.onMicrotask),
    );
    try t.expectEqual(@as(usize, 1), state.queue_count);
    try t.expectEqual(@as(usize, 1), state.listener_count);
    try t.expectEqual(@as(usize, 0), state.microtask_count);
    state.assertInvariants();
}

test "visible action parity across agent, pointer, and keyboard enforces generation and active state" {
    const modalities = [_]ev.Modality{ .agent, .pointer, .keyboard };
    var baseline: Host = .{};
    var baseline_turn: ev.TurnDrainResult = .{};

    for (modalities, 0..) |modality, idx| {
        var state = try fixture();
        try state.addListener(.{ .node = 1, .kind = .click, .id = 10, .capture = true });
        try state.addListener(.{ .node = 2, .kind = .click, .id = 20 });
        try state.addListener(.{ .node = 1, .kind = .click, .id = 30 });

        try t.expectError(
            error.StaleGeneration,
            state.dispatchVisibleAction(2, .{ .node = 2 }, modality, 4, 4, &baseline, Host.callback, Host.onMicrotask),
        );
        try t.expectError(
            error.InactiveControl,
            state.dispatchVisibleAction(1, .{ .node = 2, .enabled = false }, modality, 4, 4, &baseline, Host.callback, Host.onMicrotask),
        );
        try t.expectError(
            error.InactiveControl,
            state.dispatchVisibleAction(1, .{ .node = 2, .visible = false }, modality, 4, 4, &baseline, Host.callback, Host.onMicrotask),
        );

        var host: Host = .{
            .mt_on = 20,
            .mt_req = .{ .node = 2, .tag = 77 },
        };
        const turn = try state.dispatchVisibleAction(1, .{ .node = 2 }, modality, 4, 4, &host, Host.callback, Host.onMicrotask);
        try t.expectEqual(@as(u32, 2), state.generation);
        try t.expectEqual(@as(?ev.Modality, modality), host.last_modality);
        if (idx == 0) {
            baseline = host;
            baseline_turn = turn;
        } else {
            try t.expectEqual(baseline_turn, turn);
            try t.expectEqualSlices(u32, baseline.log[0..baseline.used], host.log[0..host.used]);
        }
        state.assertInvariants();
    }
}

test "mid-dispatch add_listener and remove_listener persist across commit and honor phase snapshot" {
    var state = try fixture();
    const added: ev.Listener = .{ .node = 2, .kind = .click, .id = 3 };
    const removed: ev.Listener = .{ .node = 2, .kind = .click, .id = 2 };
    try state.addListener(.{ .node = 2, .kind = .click, .id = 1 });
    try state.addListener(removed);

    var host: Host = .{
        .add_listener_on = 1,
        .add_listener = added,
        .remove_listener_on = 1,
        .remove_listener = removed,
    };
    const first = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expectEqual(@as(usize, 1), first.invoked);
    try t.expectEqualSlices(u32, &.{1}, host.log[0..host.used]);
    try t.expectEqual(@as(usize, 2), state.listener_count);

    host = .{};
    const second = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expectEqual(@as(usize, 2), second.invoked);
    try t.expectEqualSlices(u32, &.{ 1, 3 }, host.log[0..host.used]);
    state.assertInvariants();
}

test "mid-dispatch add_listener for a later phase fires in that phase and persists" {
    var state = try fixture();
    try state.addListener(.{ .node = 1, .kind = .click, .id = 10, .capture = true });
    var host: Host = .{
        .add_listener_on = 10,
        .add_listener = .{ .node = 1, .kind = .click, .id = 30 },
    };
    const res = try state.dispatch(.{ .target = 2, .kind = .click }, &host, Host.callback);
    try t.expectEqual(@as(usize, 2), res.invoked);
    try t.expectEqualSlices(u32, &.{ 10, 30 }, host.log[0..host.used]);
    try t.expectEqual(@as(usize, 2), state.listener_count);
    state.assertInvariants();
}

test "failed visible action after callback side effects bumps generation and blocks replay" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .click, .id = 1, .once = true });
    var host: Host = .{
        .enqueue_on = 1,
        .enqueue_event = .{ .target = 2, .kind = .click },
    };
    try t.expectError(
        error.DispatchBudgetExceeded,
        state.dispatchVisibleAction(1, .{ .node = 2 }, .agent, 1, 4, &host, Host.callback, Host.onMicrotask),
    );
    try t.expectEqual(@as(usize, 1), host.used);
    try t.expectEqual(@as(u32, 2), state.generation);
    try t.expectEqual(@as(usize, 0), state.queue_count);
    try t.expectEqual(@as(usize, 1), state.listener_count);

    try t.expectError(
        error.StaleGeneration,
        state.dispatchVisibleAction(1, .{ .node = 2 }, .agent, 1, 4, &host, Host.callback, Host.onMicrotask),
    );
    try t.expectEqual(@as(usize, 1), host.used);
    state.assertInvariants();
}

test "failed visible action on microtask budget exhaustion bumps generation and blocks replay" {
    var state = try fixture();
    try state.addListener(.{ .node = 2, .kind = .click, .id = 10, .once = true });
    var host: Host = .{
        .mt_on = 10,
        .mt_req = .{ .node = 2, .tag = 500 },
        .mt_spawn_on_tag = 500,
        .mt_spawn_req = .{ .node = 2, .tag = 500 },
    };
    try t.expectError(
        error.MicrotaskBudgetExceeded,
        state.dispatchVisibleAction(1, .{ .node = 2 }, .pointer, 4, 2, &host, Host.callback, Host.onMicrotask),
    );
    try t.expectEqual(@as(u32, 2), state.generation);
    const invoked_before_replay = host.used;
    try t.expect(invoked_before_replay > 0);
    try t.expectError(
        error.StaleGeneration,
        state.dispatchVisibleAction(1, .{ .node = 2 }, .pointer, 4, 2, &host, Host.callback, Host.onMicrotask),
    );
    try t.expectEqual(invoked_before_replay, host.used);
    state.assertInvariants();
}

test "callback microtask cancellation is scoped to owner node" {
    var state = try fixture();
    try state.addListener(.{ .node = 1, .kind = .click, .id = 10, .capture = true });
    try state.addListener(.{ .node = 2, .kind = .click, .id = 20 });

    const m_node1 = try state.enqueueMicrotask(.{ .node = 1, .tag = 101 });
    const m_node2 = try state.enqueueMicrotask(.{ .node = 2, .tag = 202 });
    try state.enqueue(.{ .target = 2, .kind = .click });

    var host: Host = .{
        .cancel_mt_on = 10,
        .cancel_mt_id = m_node2,
        .cancel_node_on = 20,
        .cancel_node_id = 1,
    };
    const turn = try state.dispatchDrainWithMicrotasks(4, 8, &host, Host.callback, Host.onMicrotask);
    try t.expectEqual(@as(usize, 2), turn.microtasks_executed);
    try t.expectEqual(@as(usize, 0), turn.microtasks_cancelled);
    try t.expectEqualSlices(u32, &.{ 10, 20, 101, 202 }, host.log[0..host.used]);
    try t.expect(m_node1 != m_node2);

    _ = try state.enqueueMicrotask(.{ .node = 1, .tag = 301 });
    const m_other = try state.enqueueMicrotask(.{ .node = 2, .tag = 302 });
    const m_same = try state.enqueueMicrotask(.{ .node = 1, .tag = 303 });
    var mt_host: Host = .{
        .mt_cancel_id_on_tag = 301,
        .mt_cancel_id = m_other,
    };
    const cross = try state.drainMicrotasks(8, &mt_host, Host.onMicrotask);
    try t.expectEqual(@as(usize, 3), cross.executed);
    try t.expectEqual(@as(usize, 0), cross.cancelled_skipped);

    _ = try state.enqueueMicrotask(.{ .node = 1, .tag = 401 });
    const m_owned = try state.enqueueMicrotask(.{ .node = 1, .tag = 402 });
    mt_host = .{
        .mt_cancel_id_on_tag = 401,
        .mt_cancel_id = m_owned,
    };
    const owned = try state.drainMicrotasks(8, &mt_host, Host.onMicrotask);
    try t.expectEqual(@as(usize, 1), owned.executed);
    try t.expectEqual(@as(usize, 1), owned.cancelled_skipped);
    try t.expect(m_same != 0);
    state.assertInvariants();
}

test "next_microtask_id wraps cleanly past maxInt without permanent exhaustion" {
    var state = try fixture();
    state.next_microtask_id = std.math.maxInt(ev.MicrotaskId);
    const id_max = try state.enqueueMicrotask(.{ .node = 1, .tag = 1 });
    const id_one = try state.enqueueMicrotask(.{ .node = 1, .tag = 2 });
    try t.expectEqual(std.math.maxInt(ev.MicrotaskId), id_max);
    try t.expectEqual(@as(ev.MicrotaskId, 1), id_one);
    state.assertInvariants();

    state.next_microtask_id = 1;
    const id_two = try state.enqueueMicrotask(.{ .node = 1, .tag = 3 });
    try t.expectEqual(@as(ev.MicrotaskId, 2), id_two);
    state.assertInvariants();
}

test "seeded adversarial sequence preserves state invariants across mutations, microtasks, and rollbacks" {
    var prng = std.Random.DefaultPrng.init(0x5eed_2026_1216);
    const rand = prng.random();
    var state: ev.State = .{};
    try state.addNode(1, null);
    var next_node: ev.NodeId = 2;
    var next_listener: ev.ListenerId = 1;
    for (0..300) |_| {
        const op = rand.uintLessThan(u8, 9);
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
                const target_idx = rand.uintLessThan(usize, state.node_count);
                _ = state.enqueueMicrotask(.{
                    .node = state.nodes[target_idx].id,
                    .tag = rand.uintLessThan(u32, 16) + 1,
                }) catch {};
            },
            5 => {
                if (state.microtask_count > 0) {
                    const idx = rand.uintLessThan(usize, state.microtask_count);
                    _ = state.cancelMicrotask(state.microtasks[idx].id);
                }
            },
            6 => {
                const target_idx = rand.uintLessThan(usize, state.node_count);
                _ = state.cancelMicrotasksForNode(state.nodes[target_idx].id);
            },
            7 => {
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
                    .mt_fail_tag = if (rand.uintLessThan(u8, 4) == 0) rand.uintLessThan(u32, 16) + 1 else null,
                };
                _ = state.dispatchDrainWithMicrotasks(4, 8, &host, Host.callback, Host.onMicrotask) catch {};
            },
        }
        state.assertInvariants();
    }
}
