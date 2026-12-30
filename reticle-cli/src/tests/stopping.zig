//! Threads that end although some code on them has taken the cancelation and said nothing.

const std = @import("std");
const host_mod = @import("host");
const site_mod = @import("site");
const cli = @import("../root.zig");
const Agents = @import("../agents.zig").Agents;
const Inbox = @import("../inbox.zig").Inbox;
const client_mod = @import("client.zig");
const interception = @import("interception.zig");

const Client = client_mod.Client;
const World = client_mod.World;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const testing = std.testing;
const io = testing.io;

/// Takes every cancelation that is there when memory is asked for or given back, as the allocator of
/// tests does on macOS while it notes who asked.
const Deaf = struct {
    const allocator: Allocator = .{ .ptr = undefined, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };

    /// Holds up the next thread that asks for at least so much memory until it is canceled. 0 for none.
    var held_len: std.atomic.Value(usize) = .init(0);

    fn waitForHeld() !void {
        while (held_len.load(.acquire) != 0) try Io.sleep(io, .fromMilliseconds(1), .awake);
    }

    fn alloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, address: usize) ?[*]u8 {
        const wanted = held_len.load(.acquire);
        const is_held = wanted != 0 and len >= wanted and held_len.cmpxchgStrong(wanted, 0, .acq_rel, .monotonic) == null;
        while (true) {
            io.checkCancel() catch break;
            if (!is_held) break;
            std.Thread.yield() catch {};
        }
        return testing.allocator.rawAlloc(len, alignment, address);
    }

    fn resize(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, address: usize) bool {
        return testing.allocator.rawResize(memory, alignment, len, address);
    }

    fn remap(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, address: usize) ?[*]u8 {
        return testing.allocator.rawRemap(memory, alignment, len, address);
    }

    fn free(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, address: usize) void {
        io.checkCancel() catch {};
        testing.allocator.rawFree(memory, alignment, address);
    }
};

/// A thread that does not end cannot be ended from outside, so the test program ends.
const Guard = struct {
    is_over: Io.Event = .unset,
    task: Io.Future(void) = undefined,

    fn start(self: *Guard) !void {
        self.task = try io.concurrent(watch, .{self});
    }

    fn stop(self: *Guard) void {
        self.is_over.set(io);
        self.task.await(io);
    }

    fn watch(self: *Guard) void {
        self.is_over.waitTimeout(io, .{ .duration = .{ .raw = .fromSeconds(60), .clock = .awake } }) catch @panic("a thread does not end");
    }
};

test "a thread that has lost its cancelation ends with its inbox" {
    const Loser = struct {
        inbox: Inbox(u8) = .{},
        has_lost: Io.Event = .unset,

        fn run(self: *@This()) error{NotCanceled}!void {
            while (true) io.checkCancel() catch break;
            self.has_lost.set(io);
            var out: std.ArrayList(u8) = .empty;
            self.inbox.take(io, &out, .none) catch return;
            return error.NotCanceled;
        }
    };
    var guard: Guard = .{};
    try guard.start();
    defer guard.stop();
    var loser: Loser = .{};
    var task = try io.concurrent(Loser.run, .{&loser});
    loser.inbox.shut(io);
    try task.cancel(io);
    try testing.expect(loser.has_lost.isSet());
    try testing.expectError(error.Closed, loser.inbox.put(testing.allocator, io, 1));
}

test "a server stops although its threads lose their cancelations" {
    var guard: Guard = .{};
    try guard.start();
    defer guard.stop();
    var site: site_mod.Server = undefined;
    try site.start(Deaf.allocator, io, &.{.{ "/", .{ .headers = "Content-Type: text/html\r\n", .body = "<title>here</title><script>setInterval(() => document.title += '.', 1)</script>" } }});
    defer site.stop();
    // At another moment of the threads each time.
    for (0..20) |round| {
        var host: host_mod.Host = try .init(Deaf.allocator, io, .{});
        defer host.deinit();
        var agents: Agents = undefined;
        try agents.start(&host, .{});
        defer agents.stop();
        var server: cli.Server = undefined;
        try server.start(&host, .{ .address = .{ .ip4 = .loopback(0) }, .browser = .{ .has_fonts = false }, .agents = &agents });
        defer server.stop();
        const path = try std.fmt.allocPrint(testing.allocator, "/devtools/browser/{s}", .{server.browser.id});
        defer testing.allocator.free(path);
        const client: *Client = try .connect(server.port(), path);
        defer client.close();
        const page = try client.openPage();
        const params = try std.fmt.allocPrint(client.arena.allocator(), "{{\"url\":\"http://127.0.0.1:{d}/\"}}", .{site.port});
        _ = try client.send(page.session, "Page.navigate", params);
        if (round % 2 == 0) _ = try client.call(null, "Target.createBrowserContext", "{}");
        try Io.sleep(io, .fromMilliseconds(@intCast(round)), .awake);
    }
}

test "a server for agents stops while a client holds a script of a page" {
    var guard: Guard = .{};
    try guard.start();
    defer guard.stop();
    for ([_]Allocator{ testing.allocator, Deaf.allocator }) |gpa| {
        var host: host_mod.Host = try .init(gpa, io, .{});
        defer host.deinit();
        var agents: Agents = undefined;
        try agents.start(&host, .{});
        defer agents.stop();
        var world: World = undefined;
        try world.startWith(gpa, &interception.routes, .{ .agents = &agents });
        defer world.stop();
        const client = try world.client();
        defer client.close();
        const page = try client.openPage();
        _ = try interception.hold(&world, page);
        // An order that the script leaves for later.
        _ = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"1\"}");
        _ = try client.call(null, "Browser.getVersion", "{}");
    }
}

test "a server stops while the script of a page does not end" {
    var guard: Guard = .{};
    try guard.start();
    defer guard.stop();
    // The limits end a script some day. The server must not wait for that. It takes some thirty times as
    // long as this many turns, which only stand for the speed of the computer.
    const turns = "{\"expression\":\"for (let i = 0; i < 100000; i++) Math.abs(i)\"}";
    var measured: ?Io.Duration = null;
    for ([_]Allocator{ testing.allocator, Deaf.allocator }) |gpa| {
        var world: World = undefined;
        try world.startWith(gpa, &.{}, .{});
        var is_running = true;
        defer if (is_running) world.stop();
        const client = try world.client();
        defer client.close();
        // In the context of the browser, which does not go with its client.
        _ = try client.call(null, "Target.setAutoAttach", "{\"autoAttach\":true,\"waitForDebuggerOnStart\":false,\"flatten\":true}");
        _ = try client.call(null, "Target.createTarget", "{\"url\":\"about:blank\"}");
        const session = (try client.event(null, "Target.attachedToTarget")).string("sessionId");
        const endless = "{\"expression\":\"for (let i = 0; ; i++) Math.abs(i)\"}";
        if (measured == null) {
            const before = Io.Clock.awake.now(io);
            const result = try client.call(session, "Runtime.evaluate", turns);
            measured = before.untilNow(io, .awake);
            try testing.expect(!result.object.contains("exceptionDetails"));
        }
        for (0..4) |_| _ = try client.send(session, "Runtime.evaluate", endless);
        // The page has them after this, and has begun with the first one.
        _ = try client.call(null, "Browser.getVersion", "{}");
        try Io.sleep(io, .fromMilliseconds(20), .awake);
        const stopped = Io.Clock.awake.now(io);
        is_running = false;
        world.stop();
        try testing.expect(stopped.untilNow(io, .awake).nanoseconds < 6 * measured.?.nanoseconds);
    }
}

/// What runs until `stop`, with the memory of `Deaf` for the threads or for what they do.
const Running = struct {
    host: host_mod.Host,
    server: cli.Server,

    fn start(self: *Running, gpa: Allocator, own_io: Io) !void {
        self.host = try .init(gpa, own_io, .{});
        errdefer self.host.deinit();
        try self.server.start(&self.host, .{ .address = .{ .ip4 = .loopback(0) }, .browser = .{ .has_fonts = false } });
    }

    fn stop(self: *Running) void {
        self.server.stop();
        self.host.deinit();
    }
};

test "the thread that takes connections ends without its cancelation" {
    var guard: Guard = .{};
    try guard.start();
    defer guard.stop();
    var threads: Io.Threaded = .init(Deaf.allocator, .{});
    defer threads.deinit();
    var running: Running = undefined;
    try running.start(testing.allocator, threads.io());
    defer running.stop();
    // It needs memory for the thread of this connection.
    Deaf.held_len.store(1, .release);
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(running.server.port()) };
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    try Deaf.waitForHeld();
}

test "the thread of a connection ends without its cancelation" {
    var guard: Guard = .{};
    try guard.start();
    defer guard.stop();
    var running: Running = undefined;
    try running.start(Deaf.allocator, io);
    var is_running = true;
    defer if (is_running) running.stop();
    const path = try std.fmt.allocPrint(testing.allocator, "/devtools/browser/{s}", .{running.server.browser.id});
    defer testing.allocator.free(path);
    const client: *Client = try .connect(running.server.port(), path);
    defer client.close();
    // The pages have settled down after this.
    _ = try (try client.openPage()).value("new Promise(done => setTimeout(done, 50, 1))");
    // It needs memory for this message, before anybody else does.
    const long: [20 * 1024]u8 = comptime @splat('a');
    Deaf.held_len.store(20 * 1024, .release);
    _ = try client.send(null, "Browser.getVersion", "{\"a\":\"" ++ &long ++ "\"}");
    try Deaf.waitForHeld();
    // Before the client goes, which would end the connection.
    is_running = false;
    running.stop();
}

test "a server initiated close has a deadline even with a blocked writer" {
    var world: World = undefined;
    try world.start(&.{}, .{ .close_ms = 50 });
    defer world.stop();
    const client = try world.client();
    defer client.close();
    const page = try client.openPage();
    _ = try client.send(page.session, "Runtime.evaluate", "{\"expression\":\"'x'.repeat(15e6)\"}");
    _ = try client.reader.interface.peek(2);
    // Leave the large frame unread. The client never sends a close frame.
    _ = try client.send(null, "Browser.close", "{}");
    try world.server.browser.over.waitTimeout(io, .{ .duration = .{ .raw = .fromSeconds(5), .clock = .awake } });
    const began = Io.Clock.awake.now(io);
    while (began.untilNow(io, .awake).toMilliseconds() < 2000) {
        world.server.lock.lockUncancelable(io);
        const count = world.server.connections.items.len;
        world.server.lock.unlock(io);
        if (count == 0) return;
        try Io.sleep(io, .fromMilliseconds(5), .awake);
    }
    return error.WriterDidNotStop;
}

test "pipe EOF after a command still gets its reply and writer failures propagate" {
    var host: host_mod.Host = try .init(testing.allocator, io, .{});
    defer host.deinit();
    const serve = @import("../server.zig").servePipe;
    const input = "{\"id\":37,\"method\":\"Browser.getVersion\"}\x00";
    var reader: Io.Reader = .fixed(input);
    var out: Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try serve(&host, .{ .has_fonts = false }, &reader, &out.writer);
    try testing.expect(std.mem.startsWith(u8, out.written(), "{\"id\":37,\"result\":"));
    try testing.expectEqual(0, out.written()[out.written().len - 1]);
    reader = .fixed(input);
    var full: Io.Writer = .fixed(&.{});
    try testing.expectError(error.WriteFailed, serve(&host, .{ .has_fonts = false }, &reader, &full));
}
