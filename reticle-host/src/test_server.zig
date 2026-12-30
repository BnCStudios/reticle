//! A server on 127.0.0.1 for tests. It answers side by side and keeps what it was asked.

const std = @import("std");

pub const Answer = struct {
    status: []const u8 = "200 OK",
    /// Whole lines, each with its end.
    headers: []const u8 = "",
    body: []const u8 = "",
    delay_ms: i64 = 0,
    /// Send one byte at a time with this pause between bytes.
    byte_delay_ms: i64 = 0,
    /// The head and half of the body come, and then nothing until the client or the server ends it.
    stalls: bool = false,
    /// The connection ends without an answer.
    is_missing: bool = false,
};

pub const Route = struct { []const u8, Answer };

pub const Server = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// The longest target that matches the start of the request line, such as `POST /a`, without a method for any.
    routes: []const Route,
    listener: std.Io.net.Server,
    port: u16,
    task: std.Io.Future(void) = undefined,
    is_stopping: std.atomic.Value(bool) = .init(false),
    connections: std.Io.Group = .init,
    lock: std.Io.Mutex = .init,
    /// The heads and bodies of the requests.
    requests: std.ArrayList([]u8) = .empty,
    active: usize = 0,
    most_active: usize = 0,

    /// The caller keeps the server at this address until `stop`.
    pub fn start(self: *Server, gpa: std.mem.Allocator, io: std.Io, routes: []const Route) !void {
        const address = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
        var listener = try address.listen(io, .{});
        errdefer listener.deinit(io);
        self.* = .{ .gpa = gpa, .io = io, .routes = routes, .listener = listener, .port = listener.socket.address.getPort() };
        self.task = try io.concurrent(serve, .{self});
    }

    pub fn stop(self: *Server) void {
        // An allocator of the thread may have taken the cancelation already. A connection wakes it as well.
        self.is_stopping.store(true, .release);
        if (self.listener.socket.address.connect(self.io, .{ .mode = .stream })) |stream| stream.close(self.io) else |_| {}
        self.task.cancel(self.io);
        self.connections.cancel(self.io);
        self.listener.deinit(self.io);
        for (self.requests.items) |text| self.gpa.free(text);
        self.requests.deinit(self.gpa);
    }

    /// The only request that starts like this, or null. It lives until `stop`.
    pub fn request(self: *Server, start_text: []const u8) ?[]const u8 {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        var found: ?[]const u8 = null;
        for (self.requests.items) |text| if (std.mem.startsWith(u8, text, start_text)) {
            if (found != null) return null;
            found = text;
        };
        return found;
    }

    pub fn count(self: *Server) usize {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        return self.requests.items.len;
    }

    fn serve(self: *Server) void {
        while (true) {
            const stream = self.listener.accept(self.io) catch return;
            if (self.is_stopping.load(.acquire)) return stream.close(self.io);
            self.connections.concurrent(self.io, answer, .{ self, stream }) catch stream.close(self.io);
        }
    }

    fn answer(self: *Server, stream: std.Io.net.Stream) std.Io.Cancelable!void {
        defer stream.close(self.io);
        self.answerOne(stream) catch |err| if (err == error.Canceled) return error.Canceled;
    }

    fn answerOne(self: *Server, stream: std.Io.net.Stream) !void {
        var input: [16 * 1024]u8 = undefined;
        var output: [4096]u8 = undefined;
        var reader = stream.reader(self.io, &input);
        var writer = stream.writer(self.io, &output);
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(self.gpa);
        var body_len: usize = 0;
        while (true) {
            const line = try reader.interface.takeDelimiterInclusive('\n');
            try text.appendSlice(self.gpa, line);
            if (std.ascii.startsWithIgnoreCase(line, "content-length:")) body_len = try std.fmt.parseInt(usize, std.mem.trim(u8, line["content-length:".len..], " \r\n"), 10);
            if (std.mem.eql(u8, line, "\r\n")) break;
        }
        if (body_len > input.len) return error.RequestTooLarge;
        try text.appendSlice(self.gpa, try reader.interface.take(body_len));
        {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            const own = try self.gpa.dupe(u8, text.items);
            self.requests.append(self.gpa, own) catch |err| {
                self.gpa.free(own);
                return err;
            };
            self.active += 1;
            self.most_active = @max(self.most_active, self.active);
        }
        const found = self.find(text.items) orelse Answer{ .status = "404 Not Found", .body = "gone" };
        {
            // Over before the answer goes out, as the client may send its next request upon that.
            defer {
                self.lock.lockUncancelable(self.io);
                self.active -= 1;
                self.lock.unlock(self.io);
            }
            if (found.delay_ms > 0) try std.Io.sleep(self.io, .fromMilliseconds(found.delay_ms), .awake);
        }
        if (found.is_missing) return;
        if (found.stalls) {
            try writer.interface.print("HTTP/1.1 {s}\r\nContent-Length: {d}\r\n{s}\r\n{s}", .{ found.status, found.body.len, found.headers, found.body[0 .. found.body.len / 2] });
            try writer.interface.flush();
            _ = reader.interface.takeByte() catch {};
            return;
        }
        try writer.interface.print("HTTP/1.1 {s}\r\nContent-Length: {d}\r\nConnection: close\r\n{s}\r\n", .{ found.status, found.body.len, found.headers });
        if (found.byte_delay_ms > 0) {
            for (found.body, 0..) |byte, i| {
                if (i != 0) try std.Io.sleep(self.io, .fromMilliseconds(found.byte_delay_ms), .awake);
                try writer.interface.writeByte(byte);
                try writer.interface.flush();
            }
            return;
        }
        try writer.interface.writeAll(found.body);
        try writer.interface.flush();
    }

    fn find(self: *const Server, text: []const u8) ?Answer {
        const target = text[(std.mem.indexOfScalar(u8, text, ' ') orelse return null) + 1 ..];
        var best: ?*const Route = null;
        for (self.routes) |*route| {
            const wanted = route[0];
            const rest = std.mem.cutPrefix(u8, if (wanted[0] == '/') target else text, wanted) orelse continue;
            if (rest.len == 0 or (rest[0] != ' ' and rest[0] != '?')) continue;
            if (best == null or best.?[0].len < wanted.len) best = route;
        }
        return if (best) |route| route[1] else null;
    }
};

/// The value of a header in the text of a request, or null.
pub fn headerOf(request: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitSequence(u8, request, "\r\n");
    _ = lines.first();
    while (lines.next()) |line| {
        if (line.len == 0) return null;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        if (std.ascii.eqlIgnoreCase(line[0..colon], name)) return std.mem.trim(u8, line[colon + 1 ..], " ");
    }
    return null;
}
