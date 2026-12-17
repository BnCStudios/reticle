const ev = @import("events.zig");

var state: ev.State = .{};

const FreestandingHost = struct {
    invoked: u32 = 0,
    microtasks: u32 = 0,

    fn onEvent(self: *FreestandingHost, context: ev.Context) !ev.Flow {
        self.invoked += 1;
        return .{
            .enqueue_microtask = if (context.listener.id == 1) .{ .node = context.event.target, .tag = 7 } else null,
        };
    }

    fn onMicrotask(self: *FreestandingHost, context: ev.MicrotaskContext) !ev.MicrotaskFlow {
        _ = context;
        self.microtasks += 1;
        return .{};
    }
};

pub export fn browser_events_init() u32 {
    state = .{};
    state.addNode(1, null) catch return 1;
    state.addNode(2, 1) catch return 2;
    state.addListener(.{ .node = 2, .kind = .click, .id = 1 }) catch return 3;
    return 0;
}

pub export fn browser_events_dispatch_click() u32 {
    var host: FreestandingHost = .{};
    const control: ev.VisibleControl = .{ .node = 2, .enabled = true, .visible = true };
    const result = state.dispatchVisibleAction(
        state.generation,
        control,
        .agent,
        4,
        4,
        &host,
        FreestandingHost.onEvent,
        FreestandingHost.onMicrotask,
    ) catch return 0;
    return @intCast(result.invoked + result.microtasks_executed);
}
