//! Serves the three pinned search fixture files on 127.0.0.1 and keeps the
//! exact bytes of every request it receives.
const std = @import("std");

pub const result_target = "/results?q=cafe+%26+tea%2B%3F&go=search";
pub const expected_targets = [_][]const u8{
    "/start",      "/theme.css",
    result_target, "/theme.css",
    "/start",      "/theme.css",
    result_target, "/theme.css",
};

const File = struct { target: []const u8, mime: []const u8, bytes: []const u8, sha256: []const u8 };
const files = [_]File{
    .{ .target = "/start", .mime = "text/html; charset=utf-8", .bytes = @embedFile("named.html"), .sha256 = "6376b1f909c6b5d210d49f697e5092e5d87c6c2f407ec4426657ba8fb35c9a4a" },
    .{ .target = result_target, .mime = "text/html; charset=utf-8", .bytes = @embedFile("results.html"), .sha256 = "c70f05e6c76e11f02b05e403e7a28015de5e8eb4dbbdd5fcbaccd75bdf4c26f9" },
    .{ .target = "/theme.css", .mime = "text/css; charset=utf-8", .bytes = @embedFile("theme.css"), .sha256 = "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792" },
};

pub const Request = struct {
    head: [2048]u8 = undefined,
    len: usize = 0,
    status: u16 = 400,

    pub fn raw(self: *const Request) []const u8 {
        return self.head[0..self.len];
    }

    pub fn line(self: *const Request) []const u8 {
        return self.head[0 .. std.mem.indexOf(u8, self.raw(), "\r\n") orelse self.len];
    }

    fn target(self: *const Request) ?[]const u8 {
        const first = self.line();
        const tail = " HTTP/1.1";
        if (!std.mem.startsWith(u8, first, "GET ") or !std.mem.endsWith(u8, first, tail) or
            first.len <= 4 + tail.len) return null;
        return first[4 .. first.len - tail.len];
    }
};

pub const Server = struct {
    io: std.Io,
    listener: std.Io.net.Server,
    port: u16,
    task: std.Io.Future(void) = undefined,
    lock: std.Io.Mutex = .init,
    broken: bool = false,
    requests: [16]Request = undefined,
    count: usize = 0,

    /// The caller keeps the server at this address until stop.
    pub fn start(self: *Server, io: std.Io) !void {
        for (files) |file| {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(file.bytes, &digest, .{});
            if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), file.sha256)) return error.FixtureDigest;
        }
        const address = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
        var listener = try address.listen(io, .{});
        errdefer listener.deinit(io);
        self.* = .{ .io = io, .listener = listener, .port = listener.socket.address.getPort() };
        self.task = try io.concurrent(serve, .{self});
    }

    /// Cancels a pending accept, read or write, so no client can delay this. A
    /// connection cut off here leaves the server broken.
    pub fn stop(self: *Server) void {
        self.task.cancel(self.io);
        self.listener.deinit(self.io);
    }

    pub fn seen(self: *Server) usize {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        return self.count;
    }

    /// True only for the first `count` GETs of the search journey, in order.
    pub fn exact(self: *Server, count: usize) bool {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        if (self.broken or self.count != count or count > expected_targets.len) return false;
        for (self.requests[0..count], expected_targets[0..count]) |*request, wanted| {
            const target = request.target() orelse return false;
            if (request.status != 200 or !std.mem.eql(u8, target, wanted)) return false;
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
        while (true) {
            const line = try reader.interface.takeDelimiterInclusive('\n');
            if (line.len > request.head.len - request.len) return error.RequestTooLarge;
            @memcpy(request.head[request.len..][0..line.len], line);
            request.len += line.len;
            if (std.mem.eql(u8, line, "\r\n")) break;
        }
        const file: ?*const File = for (&files) |*file| {
            if (request.target()) |target| if (std.mem.eql(u8, target, file.target)) break file;
        } else null;
        request.status = if (file == null) 404 else 200;
        {
            // Recorded first, so a client that has its answer is counted.
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            if (self.count == self.requests.len) return error.TooManyRequests;
            self.requests[self.count] = request;
            self.count += 1;
        }
        const body = if (file) |found| found.bytes else "";
        try writer.interface.print("HTTP/1.1 {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{
            if (file == null) "404 Not Found" else "200 OK",
            if (file) |found| found.mime else "text/plain",
            body.len,
        });
        try writer.interface.writeAll(body);
        try writer.interface.flush();
    }
};

/// Compares two whole requests. Only the port in the Host header may differ,
/// because each run has its own server.
pub fn sameRequest(a: []const u8, a_port: u16, b: []const u8, b_port: u16) bool {
    const left = splitAtPort(a, a_port) orelse return false;
    const right = splitAtPort(b, b_port) orelse return false;
    return std.mem.eql(u8, left[0], right[0]) and std.mem.eql(u8, left[1], right[1]);
}

fn splitAtPort(raw: []const u8, port: u16) ?[2][]const u8 {
    var buffer: [40]u8 = undefined;
    const host = std.fmt.bufPrint(&buffer, "\r\nHost: 127.0.0.1:{d}\r\n", .{port}) catch unreachable;
    const at = std.mem.indexOf(u8, raw, host) orelse return null;
    return .{ raw[0 .. at + "\r\nHost: 127.0.0.1:".len], raw[at + host.len - 2 ..] };
}
