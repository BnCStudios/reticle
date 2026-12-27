//! A web server on 127.0.0.1 with fixed pages. It answers one request after the other.

const std = @import("std");

const Io = std.Io;

pub const Route = struct { []const u8, []const u8 };

pub const Site = struct {
    gpa: std.mem.Allocator,
    io: Io,
    routes: []const Route,
    listener: Io.net.Server,
    port: u16,
    task: Io.Future(void) = undefined,
    lock: Io.Mutex = .init,
    /// `METHOD target body` of every request, each with a line end.
    seen: std.ArrayList(u8) = .empty,

    /// The caller keeps the site at this address until `stop`.
    pub fn start(self: *Site, gpa: std.mem.Allocator, io: Io, routes: []const Route) !void {
        const address = try Io.net.IpAddress.parse("127.0.0.1", 0);
        var listener = try address.listen(io, .{});
        errdefer listener.deinit(io);
        self.* = .{ .gpa = gpa, .io = io, .routes = routes, .listener = listener, .port = listener.socket.address.getPort() };
        self.task = try io.concurrent(serve, .{self});
    }

    pub fn stop(self: *Site) void {
        self.task.cancel(self.io);
        self.listener.deinit(self.io);
        self.seen.deinit(self.gpa);
    }

    pub fn wasAsked(self: *Site, line: []const u8) bool {
        self.lock.lockUncancelable(self.io);
        defer self.lock.unlock(self.io);
        var lines = std.mem.splitScalar(u8, self.seen.items, '\n');
        while (lines.next()) |known| if (std.mem.eql(u8, known, line)) return true;
        return false;
    }

    pub fn expectAsked(self: *Site, line: []const u8) !void {
        if (self.wasAsked(line)) return;
        std.debug.print("no `{s}` in:\n{s}", .{ line, self.seen.items });
        return error.TestExpectedRequest;
    }

    fn serve(self: *Site) void {
        while (true) {
            const stream = self.listener.accept(self.io) catch return;
            defer stream.close(self.io);
            self.answer(stream) catch |err| if (err == error.Canceled) return;
        }
    }

    fn answer(self: *Site, stream: Io.net.Stream) !void {
        var input: [16 * 1024]u8 = undefined;
        var output: [4096]u8 = undefined;
        var reader = stream.reader(self.io, &input);
        var writer = stream.writer(self.io, &output);
        const first = try reader.interface.takeDelimiterInclusive('\n');
        var words = std.mem.tokenizeScalar(u8, first, ' ');
        var line: std.ArrayList(u8) = .empty;
        defer line.deinit(self.gpa);
        try line.print(self.gpa, "{s} ", .{words.next() orelse return});
        const target = try self.gpa.dupe(u8, words.next() orelse return);
        defer self.gpa.free(target);
        var body_len: usize = 0;
        while (true) {
            const header = try reader.interface.takeDelimiterInclusive('\n');
            if (std.mem.trim(u8, header, "\r\n").len == 0) break;
            if (std.ascii.startsWithIgnoreCase(header, "content-length:")) body_len = try std.fmt.parseInt(usize, std.mem.trim(u8, header["content-length:".len..], " \r\n"), 10);
        }
        if (body_len > input.len) return error.RequestTooLarge;
        try line.print(self.gpa, "{s} {s}\n", .{ target, try reader.interface.take(body_len) });
        {
            self.lock.lockUncancelable(self.io);
            defer self.lock.unlock(self.io);
            try self.seen.appendSlice(self.gpa, line.items);
        }
        const path = target[0 .. std.mem.indexOfScalar(u8, target, '?') orelse target.len];
        const page: ?[]const u8 = for (self.routes) |route| {
            if (std.mem.eql(u8, route[0], path)) break route[1];
        } else null;
        const status: []const u8 = if (page == null) "404 Not Found" else "200 OK";
        const body: []const u8 = page orelse "gone";
        try writer.interface.print("HTTP/1.1 {s}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ status, body.len, body });
        try writer.interface.flush();
    }
};
