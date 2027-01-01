//! Serves a fixed set of pages on 127.0.0.1 and keeps the exact bytes of every
//! request it receives.
const std = @import("std");

pub const results_target = "/results?q=caf%C3%A9+%2B1&via=button";
pub const help_target = "/help?from=start";

pub const File = struct {
    target: []const u8,
    /// Only for requests whose `User-Agent` has this in it. Others get the next file with the target.
    for_agent: ?[]const u8 = null,
    bytes: []const u8,
    status: []const u8 = "200 OK",
    content_type: []const u8 = "text/html; charset=utf-8",
    location: ?[]const u8 = null,
    policies: []const []const u8 = &.{},
    /// Whole lines, each with its end.
    headers: []const u8 = "",
    delay_ms: i64 = 0,
};
/// The pages of the desktop proof.
pub const pages = [_]File{
    .{ .target = "/start", .bytes = @embedFile("start.html") },
    .{ .target = results_target, .bytes = @embedFile("results.html") },
    .{ .target = help_target, .bytes = @embedFile("help.html") },
    .{ .target = "/later", .bytes = @embedFile("later.html") },
    .{ .target = "/held", .bytes = @embedFile("held.html") },
};

pub const Request = struct {
    head: [2048]u8 = undefined,
    len: usize = 0,
    found: bool = false,

    pub fn raw(self: *const Request) []const u8 {
        return self.head[0..self.len];
    }

    fn line(self: *const Request) []const u8 {
        return self.head[0 .. std.mem.indexOf(u8, self.raw(), "\r\n") orelse self.len];
    }

    fn target(self: *const Request) []const u8 {
        var words = std.mem.splitScalar(u8, self.line(), ' ');
        _ = words.first();
        return words.next() orelse "";
    }

    pub fn agent(self: *const Request) []const u8 {
        const name = "\r\nUser-Agent: ";
        const start = (std.mem.indexOf(u8, self.raw(), name) orelse return "") + name.len;
        return self.raw()[start .. std.mem.indexOfPos(u8, self.raw(), start, "\r\n") orelse self.len];
    }
};

pub const Server = struct {
    io: std.Io,
    files: []const File,
    listener: std.Io.net.Server,
    port: u16,
    task: std.Io.Future(void) = undefined,
    lock: std.Io.Mutex = .init,
    broken: bool = false,
    requests: [32]Request = undefined,
    count: usize = 0,

    /// The caller keeps the server at this address until stop.
    pub fn start(self: *Server, io: std.Io, files: []const File) !void {
        const address = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
        var listener = try address.listen(io, .{});
        errdefer listener.deinit(io);
        self.* = .{ .io = io, .files = files, .listener = listener, .port = listener.socket.address.getPort() };
        self.task = try io.concurrent(serve, .{self});
    }

    /// Cancels a pending accept, read or write, so no client can delay this. A
    /// connection cut off here leaves the server broken.
    pub fn stop(self: *Server) void {
        self.task.cancel(self.io);
        self.listener.deinit(self.io);
    }

    /// True only when these GETs were the only requests, in this order.
    pub fn exact(self: *Server, wanted: []const []const u8) bool {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        if (self.broken or self.count != wanted.len) return false;
        for (self.requests[0..self.count], wanted) |*request, expected| {
            if (!request.found or !std.mem.startsWith(u8, request.line(), "GET ") or !std.mem.eql(u8, request.target(), expected)) return false;
        }
        return true;
    }

    fn serve(self: *Server) void {
        while (true) {
            const stream = self.listener.accept(self.io) catch |err| {
                if (err != error.Canceled) self.fail();
                return;
            };
            defer stream.close(self.io);
            // One bad connection spoils the evidence, so serving ends with it.
            self.answer(stream) catch return self.fail();
        }
    }

    fn fail(self: *Server) void {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        self.broken = true;
    }

    fn answer(self: *Server, stream: std.Io.net.Stream) !void {
        var input: [2048]u8 = undefined;
        var output: [512]u8 = undefined;
        var reader = stream.reader(self.io, &input);
        var writer = stream.writer(self.io, &output);
        var request: Request = .{};
        var body_len: usize = 0;
        while (true) {
            const line = try reader.interface.takeDelimiterInclusive('\n');
            if (line.len > request.head.len - request.len) return error.RequestTooLarge;
            @memcpy(request.head[request.len..][0..line.len], line);
            request.len += line.len;
            const length = "Content-Length: ";
            if (std.ascii.startsWithIgnoreCase(line, length)) body_len = try std.fmt.parseInt(usize, std.mem.trim(u8, line[length.len..], "\r\n"), 10);
            if (std.mem.eql(u8, line, "\r\n")) break;
        }
        if (body_len > request.head.len - request.len) return error.RequestTooLarge;
        @memcpy(request.head[request.len..][0..body_len], try reader.interface.take(body_len));
        request.len += body_len;
        const found: ?File = for (self.files) |file| {
            if (std.mem.eql(u8, request.target(), file.target) and (file.for_agent == null or std.mem.indexOf(u8, request.agent(), file.for_agent.?) != null)) break file;
        } else null;
        request.found = found != null;
        {
            // Recorded first, so a client that has its answer is counted.
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            if (self.count == self.requests.len) return error.TooManyRequests;
            self.requests[self.count] = request;
            self.count += 1;
        }
        const file = found orelse File{ .target = "", .bytes = "", .status = "404 Not Found" };
        if (file.delay_ms > 0) try std.Io.sleep(self.io, .fromMilliseconds(file.delay_ms), .awake);
        try writer.interface.print("HTTP/1.1 {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nConnection: close\r\n", .{ file.status, file.content_type, file.bytes.len });
        if (file.location) |location| try writer.interface.print("Location: {s}\r\n", .{location});
        for (file.policies) |policy| try writer.interface.print("Content-Security-Policy: {s}\r\n", .{policy});
        try writer.interface.print("{s}\r\n{s}", .{ file.headers, file.bytes });
        try writer.interface.flush();
    }
};
