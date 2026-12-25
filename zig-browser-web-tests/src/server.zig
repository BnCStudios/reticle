//! The test server on two sockets of this machine, for Chrome.

const std = @import("std");
const web_tests = @import("web_tests");

const respond = web_tests.respond;
const net = std.Io.net;

const max_head = 64 << 10;
const max_body = 64 << 20;

pub const Server = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    files: web_tests.Files,
    /// Stand for ports 8000 and 8001 of upstream's server.
    listeners: [2]net.Server,
    threads: [2]std.Thread = undefined,
    stopping: std.atomic.Value(bool) = .init(false),
    active: std.atomic.Value(usize) = .init(0),
    mutex: std.Io.Mutex = .init,
    serial: u64 = 0,

    pub fn start(self: *Server, gpa: std.mem.Allocator, io: std.Io, files: web_tests.Files) !void {
        const address: net.IpAddress = .{ .ip4 = .loopback(0) };
        var first = try address.listen(io, .{});
        errdefer first.deinit(io);
        var second = try address.listen(io, .{});
        errdefer second.deinit(io);
        self.* = .{ .gpa = gpa, .io = io, .files = files, .listeners = .{ first, second } };
        self.threads[0] = try std.Thread.spawn(.{}, accept, .{ self, 0 });
        errdefer {
            self.stopping.store(true, .seq_cst);
            self.wake(0);
            self.threads[0].join();
        }
        self.threads[1] = try std.Thread.spawn(.{}, accept, .{ self, 1 });
    }

    pub fn port(self: *const Server, index: usize) u16 {
        return self.listeners[index].socket.address.getPort();
    }

    /// Call it when the browser is gone, because a connection it keeps open
    /// is waited for.
    pub fn stop(self: *Server) void {
        self.stopping.store(true, .seq_cst);
        for (0..2) |i| self.wake(i);
        for (self.threads) |thread| thread.join();
        while (self.active.load(.seq_cst) > 0) self.io.sleep(.fromMilliseconds(5), .awake) catch {};
        for (&self.listeners) |*listener| listener.deinit(self.io);
    }

    /// `accept` returns for a connection.
    fn wake(self: *Server, index: usize) void {
        const address: net.IpAddress = .{ .ip4 = .loopback(self.port(index)) };
        const stream = address.connect(self.io, .{ .mode = .stream }) catch return;
        stream.close(self.io);
    }

    fn accept(self: *Server, index: usize) void {
        while (true) {
            const stream = self.listeners[index].accept(self.io) catch {
                if (self.stopping.load(.seq_cst)) return;
                self.io.sleep(.fromMilliseconds(10), .awake) catch return;
                continue;
            };
            if (self.stopping.load(.seq_cst)) return stream.close(self.io);
            _ = self.active.fetchAdd(1, .seq_cst);
            const thread = std.Thread.spawn(.{}, serve, .{ self, stream }) catch {
                stream.close(self.io);
                _ = self.active.fetchSub(1, .seq_cst);
                continue;
            };
            thread.detach();
        }
    }

    fn serve(self: *Server, stream: net.Stream) void {
        defer _ = self.active.fetchSub(1, .seq_cst);
        defer stream.close(self.io);
        // A browser that leaves early is no error here.
        self.answer(stream) catch {};
    }

    fn answer(self: *Server, stream: net.Stream) !void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const in_buf = try arena.alloc(u8, max_head);
        var reader = stream.reader(self.io, in_buf);
        const request, const length = try readHead(arena, &reader.interface);
        // Read so that the browser gets the answer, not a reset.
        try reader.interface.discardAll(length);

        var serial: u64 = undefined;
        {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            // Room for the values that one answer makes.
            self.serial += 1 << 16;
            serial = self.serial;
        }
        const response = try respond.respond(arena, self.files, &serial, request);
        const out_buf = try arena.alloc(u8, 16 << 10);
        var writer = stream.writer(self.io, out_buf);
        try write(&writer.interface, self.io, response, std.mem.eql(u8, request.method, "HEAD"));
        try writer.interface.flush();
        stream.shutdown(self.io, .send) catch {};
    }
};

fn write(w: *std.Io.Writer, io: std.Io, response: respond.Response, head_only: bool) !void {
    if (response.raw) return w.writeAll(response.body);
    try w.print("HTTP/1.1 {d} {s}\r\nConnection: close\r\n", .{ response.status, response.reason });
    for (response.headers) |h| try w.print("{s}: {s}\r\n", .{ h.name, h.value });
    if (response.header("content-length") == null) try w.print("Content-Length: {d}\r\n", .{response.body.len});
    try w.writeAll("\r\n");
    if (response.delay_ms > 0) {
        try w.flush();
        try io.sleep(.fromMilliseconds(response.delay_ms), .awake);
    }
    if (!head_only) try w.writeAll(response.body);
}

/// The request, and the length of its body.
pub fn readHead(arena: std.mem.Allocator, reader: *std.Io.Reader) !struct { respond.Request, usize } {
    var lines: std.ArrayList([]const u8) = .empty;
    while (true) {
        const line = std.mem.trimEnd(u8, try reader.takeDelimiterInclusive('\n'), "\r\n");
        if (line.len == 0) {
            if (lines.items.len == 0) continue;
            break;
        }
        if (lines.items.len == 256) return error.TooManyHeaders;
        try lines.append(arena, try arena.dupe(u8, line));
    }
    var words = std.mem.tokenizeScalar(u8, lines.items[0], ' ');
    var request: respond.Request = .{
        .method = words.next() orelse return error.MalformedRequest,
        .target = words.next() orelse return error.MalformedRequest,
    };
    const headers = try arena.alloc(respond.Header, lines.items.len - 1);
    var length: usize = 0;
    for (lines.items[1..], headers) |line, *header| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.MalformedRequest;
        header.* = .{ .name = line[0..colon], .value = std.mem.trim(u8, line[colon + 1 ..], " \t") };
        if (std.ascii.eqlIgnoreCase(header.name, "host")) request.host = header.value;
        if (std.ascii.eqlIgnoreCase(header.name, "content-length")) length = std.fmt.parseInt(usize, header.value, 10) catch return error.MalformedRequest;
    }
    if (length > max_body) return error.MalformedRequest;
    request.headers = headers;
    return .{ request, length };
}
