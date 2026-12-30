//! The connections: a little HTTP that says where the browser is, and WebSockets with the DevTools
//! protocol.

const std = @import("std");
const builtin = @import("builtin");
const host_mod = @import("host");
const http = @import("http.zig");
const browser_mod = @import("browser.zig");
const client_mod = @import("client.zig");
const websocket = @import("websocket.zig");
const pipe = @import("cdp_pipe.zig");

const Browser = browser_mod.Browser;
const Client = client_mod.Client;
const Io = std.Io;

pub const Options = struct {
    address: Io.net.IpAddress = .{ .ip4 = .loopback(9222) },
    /// Pages of these origins may talk to the server, `*` for all.
    allowed_origins: []const []const u8 = &.{},
    /// At the same time. When there is no place, a connection has to go that is not in use.
    max_connections: usize = 256,
    /// How long a client that has said goodbye may take to read what is still there for it.
    close_ms: u32 = 5_000,
    browser: browser_mod.Options = .{},
    /// Who answers at `/mcp`, if anybody. It has to stay until `stop`.
    agents: ?*@import("agents.zig").Agents = null,
};

const Connection = struct {
    stream: Io.net.Stream,
    /// In the order in which they came, which is not that in which their threads begin.
    number: u64,
    is_client: bool = false,
    over: Io.Event = .unset,

    /// From any thread. What waits for the other side ends.
    fn end(self: *Connection, io: Io) void {
        self.stream.shutdown(io, .both) catch {};
        self.over.set(io);
    }
};

/// It must not move while it runs.
pub const Server = struct {
    gpa: std.mem.Allocator,
    io: Io,
    options: Options,
    browser: *Browser,
    listener: Io.net.Server,
    task: Io.Future(void) = undefined,
    group: Io.Group = .init,
    lock: Io.Mutex = .init,
    connections: std.ArrayList(*Connection) = .empty,
    is_stopping: std.atomic.Value(bool) = .init(false),

    /// `host` has to stay until `stop`.
    pub fn start(self: *Server, host: *host_mod.Host, options: Options) !void {
        const io = host.io;
        var listener = try listenAlone(io, &options.address);
        errdefer listener.deinit(io);
        const browser: *Browser = try .create(host, options.browser);
        errdefer browser.destroy();
        self.* = .{ .gpa = host.gpa, .io = io, .options = options, .browser = browser, .listener = listener };
        try self.connections.ensureTotalCapacity(self.gpa, options.max_connections);
        errdefer self.connections.deinit(self.gpa);
        self.task = try io.concurrent(listen, .{self});
    }

    pub fn stop(self: *Server) void {
        // Nothing waits here for its cancelation alone, which any code may take and say nothing.
        self.is_stopping.store(true, .release);
        self.knock();
        self.task.cancel(self.io);
        {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            for (self.connections.items) |connection| connection.end(self.io);
        }
        self.group.cancel(self.io);
        self.browser.destroy();
        self.listener.deinit(self.io);
        self.connections.deinit(self.gpa);
        self.* = undefined;
    }

    /// A connection of our own, for the thread that waits for one.
    fn knock(self: *const Server) void {
        var address = self.listener.socket.address;
        switch (address) {
            .ip4 => |*ip| if (std.mem.allEqual(u8, &ip.bytes, 0)) {
                ip.* = .loopback(ip.port);
            },
            .ip6 => |*ip| if (std.mem.allEqual(u8, &ip.bytes, 0)) {
                ip.* = .loopback(ip.port);
            },
        }
        const stream = address.connect(self.io, .{ .mode = .stream }) catch return;
        stream.close(self.io);
    }

    /// Returns when a client has closed the browser.
    pub fn wait(self: *Server) Io.Cancelable!void {
        try self.browser.over.wait(self.io);
        // The answer to the client that did it.
        try Io.sleep(self.io, .fromMilliseconds(100), .awake);
    }

    pub fn port(self: *const Server) u16 {
        return self.listener.socket.address.getPort();
    }

    /// A server needs `reuse_address`, or its port is of no use for a minute after it has ended. But with
    /// it several programs can listen at one port, and clients come to any of them.
    fn listenAlone(io: Io, address: *const Io.net.IpAddress) !Io.net.Server {
        if (builtin.os.tag == .windows) {
            // There `listen` takes a port that another program has, but `bind` does not.
            const free = try address.bind(io, .{ .mode = .stream });
            free.close(io);
            return address.listen(io, .{});
        }
        var alone = address.listen(io, .{}) catch |err| {
            if (err != error.AddressInUse) return err;
            const other = address.connect(io, .{ .mode = .stream }) catch |why| {
                return if (why == error.ConnectionRefused) address.listen(io, .{ .reuse_address = true }) else err;
            };
            other.close(io);
            return err;
        };
        // With the port that the system has chosen for 0.
        const chosen = alone.socket.address;
        alone.deinit(io);
        return chosen.listen(io, .{ .reuse_address = true });
    }

    fn listen(self: *Server) void {
        var number: u64 = 0;
        while (true) : (number += 1) {
            const stream = self.listener.accept(self.io) catch |err| switch (err) {
                error.Canceled => return,
                // Too many open files, for example. It must not become a busy loop.
                else => {
                    Io.sleep(self.io, .fromMilliseconds(50), .awake) catch return;
                    continue;
                },
            };
            if (self.is_stopping.load(.acquire)) return stream.close(self.io);
            self.group.concurrent(self.io, serve, .{ self, stream, number }) catch stream.close(self.io);
        }
    }

    fn serve(self: *Server, stream: Io.net.Stream, number: u64) Io.Cancelable!void {
        defer stream.close(self.io);
        var connection: Connection = .{ .stream = stream, .number = number };
        if (!try self.enter(&connection)) return;
        defer self.leave(&connection);
        sendAtOnce(stream);
        if (builtin.os.tag != .windows) return self.talkToEnd(&connection);
        // There the end of a connection does not end a read that waits, so this thread stays to cancel it.
        var talking = self.io.concurrent(talkToEnd, .{ self, &connection }) catch return;
        defer talking.cancel(self.io) catch {};
        try connection.over.wait(self.io);
    }

    fn talkToEnd(self: *Server, connection: *Connection) Io.Cancelable!void {
        defer connection.over.set(self.io);
        self.talk(connection) catch |err| if (err == error.Canceled) return error.Canceled;
    }

    fn enter(self: *Server, connection: *Connection) Io.Cancelable!bool {
        // The one that has to go needs a moment for it.
        for (0..100) |_| {
            {
                self.lock.lockUncancelable(self.io);
                defer self.lock.unlock(self.io);
                if (self.is_stopping.load(.acquire)) return false;
                if (self.connections.items.len < self.options.max_connections) {
                    self.connections.appendAssumeCapacity(connection);
                    return true;
                }
                var oldest: ?*Connection = null;
                for (self.connections.items) |other| if (!other.is_client and other.number < if (oldest) |one| one.number else connection.number) {
                    oldest = other;
                };
                if (oldest) |idle| idle.end(self.io);
            }
            try Io.sleep(self.io, .fromMilliseconds(10), .awake);
        }
        return false;
    }

    fn leave(self: *Server, connection: *Connection) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        _ = self.connections.swapRemove(std.mem.indexOfScalar(*Connection, self.connections.items, connection).?);
    }

    fn talk(self: *Server, connection: *Connection) !void {
        var input: [32 * 1024]u8 = undefined;
        var output: [32 * 1024]u8 = undefined;
        var reader = connection.stream.reader(self.io, &input);
        var writer = connection.stream.writer(self.io, &output);
        var server: std.http.Server = .init(&reader.interface, &writer.interface);
        const target = while (true) {
            var request = server.receiveHead() catch return;
            switch (try http.answer(self, &request)) {
                .again => {},
                .close => return,
                .upgraded => |target| break target,
            }
        };
        {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            connection.is_client = true;
        }
        try serveClient(self.browser, connection, target, &reader.interface, &writer.interface, self.options.close_ms);
    }
};

pub fn servePipe(host: *host_mod.Host, options: browser_mod.Options, in: *Io.Reader, out: *Io.Writer) !void {
    const browser: *Browser = try .create(host, options);
    defer browser.destroy();
    try serveClient(browser, null, null, in, out, (Options{}).close_ms);
}

/// The supervisor can interrupt either half, including a reader waiting on
/// admission and a writer blocked in the kernel after a server-initiated close.
fn serveClient(browser: *Browser, connection: ?*Connection, page: http.Target, in: *Io.Reader, out: *Io.Writer, close_ms: u32) !void {
    const io = browser.io;
    const gpa = browser.gpa;
    const client: *Client = try .create(gpa, io, browser.options.limits);
    defer client.release();
    if (connection) |socket| client.setConnection(socket.stream);
    defer client.setConnection(null);
    const events = &browser.inbox;
    events.put(gpa, io, .{ .connected = .{ .client = client.retain(), .page = page } }) catch return client.release();
    defer events.put(gpa, io, .{ .gone = client.retain() }) catch client.release();

    var drained: Io.Event = .unset;
    var writing = try io.concurrent(write, .{ client, connection == null, in, out, &drained });
    defer writing.cancel(io) catch {};
    var reading = try io.concurrent(read, .{ browser, client, connection == null, in });
    defer reading.cancel(io) catch {};
    defer if (connection) |socket| socket.end(io);
    defer client.close();
    try client.closing.wait(io);
    try waitForDrain(io, &drained, close_ms);
    try writing.await(io);
    try reading.cancel(io);
}

fn waitForDrain(io: Io, drained: *Io.Event, close_ms: u32) !void {
    try drained.waitTimeout(io, .{ .duration = .{ .raw = .fromMilliseconds(close_ms), .clock = .awake } });
}

fn read(browser: *Browser, client: *Client, is_pipe: bool, in: *Io.Reader) anyerror!void {
    readAll(browser, client, is_pipe, in) catch |err| {
        if (client.closing.isSet()) return;
        if (is_pipe and err == error.EndOfStream) return client.endInput();
        client.close();
        return err;
    };
    client.close();
}

fn readAll(browser: *Browser, client: *Client, is_pipe: bool, in: *Io.Reader) !void {
    const gpa = client.gpa;
    var incoming: websocket.Incoming = .{ .gpa = gpa, .in = in, .max_bytes = client.limits.max_message_bytes };
    defer incoming.deinit();
    while (true) switch (if (is_pipe) try pipe.next(gpa, in, incoming.max_bytes) else try incoming.next()) {
        .ping => |bytes| client.sendFrame(.{ .kind = .pong, .bytes = bytes }),
        .close => |why| {
            if (is_pipe) return error.InvalidPipeFrame;
            return client.sendClose(why);
        },
        .text => |text| {
            errdefer gpa.free(text);
            if (!try client.admit(text.len)) return gpa.free(text);
            errdefer client.done(text.len);
            errdefer client.release();
            try browser.inbox.put(gpa, client.io, .{ .message = .{ .client = client.retain(), .text = text } });
        },
    };
}

fn write(client: *Client, is_pipe: bool, in: *Io.Reader, out: *Io.Writer, drained: *Io.Event) anyerror!void {
    defer drained.set(client.io);
    defer client.close();
    var ws: std.http.Server.WebSocket = .{ .input = in, .output = out, .key = "" };
    try writeAll(client, if (is_pipe) null else &ws, out);
}

fn writeAll(client: *Client, ws: ?*std.http.Server.WebSocket, out: *Io.Writer) !void {
    var frames: std.ArrayList(client_mod.Frame) = .empty;
    defer frames.deinit(client.gpa);
    while (try client.take(&frames)) {
        defer client.written(&frames);
        for (frames.items) |frame| {
            var header: [96]u8 = undefined;
            var parts = frame.parts(&header);
            if (ws) |socket| {
                try socket.writeMessageVecUnflushed(&parts, if (frame.kind == .text) .text else .pong);
            } else {
                try out.writeVecAll(&parts);
                try out.writeByte(0);
            }
        }
        try out.flush();
    }
    if (ws != null) try websocket.writeClose(out, client.why);
    try out.flush();
}

/// Small answers must not wait until the client has confirmed the one before.
fn sendAtOnce(stream: Io.net.Stream) void {
    if (builtin.os.tag == .windows) return;
    const posix = std.posix;
    posix.setsockopt(stream.socket.handle, posix.IPPROTO.TCP, posix.TCP.NODELAY, &std.mem.toBytes(@as(c_int, 1))) catch {};
}
