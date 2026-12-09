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

    fn callback(self: *Host, context: ev.Context) !ev.Flow {
        self.log[self.used] = context.listener.id;
        self.used += 1;
        if (self.failure == context.listener.id) return error.BadListener;
        return .{
            .prevent_default = self.cancel == context.listener.id,
            .stop_propagation = self.stop == context.listener.id,
            .stop_immediate = self.stop == context.listener.id and self.immediate,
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
