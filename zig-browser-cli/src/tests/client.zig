//! A client of the DevTools protocol for tests, and the server that it talks to.

const std = @import("std");
const realtime = @import("realtime");
const host_mod = @import("host");
const site_mod = @import("site");
const cli = @import("../root.zig");

const Io = std.Io;
const Value = std.json.Value;
const testing = std.testing;
const io = testing.io;

/// No test takes this long. After it a connection ends, and with it the test.
const patience_ms = 120_000;

/// A site and a browser. It must not move.
pub const World = struct {
    site: site_mod.Server,
    host: host_mod.Host,
    server: cli.Server,

    pub fn start(self: *World, routes: []const site_mod.Route, options: cli.Options) !void {
        return self.startWith(testing.allocator, routes, options);
    }

    /// With this memory for the browser.
    pub fn startWith(self: *World, gpa: std.mem.Allocator, routes: []const site_mod.Route, options: cli.Options) !void {
        try self.site.start(testing.allocator, io, routes);
        errdefer self.site.stop();
        self.host = try .init(gpa, io, .{});
        errdefer self.host.deinit();
        var own = options;
        own.address = .{ .ip4 = .loopback(0) };
        own.browser.has_fonts = false;
        try self.server.start(&self.host, own);
    }

    pub fn stop(self: *World) void {
        self.server.stop();
        self.host.deinit();
        self.site.stop();
    }

    /// The caller frees it.
    pub fn url(self: *const World, path: []const u8) ![]u8 {
        return std.fmt.allocPrint(testing.allocator, "http://127.0.0.1:{d}{s}", .{ self.site.port, path });
    }

    pub fn client(self: *const World) !*Client {
        const path = try std.fmt.allocPrint(testing.allocator, "/devtools/browser/{s}", .{self.server.browser.id});
        defer testing.allocator.free(path);
        return .connect(self.server.port(), path);
    }
};

pub const Event = struct {
    session: ?[]const u8,
    method: []const u8,
    params: Value,

    pub fn string(event: *const Event, name: []const u8) []const u8 {
        return event.params.object.get(name).?.string;
    }
};

pub const Client = struct {
    arena: std.heap.ArenaAllocator,
    stream: Io.net.Stream,
    reader: Io.net.Stream.Reader,
    writer: Io.net.Stream.Writer,
    guard: Io.Future(void),
    next_id: i64 = 1,
    is_attaching: bool = false,
    /// Those that no test has looked at.
    events: std.ArrayList(Event) = .empty,
    answers: std.AutoArrayHashMapUnmanaged(i64, Value) = .empty,
    input: [16 * 1024]u8 = undefined,
    output: [4096]u8 = undefined,

    pub fn connect(port: u16, path: []const u8) !*Client {
        const self = try testing.allocator.create(Client);
        errdefer testing.allocator.destroy(self);
        const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
        const stream = try address.connect(io, .{ .mode = .stream });
        errdefer stream.close(io);
        self.* = .{ .arena = .init(testing.allocator), .stream = stream, .reader = undefined, .writer = undefined, .guard = try io.concurrent(loseAfter, .{stream}) };
        errdefer self.guard.cancel(io);
        self.reader = stream.reader(io, &self.input);
        self.writer = stream.writer(io, &self.output);
        const out = &self.writer.interface;
        try out.print("GET {s} HTTP/1.1\r\nHost: 127.0.0.1:{d}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n", .{ path, port });
        try out.flush();
        const first = try self.reader.interface.takeDelimiterInclusive('\n');
        try testing.expectEqualStrings("HTTP/1.1 101 Switching Protocols\r\n", first);
        var is_accepted = false;
        while (true) {
            const line = try self.reader.interface.takeDelimiterInclusive('\n');
            // From RFC 6455.
            if (std.mem.eql(u8, line, "Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n")) is_accepted = true;
            if (line.len == 2) break;
        }
        try testing.expect(is_accepted);
        return self;
    }

    pub fn close(self: *Client) void {
        self.guard.cancel(io);
        self.stream.close(io);
        self.arena.deinit();
        testing.allocator.destroy(self);
    }

    pub fn sendText(self: *Client, text: []const u8) !void {
        const buf = try testing.allocator.alloc(u8, text.len + 14);
        defer testing.allocator.free(buf);
        try self.writer.interface.writeAll(try realtime.encodeClientFrame(.text, true, text, .{ 7, 1, 2, 9 }, buf));
        try self.writer.interface.flush();
    }

    /// Sends a message and returns its number. `params` is JSON.
    pub fn send(self: *Client, session: ?[]const u8, method: []const u8, params: []const u8) !i64 {
        const id = self.next_id;
        self.next_id += 1;
        try self.sendAs(id, session, method, params);
        return id;
    }

    pub fn sendAs(self: *Client, id: i64, session: ?[]const u8, method: []const u8, params: []const u8) !void {
        const text = if (session) |name|
            try std.fmt.allocPrint(testing.allocator, "{{\"id\":{d},\"method\":\"{s}\",\"params\":{s},\"sessionId\":\"{s}\"}}", .{ id, method, params, name })
        else
            try std.fmt.allocPrint(testing.allocator, "{{\"id\":{d},\"method\":\"{s}\",\"params\":{s}}}", .{ id, method, params });
        defer testing.allocator.free(text);
        try self.sendText(text);
    }

    /// The whole answer, with `result` or `error`.
    pub fn answer(self: *Client, id: i64) !Value {
        while (true) {
            if (self.answers.fetchSwapRemove(id)) |found| return found.value;
            try self.receive();
        }
    }

    /// The result of a method that has to work.
    pub fn call(self: *Client, session: ?[]const u8, method: []const u8, params: []const u8) !Value {
        const given = try self.answer(try self.send(session, method, params));
        errdefer std.debug.print("{s} {s}: {f}\n", .{ method, params, std.json.fmt(given, .{}) });
        return given.object.get("result") orelse error.Refused;
    }

    /// The words of a refusal.
    pub fn refusal(self: *Client, session: ?[]const u8, method: []const u8, params: []const u8) ![]const u8 {
        const given = try self.answer(try self.send(session, method, params));
        errdefer std.debug.print("{s} {s}: {f}\n", .{ method, params, std.json.fmt(given, .{}) });
        return (given.object.get("error") orelse return error.NotRefused).object.get("message").?.string;
    }

    /// The first event of that name that no test has looked at. Those before it stay.
    pub fn event(self: *Client, session: ?[]const u8, method: []const u8) !Event {
        while (true) {
            if (self.seen(session, method)) |found| return found;
            try self.receive();
        }
    }

    /// As `event`, without waiting.
    pub fn seen(self: *Client, session: ?[]const u8, method: []const u8) ?Event {
        for (self.events.items, 0..) |*one, i| if (std.mem.eql(u8, one.method, method) and isSame(one.session, session)) return self.events.orderedRemove(i);
        return null;
    }

    fn isSame(a: ?[]const u8, b: ?[]const u8) bool {
        return if (a) |x| b != null and std.mem.eql(u8, x, b.?) else b == null;
    }

    /// One message. The code of the server ends up in the error, when it closes the connection.
    fn receive(self: *Client) !void {
        const in = &self.reader.interface;
        var len: usize = 2;
        const header = while (true) : (len += 1) {
            break realtime.parseFrameHeader(try in.peek(len), false) catch |err| if (err == error.Incomplete) continue else return err;
        };
        in.toss(header.header_len);
        const bytes = try self.arena.allocator().alloc(u8, @intCast(header.payload_len));
        try in.readSliceAll(bytes);
        if (header.opcode == .close) return switch (std.mem.readInt(u16, bytes[0..2], .big)) {
            1000 => error.Closed,
            1009 => error.ClosedForSize,
            else => error.ClosedForError,
        };
        try testing.expect(header.fin and header.opcode == .text);
        const root = (try std.json.parseFromSliceLeaky(Value, self.arena.allocator(), bytes, .{})).object;
        if (root.get("method")) |method| return self.events.append(self.arena.allocator(), .{
            .session = if (root.get("sessionId")) |name| name.string else null,
            .method = method.string,
            .params = root.get("params").?,
        });
        try self.answers.putNoClobber(self.arena.allocator(), if (root.get("id")) |id| id.integer else 0, .{ .object = root });
    }

    /// Opens a page as Playwright does, in a context of its own.
    pub fn openPage(self: *Client) !Page {
        if (!self.is_attaching) _ = try self.call(null, "Target.setAutoAttach", "{\"autoAttach\":true,\"waitForDebuggerOnStart\":true,\"flatten\":true}");
        self.is_attaching = true;
        const context = (try self.call(null, "Target.createBrowserContext", "{\"disposeOnDetach\":true}")).object.get("browserContextId").?.string;
        const params = try std.fmt.allocPrint(self.arena.allocator(), "{{\"url\":\"about:blank\",\"browserContextId\":\"{s}\"}}", .{context});
        const target = (try self.call(null, "Target.createTarget", params)).object.get("targetId").?.string;
        while (true) {
            // It has come before the answer.
            const attached = self.seen(null, "Target.attachedToTarget") orelse return error.NotAttached;
            if (!std.mem.eql(u8, attached.params.object.get("targetInfo").?.object.get("targetId").?.string, target)) continue;
            return .{ .client = self, .context = context, .target = target, .session = attached.string("sessionId") };
        }
    }
};

pub const Page = struct {
    client: *Client,
    context: []const u8,
    target: []const u8,
    session: []const u8,

    pub fn call(page: Page, method: []const u8, params: []const u8) !Value {
        return page.client.call(page.session, method, params);
    }

    /// The result of `Page.navigate`.
    pub fn go(page: Page, url: []const u8) !std.json.ObjectMap {
        const params = try std.fmt.allocPrint(page.client.arena.allocator(), "{{\"url\":\"{s}\",\"frameId\":\"{s}\"}}", .{ url, page.target });
        return (try page.call("Page.navigate", params)).object;
    }

    /// The value of a script.
    pub fn value(page: Page, script: []const u8) !Value {
        const params = try std.fmt.allocPrint(page.client.arena.allocator(), "{{\"expression\":{f},\"returnByValue\":true,\"awaitPromise\":true}}", .{std.json.fmt(script, .{})});
        return (try page.call("Runtime.evaluate", params)).object.get("result").?.object.get("value") orelse error.NoValue;
    }

    pub fn expect(page: Page, script: []const u8, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, (try page.value(script)).string);
    }
};

fn loseAfter(stream: Io.net.Stream) void {
    Io.sleep(io, .fromMilliseconds(patience_ms), .awake) catch return;
    stream.shutdown(io, .both) catch {};
}
