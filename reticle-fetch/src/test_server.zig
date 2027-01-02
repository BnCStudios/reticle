//! A server for tests that answers one request on each connection.

const std = @import("std");

pub const TestServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    port: u16,
    handler: *const fn (req: []const u8, writer: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void,
    max_requests: usize,
    stop: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,
    request_buffer: ?[]u8 = null,

    pub fn start(
        io: std.Io,
        handler: *const fn (req: []const u8, writer: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void,
        max_requests: usize,
    ) !TestServer {
        const bind_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
        const srv = try bind_addr.listen(io, .{ .reuse_address = true });
        return .{
            .server = srv,
            .io = io,
            .port = srv.socket.address.getPort(),
            .handler = handler,
            .max_requests = max_requests,
        };
    }

    pub fn spawn(self: *TestServer) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    pub fn finish(self: *TestServer) void {
        self.stop.store(true, .release);
        // Unblock any pending accept() on the server thread before joining.
        const wake_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(self.port) };
        if (wake_addr.connect(self.io, .{ .mode = .stream })) |s| {
            var stream = s;
            stream.close(self.io);
        } else |_| {}

        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
        self.server.deinit(self.io);
    }

    fn run(self: *TestServer) void {
        var served: usize = 0;
        while (served < self.max_requests and !self.stop.load(.acquire)) : (served += 1) {
            var stream = self.server.accept(self.io) catch return;
            defer stream.close(self.io);
            if (self.stop.load(.acquire)) return;

            var rbuf: [4096]u8 = undefined;
            var wbuf: [16384]u8 = undefined;
            var reader = stream.reader(self.io, &rbuf);
            var writer = stream.writer(self.io, &wbuf);

            var small: [4096]u8 = undefined;
            const req_bytes = self.request_buffer orelse &small;
            var req_len: usize = 0;
            while (req_len < req_bytes.len) {
                const n = readSome(&reader.interface, req_bytes[req_len..]) catch break;
                if (n == 0) break;
                req_len += n;
                if (self.request_buffer != null) {
                    // Large GETs have no body. Scan each chunk once, including a split delimiter.
                    if (std.mem.indexOf(u8, req_bytes[req_len - n -| 3..req_len], "\r\n\r\n") != null) break;
                } else if (isWhole(req_bytes[0..req_len])) break;
            }
            if (req_len == 0 or self.stop.load(.acquire)) continue;
            self.handler(req_bytes[0..req_len], &writer.interface, &self.stop);
            writer.interface.flush() catch {};
        }
    }
};

/// Whether the head and its body are there. A connection that is closed with
/// input unread is reset on Windows, and the answer can be lost with it.
fn isWhole(request: []const u8) bool {
    const end = (std.mem.indexOf(u8, request, "\r\n\r\n") orelse return false) + 4;
    const name = "\r\nContent-Length: ";
    const start = (std.mem.indexOf(u8, request[0..end], name) orelse return true) + name.len;
    const length = std.fmt.parseInt(usize, request[start..std.mem.indexOfPos(u8, request, start, "\r\n").?], 10) catch return true;
    return request.len - end >= length;
}

fn readSome(r: *std.Io.Reader, dst: []u8) !usize {
    if (r.bufferedLen() == 0) r.fillMore() catch |err| return if (err == error.EndOfStream) 0 else err;
    const n = @min(r.bufferedLen(), dst.len);
    @memcpy(dst[0..n], r.buffered()[0..n]);
    r.toss(n);
    return n;
}
