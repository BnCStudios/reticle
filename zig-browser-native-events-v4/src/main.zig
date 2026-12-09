const std = @import("std");
const ev = @import("events.zig");

const Mode = enum { journey, quiet, rollback };
const TraceEntry = struct {
    listener: ev.ListenerId,
    target: ev.NodeId,
    current_target: ev.NodeId,
    phase: ev.Phase,
    pre_canceled: bool,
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

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.Usage;
    const mode = std.meta.stringToEnum(Mode, args[1]) orelse return error.Usage;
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
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buf);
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
