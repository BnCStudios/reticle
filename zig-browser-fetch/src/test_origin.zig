//! A server for tests that keeps its connections open and counts them, over
//! TCP or TLS 1.3.

const std = @import("std");
const engine = @import("tls_engine");
const certificate = @import("test_certificate.zig");

const io = std.testing.io;
const gpa = std.testing.allocator;
const net = std.Io.net;

pub const Origin = struct {
    server: net.Server,
    /// Answers one request, given with its body.
    answer: *const fn (request: []const u8, out: *std.Io.Writer) std.Io.Writer.Error!void,
    identity: ?*const certificate.Certificate = null,
    accepted: std.atomic.Value(usize) = .init(0),
    answered: std.atomic.Value(usize) = .init(0),
    task: std.Io.Future(void) = undefined,

    pub fn start(self: *Origin, identity: ?*const certificate.Certificate, answer: @FieldType(Origin, "answer")) !void {
        const any: net.IpAddress = .{ .ip4 = .loopback(0) };
        self.* = .{ .server = try any.listen(io, .{}), .answer = answer, .identity = identity };
        errdefer self.server.deinit(io);
        self.task = try io.concurrent(run, .{self});
    }

    pub fn stop(self: *Origin) void {
        self.task.cancel(io);
        self.server.deinit(io);
    }

    pub fn url(self: *const Origin, buf: []u8, host: []const u8, path: []const u8) []const u8 {
        const scheme = if (self.identity == null) "http" else "https";
        return std.fmt.bufPrint(buf, "{s}://{s}:{d}{s}", .{ scheme, host, self.server.socket.address.getPort(), path }) catch unreachable;
    }

    pub fn expectCounts(self: *const Origin, requests: usize, connections: usize) !void {
        try std.testing.expectEqual(requests, self.answered.load(.acquire));
        try std.testing.expectEqual(connections, self.accepted.load(.acquire));
    }

    fn run(self: *Origin) void {
        var group: std.Io.Group = .init;
        defer group.cancel(io);
        while (true) {
            const stream = self.server.accept(io) catch return;
            _ = self.accepted.fetchAdd(1, .acq_rel);
            group.concurrent(io, serve, .{ self, stream }) catch stream.close(io);
        }
    }

    fn serve(self: *Origin, stream: net.Stream) std.Io.Cancelable!void {
        defer stream.close(io);
        var peer: Peer = undefined;
        // A client that refuses the certificate ends here too.
        peer.converse(self, stream) catch |err| if (err == error.Canceled) return error.Canceled;
    }
};

const Peer = struct {
    in: [4096]u8,
    reader: net.Stream.Reader,
    writer: net.Stream.Writer,
    tls: ?engine.Connection,

    fn converse(self: *Peer, origin: *Origin, stream: net.Stream) !void {
        self.reader = stream.reader(io, &self.in);
        self.writer = stream.writer(io, &.{});
        self.tls = null;
        const identity = origin.identity orelse return self.exchange(origin);

        const chain = [_][]const u8{identity.der()};
        const credential: engine.Credential = .{ .chain = &chain, .key_type = .ecdsa_p256, .ptr = @constCast(identity), .signFn = certificate.signHook };
        const config: engine.Config = .{
            .role = .server,
            .hooks = .{ .ptr = self, .randomFn = random, .nowMsFn = nowMs, .sealTicketFn = sealTicket },
            .credential = &credential,
        };
        self.tls = @as(engine.Connection, undefined);
        const tls = &self.tls.?;
        try tls.init(gpa, &config);
        defer tls.deinit();
        while (true) switch (try tls.handshake()) {
            .complete => break,
            .want_read => try self.fill(),
            .want_write => try self.drain(),
        };
        // The tickets go out before the first response, as OpenSSL sends them.
        try self.drain();
        return self.exchange(origin);
    }

    fn exchange(self: *Peer, origin: *Origin) !void {
        var request: [4096]u8 = undefined;
        while (true) {
            var len: usize = 0;
            while (std.mem.indexOf(u8, request[0..len], "\r\n\r\n") == null) {
                const n = try self.read(request[len..]);
                if (n == 0) return;
                len += n;
            }
            const head_len = std.mem.indexOf(u8, request[0..len], "\r\n\r\n").? + 4;
            while (len < head_len + bodyLength(request[0..head_len])) len += try self.read(request[len..]);
            var response: std.Io.Writer.Allocating = .init(gpa);
            defer response.deinit();
            _ = origin.answered.fetchAdd(1, .acq_rel);
            try origin.answer(request[0..len], &response.writer);
            try self.writeAll(response.written());
        }
    }

    fn bodyLength(head: []const u8) usize {
        const name = "Content-Length: ";
        const start = (std.mem.indexOf(u8, head, name) orelse return 0) + name.len;
        return std.fmt.parseInt(usize, head[start..std.mem.indexOfPos(u8, head, start, "\r\n").?], 10) catch 0;
    }

    fn read(self: *Peer, out: []u8) !usize {
        if (self.tls) |*tls| while (true) switch (try tls.read(out)) {
            .bytes => |n| return n,
            .closed => return 0,
            .want_read => try self.fill(),
            .want_write => try self.drain(),
        };
        return self.reader.interface.readSliceShort(out[0..1]);
    }

    fn writeAll(self: *Peer, bytes: []const u8) !void {
        const tls = if (self.tls) |*tls| tls else return self.writer.interface.writeAll(bytes);
        var rest = bytes;
        while (rest.len != 0) {
            switch (try tls.write(rest)) {
                .bytes => |n| rest = rest[n..],
                .want_read => return error.Unexpected,
                .want_write => {},
            }
            try self.drain();
        }
    }

    fn fill(self: *Peer) !void {
        const tls = &self.tls.?;
        const room = tls.inputBuffer();
        try self.reader.interface.readSliceAll(room);
        tls.inputCommit(room.len);
    }

    fn drain(self: *Peer) !void {
        const tls = &self.tls.?;
        try self.writer.interface.writeAll(tls.output());
        tls.outputConsume(tls.output().len);
    }

    fn random(_: *anyopaque, out: []u8) void {
        io.random(out);
    }

    fn nowMs(_: *anyopaque) i64 {
        return std.Io.Clock.real.now(io).toMilliseconds();
    }

    /// Never opened again: the client only has to live with getting it.
    fn sealTicket(_: *anyopaque, plaintext: []const u8, out: []u8) ?usize {
        @memset(out[0..plaintext.len], 0x5a);
        return plaintext.len;
    }
};
