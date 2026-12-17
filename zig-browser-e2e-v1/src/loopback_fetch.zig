const std = @import("std");
const assert = std.debug.assert;
const sluice_client = @import("sluice_client");
const sluice_core_io = @import("sluice_core_io");
const sluice_http_wire = @import("sluice_http_wire");

pub const max_body_capacity: usize = 32 * 1024;
pub const max_path_bytes: usize = 256;
pub const wire_scratch_bytes: usize = 4096;
pub const resp_buf_bytes: usize = max_body_capacity + 8192;

pub const FetchBounds = struct {
    max_redirects: u8 = 4,
    max_body_bytes: usize = max_body_capacity,
    read_timeout_ms: u32 = 2_000,
    write_timeout_ms: u32 = 2_000,
    total_timeout_ms: u32 = 5_000,

    pub fn assertInvariants(self: *const FetchBounds) void {
        assert(self.max_redirects <= 8);
        assert(self.max_body_bytes > 0 and self.max_body_bytes <= max_body_capacity);
        assert(self.read_timeout_ms > 0);
        assert(self.write_timeout_ms > 0);
        assert(self.total_timeout_ms > 0);
    }
};

pub const FetchResult = struct {
    final_status: u16 = 0,
    redirects_followed: u8 = 0,
    body_len: usize = 0,
    final_path_len: usize = 0,
    final_path: [max_path_bytes]u8 = @splat(0),
    body: [max_body_capacity]u8 = undefined,

    pub fn bodySlice(self: *const FetchResult) []const u8 {
        return self.body[0..self.body_len];
    }

    pub fn pathSlice(self: *const FetchResult) []const u8 {
        return self.final_path[0..self.final_path_len];
    }

    pub fn assertInvariants(self: *const FetchResult) void {
        assert(self.final_status >= 100 and self.final_status <= 599);
        assert(self.body_len <= max_body_capacity);
        assert(self.final_path_len > 0 and self.final_path_len <= max_path_bytes);
        assert(self.final_path[0] == '/');
    }
};

fn isRedirectStatus(status: u16) bool {
    return status == 301 or status == 302 or status == 303 or status == 307 or status == 308;
}

pub fn fetchLoopback(
    io: std.Io,
    port: u16,
    initial_path: []const u8,
    bounds: FetchBounds,
    out: *FetchResult,
) !void {
    bounds.assertInvariants();
    if (port == 0) return error.InvalidPort;
    if (initial_path.len == 0 or initial_path.len > max_path_bytes or initial_path[0] != '/') {
        return error.InvalidPath;
    }

    var current_path: [max_path_bytes]u8 = @splat(0);
    @memcpy(current_path[0..initial_path.len], initial_path);
    var current_path_len: usize = initial_path.len;

    var host_buf: [32]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    const addr: sluice_core_io.Address = .{
        .ip_v4 = .{ 127, 0, 0, 1 },
        .port = port,
    };

    var wire_scratch: [wire_scratch_bytes]u8 = undefined;
    var resp_buf: [resp_buf_bytes]u8 = undefined;

    var redirects: u8 = 0;
    while (true) {
        const resp = try sluice_client.requestHttp1(
            io,
            addr,
            .{
                .method = .GET,
                .path = current_path[0..current_path_len],
                .host = host,
                .ssrf_policy = .{ .allow_loopback = true },
                .enforce_ssrf = true,
                .read_timeout_ms = bounds.read_timeout_ms,
                .write_timeout_ms = bounds.write_timeout_ms,
                .total_timeout_ms = bounds.total_timeout_ms,
                .max_body_bytes = bounds.max_body_bytes,
                .keep_alive = false,
            },
            &wire_scratch,
            &resp_buf,
        );

        if (isRedirectStatus(resp.status)) {
            if (redirects >= bounds.max_redirects) return error.TooManyRedirects;
            const loc = resp.getHeader("location") orelse return error.MissingRedirectLocation;
            if (loc.len == 0 or loc.len > max_path_bytes or loc[0] != '/') {
                return error.CrossOriginRedirect;
            }
            @memcpy(current_path[0..loc.len], loc);
            current_path_len = loc.len;
            redirects += 1;
            continue;
        }

        if (resp.body.len > bounds.max_body_bytes or resp.body.len > max_body_capacity) {
            return error.ResponseBodyTooLarge;
        }

        out.final_status = resp.status;
        out.redirects_followed = redirects;
        out.final_path_len = current_path_len;
        @memcpy(out.final_path[0..current_path_len], current_path[0..current_path_len]);
        out.body_len = resp.body.len;
        @memcpy(out.body[0..resp.body.len], resp.body);
        out.assertInvariants();
        return;
    }
}

test "sluice ssrf policy blocks loopback by default and allows opt-in" {
    const lo: sluice_client.IpAddr = .{ .v4 = .{ 127, 0, 0, 1 } };
    try std.testing.expect(sluice_client.isSsrfBlocked(lo));
    try std.testing.expect(!sluice_client.isSsrfBlockedWithPolicy(lo, .{ .allow_loopback = true }));

    var req_buf: [256]u8 = undefined;
    const encoded = try sluice_http_wire.encodeHttp1Request(.{
        .method = .GET,
        .path = "/health",
        .host = "127.0.0.1:8080",
    }, &req_buf);
    try std.testing.expect(std.mem.startsWith(u8, encoded, "GET /health HTTP/1.1\r\n"));
}
