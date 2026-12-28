const std = @import("std");
const builtin = @import("builtin");
const dialing = @import("dialing.zig");
const fetch = @import("client.zig").fetch;

const Io = std.Io;
const testing = std.testing;
const io = testing.io;

const Dial = struct {
    thread: std.Thread.Id = 0,
    was_canceled: bool = false,

    fn run(self: *Dial) Io.Cancelable!void {
        self.thread = std.Thread.getCurrentId();
        errdefer self.was_canceled = true;
        try io.checkCancel();
    }
};

test "a dial does not run on the thread that waits for it" {
    const threads = &testing.io_instance;
    const before = threads.async_limit;
    threads.setAsyncLimit(.nothing);
    defer threads.setAsyncLimit(before);
    var dial: Dial = .{};
    var group: Io.Group = .init;
    group.async(dialing.over(io), Dial.run, .{&dial});
    try group.await(io);
    try testing.expect(dial.thread != 0 and dial.thread != std.Thread.getCurrentId());
}

test "a dial without a thread of its own leaves the cancelation to the request" {
    const Request = struct {
        fn run(dial: *Dial) !void {
            // The cancelation is there before the dial starts.
            while (true) io.checkCancel() catch break;
            io.recancel();
            const threads = &testing.io_instance;
            const before = threads.concurrent_limit;
            threads.concurrent_limit = .nothing;
            defer threads.concurrent_limit = before;
            var group: Io.Group = .init;
            group.async(dialing.over(io), Dial.run, .{dial});
            try testing.expectEqual(std.Thread.getCurrentId(), dial.thread);
            try testing.expect(!dial.was_canceled);
            try testing.expectError(error.Canceled, io.checkCancel());
        }
    };
    var dial: Dial = .{};
    var request = try io.concurrent(Request.run, .{&dial});
    try request.cancel(io);
}

test "a request to a server that does not answer ends on a busy computer" {
    // Elsewhere a full queue refuses, or takes everyone.
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var listener = try Io.net.IpAddress.listen(&.{ .ip4 = .loopback(0) }, io, .{ .kernel_backlog = 1 });
    defer listener.deinit(io);
    var waiting: [2]Io.net.Stream = undefined;
    for (&waiting) |*stream| stream.* = try listener.socket.address.connect(io, .{ .mode = .stream });
    defer for (&waiting) |*stream| stream.close(io);

    const threads = &testing.io_instance;
    const before = threads.async_limit;
    threads.setAsyncLimit(.nothing);
    defer threads.setAsyncLimit(before);
    var buf: [64]u8 = undefined;
    const url = try std.fmt.bufPrint(&buf, "http://127.0.0.1:{d}/", .{listener.socket.address.getPort()});
    var is_over: Io.Event = .unset;
    var guard = try io.concurrent(endAfter, .{&is_over});
    defer guard.await(io);
    defer is_over.set(io);
    try testing.expectError(error.Timeout, fetch(testing.allocator, io, url, .{ .policy = .loopback_only, .timeout_ms = 200 }));
}

/// A request that hangs cannot be ended any more, so the test program ends.
fn endAfter(is_over: *Io.Event) void {
    is_over.waitTimeout(io, .{ .duration = .{ .raw = .fromSeconds(60), .clock = .awake } }) catch @panic("the request hangs");
}
