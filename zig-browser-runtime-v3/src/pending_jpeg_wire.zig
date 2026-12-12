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
