const std = @import("std");
const ev = @import("events.zig");

const Mode = enum { journey, quiet, rollback, microtask, parity };

const TraceEntry = struct {
    listener: ev.ListenerId,
    target: ev.NodeId,
    current_target: ev.NodeId,
    phase: ev.Phase,
    pre_canceled: bool,
};

const TurnEntry = struct {
    kind: enum { event, microtask },
    id: u32,
    node: ev.NodeId,
};

const Host = struct {
    entries: [ev.max_listeners * 2]TraceEntry = undefined,
    count: usize = 0,
    fail: bool = false,

    fn callback(self: *Host, context: ev.Context) !ev.Flow {
        if (self.count == self.entries.len) return error.TraceLimit;
        self.entries[self.count] = .{
            .listener = context.listener.id,
            .target = context.event.target,
            .current_target = context.current_target,
            .phase = context.phase,
            .pre_canceled = context.default_prevented,
        };
        self.count += 1;
        if (self.fail and context.listener.id == 30) return error.FixtureFailure;
        return .{ .prevent_default = context.listener.id == 30 or context.listener.id == 10 };
    }
};

const TurnHost = struct {
    entries: [64]TurnEntry = undefined,
    count: usize = 0,

    fn push(self: *TurnHost, entry: TurnEntry) !void {
        if (self.count == self.entries.len) return error.TraceLimit;
        self.entries[self.count] = entry;
        self.count += 1;
    }

    fn onEvent(self: *TurnHost, context: ev.Context) !ev.Flow {
        try self.push(.{ .kind = .event, .id = context.listener.id, .node = context.current_target });
        return switch (context.listener.id) {
            10 => .{ .enqueue_microtask = .{ .node = 2, .tag = 101 } },
            30 => .{ .enqueue_microtask = .{ .node = 3, .tag = 202 } },
            21 => .{ .cancel_node_microtasks = 2 },
            else => .{},
        };
    }

    fn onMicrotask(self: *TurnHost, context: ev.MicrotaskContext) !ev.MicrotaskFlow {
        try self.push(.{ .kind = .microtask, .id = context.microtask.tag, .node = context.microtask.node });
        if (context.microtask.tag == 202) {
            return .{ .enqueue_event = .{ .kind = .change, .target = 3, .bubbles = true } };
        }
        return .{};
    }
};

fn fixture() !ev.State {
    var s: ev.State = .{};
    try s.addNode(1, null);
    try s.addNode(2, 1);
    try s.addNode(3, 2);
    try s.addListener(.{ .node = 1, .kind = .click, .id = 10, .capture = true, .passive = true });
    try s.addListener(.{ .node = 2, .kind = .click, .id = 20, .capture = true });
    try s.addListener(.{ .node = 3, .kind = .click, .id = 30, .once = true });
    try s.addListener(.{ .node = 3, .kind = .click, .id = 31, .capture = true });
    try s.addListener(.{ .node = 3, .kind = .click, .id = 32 });
    try s.addListener(.{ .node = 2, .kind = .click, .id = 21 });
    try s.addListener(.{ .node = 1, .kind = .click, .id = 11 });
    try s.addListener(.{ .node = 3, .kind = .input, .id = 40 });
    return s;
}

fn turnFixture() !ev.State {
    var s: ev.State = .{};
    try s.addNode(1, null);
    try s.addNode(2, 1);
    try s.addNode(3, 2);
    try s.addListener(.{ .node = 1, .kind = .click, .id = 10, .capture = true });
    try s.addListener(.{ .node = 3, .kind = .click, .id = 30 });
    try s.addListener(.{ .node = 2, .kind = .click, .id = 21 });
    try s.addListener(.{ .node = 3, .kind = .change, .id = 40 });
    try s.addListener(.{ .node = 1, .kind = .change, .id = 41 });
    return s;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.Usage;
    const mode = std.meta.stringToEnum(Mode, args[1]) orelse return error.Usage;
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buf);

    if (mode == .microtask or mode == .parity) {
        if (mode == .microtask) {
            var state = try turnFixture();
            var host: TurnHost = .{};
            const summary = try state.dispatchVisibleAction(
                1,
                .{ .node = 3, .enabled = true, .visible = true },
                .agent,
                8,
                8,
                &host,
                TurnHost.onEvent,
                TurnHost.onMicrotask,
            );
            try std.json.Stringify.value(.{
                .generation = state.generation,
                .summary = summary,
                .queue_remaining = state.queue_count,
                .microtasks_remaining = state.microtask_count,
                .trace = host.entries[0..host.count],
            }, .{}, &out.interface);
        } else {
            const modalities = [_]ev.Modality{ .agent, .pointer, .keyboard };
            var first_host: TurnHost = .{};
            var first_summary: ev.TurnDrainResult = .{};
            var first_gen: u32 = 0;
            for (modalities, 0..) |modality, i| {
                var state = try turnFixture();
                var host: TurnHost = .{};
                const summary = try state.dispatchVisibleAction(
                    1,
                    .{ .node = 3, .enabled = true, .visible = true },
                    modality,
                    8,
                    8,
                    &host,
                    TurnHost.onEvent,
                    TurnHost.onMicrotask,
                );
                if (i == 0) {
                    first_host = host;
                    first_summary = summary;
                    first_gen = state.generation;
                } else {
                    if (state.generation != first_gen) return error.ParityMismatch;
                    if (!std.meta.eql(summary, first_summary)) return error.ParityMismatch;
                    if (host.count != first_host.count) return error.ParityMismatch;
                    for (host.entries[0..host.count], first_host.entries[0..first_host.count]) |a, b| {
                        if (!std.meta.eql(a, b)) return error.ParityMismatch;
                    }
                }
            }
            try std.json.Stringify.value(.{
                .parity = true,
                .generation = first_gen,
                .summary = first_summary,
                .trace = first_host.entries[0..first_host.count],
            }, .{}, &out.interface);
        }
        try out.interface.writeByte('\n');
        try out.interface.flush();
        return;
    }

    var state = try fixture();
    var host: Host = .{};
    try state.enqueue(.{ .target = 3, .kind = .click, .bubbles = mode != .quiet, .cancelable = mode != .quiet });
    try state.enqueue(.{ .target = 3, .kind = .click });
    var rolled_back = false;
    if (mode == .rollback) {
        var staged = host;
        staged.fail = true;
        const failed = state.dispatchNext(&staged, Host.callback);
        if (failed) |_| {
            return error.ExpectedRejection;
        } else |err| {
            if (err != error.FixtureFailure) return err;
            rolled_back = state.queue_count == 2 and state.listener_count == 8;
            if (!rolled_back) return error.FixtureStateChanged;
        }
    }
    var staged = host;
    const first = (try state.dispatchNext(&staged, Host.callback)) orelse return error.MissingEvent;
    host = staged;
    staged = host;
    const second = (try state.dispatchNext(&staged, Host.callback)) orelse return error.MissingEvent;
    host = staged;
    try std.json.Stringify.value(.{
        .first = first,
        .second = second,
        .rolled_back = rolled_back,
        .queue_remaining = state.queue_count,
        .trace = host.entries[0..host.count],
    }, .{}, &out.interface);
    try out.interface.writeByte('\n');
    try out.interface.flush();
}

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buf: [256]u8 = undefined;
        var out = std.Io.File.stderr().writer(init.io, &buf);
        out.interface.print("zig-browser-events: {s}\n", .{@errorName(err)}) catch {};
        out.interface.flush() catch {};
        return 1;
    };
    return 0;
}
