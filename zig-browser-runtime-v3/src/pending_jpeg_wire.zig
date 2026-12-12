//! One client-budgeted loopback exchange with a synchronous ownership
//! sample after the GET has actually been written. No detached task,
//! autonomous redirect, retry, connection reuse or response fabrication.
const std = @import("std");
const client = @import("client");
const wire = @import("http_wire");
const core = @import("core_io");

pub const Sample = struct { taken_ns: i96 };
pub const OnPending = struct {
    ctx: *anyopaque,
    publish: *const fn (*anyopaque, Sample) anyerror!void,
};

const Tap = struct {
    inner: client.Transport,
    io: std.Io,
    callback: OnPending,
    first: ?u8 = null,
    sent: bool = false,

    fn write(raw: *anyopaque, bytes: []const u8) !void {
        const self: *Tap = @ptrCast(@alignCast(raw));
        if (self.sent or bytes.len == 0) return error.UnprovedPendingResponsiveRequest;
        try self.inner.writeAllFn(self.inner.ctx, bytes);
        self.sent = true;

        // Sample only after successful transmission. A first byte or EOF
        // suppresses provisional publication and is retained for the same
        // ordinary Sluice framing and digest checks (never a second GET).
        var first: [1]u8 = undefined;
        if (try self.inner.readAvailableFn.?(self.inner.ctx, &first)) |readable| {
            if (readable == 0) return error.EndOfStream;
            self.first = first[0];
            return;
        }
        try self.callback.publish(self.callback.ctx, .{ .taken_ns = std.Io.Clock.awake.now(self.io).nanoseconds });
    }

    fn read(raw: *anyopaque, out: []u8) !usize {
        const self: *Tap = @ptrCast(@alignCast(raw));
        if (!self.sent or out.len == 0) return error.UnprovedPendingResponsiveRequest;
        if (self.first) |byte| {
            out[0] = byte;
            self.first = null;
            return 1;
        }
        return self.inner.readFn(self.inner.ctx, out);
    }

    fn active(raw: *anyopaque) !void {
        const self: *Tap = @ptrCast(@alignCast(raw));
        try self.inner.checkActiveFn.?(self.inner.ctx);
    }
};

pub const Result = struct { status: u16, streamed_bytes: ?u64 };
pub fn capture(
    io: std.Io,
    port: u16,
    path: []const u8,
    body_cap: usize,
    sink: client.ResponseSink,
    pending: OnPending,
    limits: struct { per_operation_ms: u32, idle_ms: u32, total_ms: u32 },
) !Result {
    const address: core.Address = .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port };
    const policy: client.SsrfPolicy = .{ .allow_loopback = true };
    if (client.isSsrfBlockedWithPolicy(.{ .v4 = address.ip_v4 }, policy)) return error.SsrfBlocked;
    const deadline = std.Io.Clock.awake.now(io).nanoseconds + @as(i96, limits.total_ms) * std.time.ns_per_ms;
    var stream = try core.os_driver.TcpStream.connectBounded(io, address, deadline, null);
    defer stream.close(io);
    stream.setTimeouts(limits.per_operation_ms, limits.per_operation_ms);

    var host_storage: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_storage, "127.0.0.1:{d}", .{port});
    var encoded: [1024]u8 = undefined;
    var response_header: [wire.header_bytes_max]u8 = undefined;
    const request: client.RequestOptions = .{
        .method = .GET,
        .path = path,
        .host = host,
        // No byte grant for the generic unresolved observation. A
        // positive replay still requires the same pinned JPEG sink.
        .headers = &.{.{ .name = "Accept", .value = if (body_cap == 0) "image/*" else "image/jpeg" }},
        .ssrf_policy = policy,
        .enforce_ssrf = true,
        .read_timeout_ms = limits.per_operation_ms,
        .write_timeout_ms = limits.per_operation_ms,
        .total_timeout_ms = limits.total_ms,
        .idle_timeout_ms = limits.idle_ms,
        .max_body_bytes = body_cap,
        .keep_alive = false,
        .response_sink = sink,
    };
    var tcp = client.TcpTransport.init(io, &stream, request);
    // Use the original pre-dial deadline; the pause does not reset it.
    tcp.deadline_ns = deadline;
    var tap: Tap = .{ .inner = tcp.transport(), .io = io, .callback = pending };
    const response = try client.executeOnTransport(.{
        .ctx = &tap,
        .writeAllFn = Tap.write,
        .readFn = Tap.read,
        .checkActiveFn = Tap.active,
    }, request, &encoded, &response_header);
    // The parsed head borrows the scratch above; only scalars survive.
    try Tap.active(&tap);
    return .{ .status = response.status, .streamed_bytes = response.streamed_bytes };
}

const builtin = @import("builtin");

/// The group transport is split at the successful bounded request write.
/// It owns the only live socket; all reads resume through the same native
/// Sluice framing/sink. Receipt re-encoding below verifies the old request
/// and does not transmit another request.
pub const Lease = struct {
    stream: core.os_driver.TcpStream,
    io: std.Io,
    port: u16,
    // The caller can pass an inline array of a transient Request copy.
    // Re-encode against this Lease-owned path, never borrowed stack bytes.
    path_bytes: [512]u8 = undefined,
    path_len: u16,
    limit_bytes: usize,
    limits: Limits,
    deadline: i96,
    sent_at: i96,
    outbound_digest: [32]u8,
    finished: bool = false,
    pub const Limits = struct { per_operation_ms: u32, idle_ms: u32, total_ms: u32 };

    fn options(self: *const Lease, host: []const u8, sink: ?client.ResponseSink) client.RequestOptions {
        return .{
            .method = .GET,
            .path = self.path_bytes[0..self.path_len],
            .host = host,
            .headers = if (self.limit_bytes == 0) &.{.{ .name = "Accept", .value = "image/*" }} else &.{.{ .name = "Accept", .value = "image/jpeg" }},
            .ssrf_policy = .{ .allow_loopback = true },
            .enforce_ssrf = true,
            .read_timeout_ms = self.limits.per_operation_ms,
            .write_timeout_ms = self.limits.per_operation_ms,
            .total_timeout_ms = self.limits.total_ms,
            .idle_timeout_ms = self.limits.idle_ms,
            .max_body_bytes = self.limit_bytes,
            .keep_alive = false,
            .response_sink = sink,
        };
    }

    pub fn begin(io: std.Io, port: u16, path: []const u8, limit_bytes: usize, limits: Limits, group_deadline: i96) !Lease {
        if (comptime builtin.os.tag != .linux) return error.UnsupportedResponsiveBatchObservation;
        if (path.len == 0 or path.len > 512) return error.UnprovedPendingResponsiveRequest;
        const address: core.Address = .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port };
        const policy: client.SsrfPolicy = .{ .allow_loopback = true };
        if (client.isSsrfBlockedWithPolicy(.{ .v4 = address.ip_v4 }, policy)) return error.SsrfBlocked;
        const now = std.Io.Clock.awake.now(io).nanoseconds;
        const deadline = @min(group_deadline, now + @as(i96, limits.total_ms) * std.time.ns_per_ms);
        if (now >= deadline) return error.ReadTimeout;
        var lease: Lease = .{
            .stream = try core.os_driver.TcpStream.connectBounded(io, address, deadline, null),
            .io = io,
            .port = port,
            .path_len = @intCast(path.len),
            .limit_bytes = limit_bytes,
            .limits = limits,
            .deadline = deadline,
            .sent_at = undefined,
            .outbound_digest = undefined,
        };
        errdefer lease.close();
        @memcpy(lease.path_bytes[0..lease.path_len], path);
        lease.stream.setTimeouts(limits.per_operation_ms, limits.per_operation_ms);
        var host_storage: [21]u8 = undefined;
        const host = try std.fmt.bufPrint(&host_storage, "127.0.0.1:{d}", .{port});
        const opts = lease.options(host, null);
        var scratch: [1024]u8 = undefined;
        defer std.crypto.secureZero(u8, &scratch);
        const request = try client.encodeHttp1Request(.{ .method = .GET, .path = opts.path, .host = opts.host, .headers = opts.headers, .body = "", .keep_alive = false }, &scratch);
        var tcp = client.TcpTransport.init(io, &lease.stream, opts);
        tcp.deadline_ns = deadline;
        const tx = tcp.transport();
        try tx.writeAllFn(tx.ctx, request);
        lease.sent_at = std.Io.Clock.awake.now(io).nanoseconds;
        std.crypto.hash.sha2.Sha256.hash(request, &lease.outbound_digest, .{});
        return lease;
    }

    /// Confirms a successful copied HTTP request write for a zero-read
    /// opaque lease at the enclosing shared observation boundary.
    pub fn opaqueWrittenRequest(self: *const Lease, path: []const u8, by: i96) ![32]u8 {
        if (self.finished or self.limit_bytes != 0 or self.sent_at > by or by >= self.notPast() or
            !std.mem.eql(u8, self.path_bytes[0..self.path_len], path))
            return error.UnprovedResponsiveBatchObservation;
        return self.outbound_digest;
    }

    pub fn close(self: *Lease) void {
        self.stream.close(self.io);
    }

    fn notPast(self: *const Lease) i96 {
        return @min(self.deadline, self.sent_at + @as(i96, self.limits.idle_ms) * std.time.ns_per_ms);
    }

    pub const Readiness = struct { start_ns: i96, end_ns: i96, ready: bool, expired: bool };

    /// One readiness call over the exact fd set. Do not substitute N
    /// separate would-block probes, nor interpret interrupted/errored poll
    /// as empty readiness. This is a bounded observation interval, not
    /// a promise that no socket changes during JSON presentation.
    pub fn setReadiness(io: std.Io, leases: []const Lease, wait: bool) !Readiness {
        if (comptime builtin.os.tag != .linux) return error.UnsupportedResponsiveBatchObservation;
        if (leases.len < 2 or leases.len > 12) return error.UnprovedPendingResponsiveRequest;
        var fds: [12]std.posix.pollfd = undefined;
        var limit: i96 = std.math.maxInt(i96);
        for (leases, fds[0..leases.len]) |*item, *fd| {
            if (item.finished) return error.UnprovedPendingResponsiveRequest;
            fd.* = .{ .fd = item.stream.handle(), .events = std.posix.POLL.IN, .revents = 0 };
            limit = @min(limit, item.notPast());
        }
        const started = std.Io.Clock.awake.now(io).nanoseconds;
        if (started >= limit) return .{ .start_ns = started, .end_ns = started, .ready = false, .expired = true };
        const ms: i32 = if (wait) @intCast(@divTrunc(limit - started + std.time.ns_per_ms - 1, std.time.ns_per_ms)) else 0;
        const rc = std.posix.system.poll(&fds, @intCast(leases.len), ms);
        if (std.posix.errno(rc) != .SUCCESS) return error.UnprovedResponsiveBatchObservation;
        const ended = std.Io.Clock.awake.now(io).nanoseconds;
        var ready = false;
        for (fds[0..leases.len]) |fd| {
            if ((fd.revents & (std.posix.POLL.ERR | std.posix.POLL.NVAL)) != 0)
                return error.UnprovedResponsiveBatchObservation;
            ready = ready or (fd.revents & (std.posix.POLL.IN | std.posix.POLL.HUP)) != 0;
        }
        return .{ .start_ns = started, .end_ns = ended, .ready = ready, .expired = ended >= limit };
    }

    const Continue = struct {
        wire: client.Transport,
        expected: [32]u8,
        consumed: bool = false,

        fn acceptEncoded(raw: *anyopaque, encoded: []const u8) !void {
            const self: *Continue = @ptrCast(@alignCast(raw));
            if (self.consumed) return error.UnprovedResponsiveBatchObservation;
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(encoded, &digest, .{});
            if (!std.mem.eql(u8, &digest, &self.expected)) return error.UnprovedResponsiveBatchObservation;
            self.consumed = true;
        }

        fn read(raw: *anyopaque, buf: []u8) !usize {
            const self: *Continue = @ptrCast(@alignCast(raw));
            if (!self.consumed) return error.UnprovedResponsiveBatchObservation;
            return self.wire.readFn(self.wire.ctx, buf);
        }
        fn active(raw: *anyopaque) !void {
            const self: *Continue = @ptrCast(@alignCast(raw));
            try self.wire.checkActiveFn.?(self.wire.ctx);
        }
    };

    pub fn receive(self: *Lease, sink: client.ResponseSink) !Result {
        if (self.finished) return error.UnprovedResponsiveBatchObservation;
        self.finished = true;
        var host_storage: [21]u8 = undefined;
        const host = try std.fmt.bufPrint(&host_storage, "127.0.0.1:{d}", .{self.port});
        const opts = self.options(host, sink);
        var tcp = client.TcpTransport.init(self.io, &self.stream, opts);
        tcp.deadline_ns = self.deadline;
        tcp.idle_deadline_ns = self.notPast();
        var resume_rx: Continue = .{ .wire = tcp.transport(), .expected = self.outbound_digest };
        var encoded: [1024]u8 = undefined;
        var head: [wire.header_bytes_max]u8 = undefined;
        const received = try client.executeOnTransport(.{
            .ctx = &resume_rx,
            .writeAllFn = Continue.acceptEncoded,
            .readFn = Continue.read,
            .checkActiveFn = Continue.active,
        }, opts, &encoded, &head);
        if (!resume_rx.consumed) return error.UnprovedResponsiveBatchObservation;
        try Continue.active(&resume_rx);
        return .{ .status = received.status, .streamed_bytes = received.streamed_bytes };
    }
};

test "common set rejects a response between sends, then observes a true post-sample arrival" {
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    const io = std.testing.io;
    const limits: Lease.Limits = .{ .per_operation_ms = 600, .idle_ms = 600, .total_ms = 900 };
    for ([_]bool{ true, false }) |early| {
        var listener = try core.os_driver.TcpListener.bind(io, .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = 0 }, 2);
        defer listener.close(io);
        const deadline = std.Io.Clock.awake.now(io).nanoseconds + 900 * std.time.ns_per_ms;
        var sockets: [2]Lease = undefined;
        var request_scratch = "/first.jpg".*;
        sockets[0] = try Lease.begin(io, listener.bound_addr.port, request_scratch[0..], 0, limits, deadline);
        defer sockets[0].close();
        @memcpy(request_scratch[0..], "/other.jpg");
        try std.testing.expectEqualStrings("/first.jpg", sockets[0].options("localhost", null).path);
        var peer = try listener.accept(io);
        defer peer.close(io);
        if (early) try peer.writeAll(io, "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
        // This receipt is deliberately between completed GET writes,
        // before either socket enters the one shared observation.
        sockets[1] = try Lease.begin(io, listener.bound_addr.port, "/second.jpg", 0, limits, deadline);
        defer sockets[1].close();
        var peer_b = try listener.accept(io);
        defer peer_b.close(io);
        const group = try Lease.setReadiness(io, &sockets, false);
        try std.testing.expectEqual(early, group.ready);
        try std.testing.expect(!group.expired and group.end_ns >= group.start_ns);
        if (!early) {
            // Socket B arrives first although A is first in DOM/request order.
            try peer_b.writeAll(io, "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
            const revokes = try Lease.setReadiness(io, &sockets, true);
            try std.testing.expect(revokes.ready and !revokes.expired and revokes.start_ns >= group.end_ns);
        }
    }
}
