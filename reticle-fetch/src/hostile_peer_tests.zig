const std = @import("std");
const storage = @import("storage");
const request = @import("request.zig");
const redirect = @import("redirect.zig");
const fetch = @import("client.zig").fetch;
const ParsedUrl = @import("request_url.zig").ParsedUrl;

test "redirect transition enforces cross-origin credential stripping, scheme downgrade, and method rules" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const start = try ParsedUrl.parse(arena, "https://auth.example.com/login");

    // Cross-origin redirect strips Authorization and Cookie
    const cross = try redirect.evaluateRedirectTransition(arena, &start, 302, "https://cdn.other.org/next", .POST, true);
    try std.testing.expect(cross.cross_origin);
    try std.testing.expect(cross.strip_authorization);
    try std.testing.expect(cross.strip_cookie);
    try std.testing.expectEqual(request.Method.GET, cross.next_method);
    try std.testing.expect(!cross.keep_body);

    // Same-origin 307 preserves method, body, and credentials
    const same = try redirect.evaluateRedirectTransition(arena, &start, 307, "/step2", .POST, true);
    try std.testing.expect(!same.cross_origin);
    try std.testing.expect(!same.strip_authorization);
    try std.testing.expect(!same.strip_cookie);
    try std.testing.expectEqual(request.Method.POST, same.next_method);
    try std.testing.expect(same.keep_body);

    // HTTPS -> HTTP scheme downgrade blocked when enabled
    try std.testing.expectError(
        error.SchemeDowngradeBlocked,
        redirect.evaluateRedirectTransition(arena, &start, 302, "http://auth.example.com/insecure", .GET, true),
    );
}

// Live loopback integration test for redirect loop detection, cross-origin Authorization/Cookie
// stripping, header count flood rejection, and strict TE+CL rejection.
const LoopbackFixture = struct {
    server: std.Io.net.Server,
    port: u16,
    saw_auth_on_target: std.atomic.Value(bool) = .init(false),
    saw_cookie_on_target: std.atomic.Value(bool) = .init(false),

    fn start(io: std.Io) !LoopbackFixture {
        const bind_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
        const server = try bind_addr.listen(io, .{ .reuse_address = true });
        return .{
            .server = server,
            .port = server.socket.address.getPort(),
        };
    }

    fn serve(self: *LoopbackFixture, io: std.Io, max_conns: usize, cross_port: u16) void {
        var handled: usize = 0;
        while (handled < max_conns) : (handled += 1) {
            var stream = self.server.accept(io) catch break;
            defer stream.close(io);
            var rbuf: [2048]u8 = undefined;
            var wbuf: [4096]u8 = undefined;
            var r = stream.reader(io, &rbuf);
            var w = stream.writer(io, &wbuf);

            var req_buf: [2048]u8 = undefined;
            var req_len: usize = 0;
            while (req_len < req_buf.len) {
                r.interface.fillMore() catch break;
                const avail = r.interface.buffered();
                const n = @min(avail.len, req_buf.len - req_len);
                @memcpy(req_buf[req_len .. req_len + n], avail[0..n]);
                r.interface.toss(n);
                req_len += n;
                if (std.mem.indexOf(u8, req_buf[0..req_len], "\r\n\r\n") != null) break;
            }
            const req = req_buf[0..req_len];

            if (std.mem.startsWith(u8, req, "GET /loop-a ")) {
                w.interface.writeAll("HTTP/1.1 302 Found\r\nLocation: /loop-b\r\nConnection: close\r\n\r\n") catch {};
            } else if (std.mem.startsWith(u8, req, "GET /loop-b ")) {
                w.interface.writeAll("HTTP/1.1 302 Found\r\nLocation: /loop-a\r\nConnection: close\r\n\r\n") catch {};
            } else if (std.mem.startsWith(u8, req, "GET /cross-redir ")) {
                w.interface.print("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:{d}/cross-target\r\nConnection: close\r\n\r\n", .{cross_port}) catch {};
            } else if (std.mem.startsWith(u8, req, "GET /cross-target ")) {
                if (std.mem.indexOf(u8, req, "Authorization:") != null) {
                    self.saw_auth_on_target.store(true, .release);
                }
                if (std.mem.indexOf(u8, req, "Cookie:") != null) {
                    self.saw_cookie_on_target.store(true, .release);
                }
                w.interface.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok") catch {};
            } else if (std.mem.startsWith(u8, req, "GET /header-flood ")) {
                w.interface.writeAll("HTTP/1.1 200 OK\r\nX-1: a\r\nX-2: b\r\nX-3: c\r\nX-4: d\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok") catch {};
            } else if (std.mem.startsWith(u8, req, "GET /te-cl ")) {
                w.interface.writeAll("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 2\r\nConnection: close\r\n\r\n2\r\nok\r\n0\r\n\r\n") catch {};
            }
            w.interface.flush() catch {};
        }
    }
};

test "live loopback: redirect loop detection, cross-origin credential stripping, header flood, and strict framing" {
    const io = std.testing.io;
    var srv1 = try LoopbackFixture.start(io);
    defer srv1.server.deinit(io);
    var srv2 = try LoopbackFixture.start(io);
    defer srv2.server.deinit(io);

    var grp: std.Io.Group = .init;
    try grp.concurrent(io, LoopbackFixture.serve, .{ &srv1, io, 5, srv2.port });
    try grp.concurrent(io, LoopbackFixture.serve, .{ &srv2, io, 1, srv1.port });
    defer grp.cancel(io);

    var url_buf: [256]u8 = undefined;

    // 1. Redirect loop (/loop-a -> /loop-b -> /loop-a) fails fast with error.RedirectLoop
    const u_loop = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/loop-a", .{srv1.port});
    try std.testing.expectError(
        error.RedirectLoop,
        fetch(std.testing.allocator, io, u_loop, .{ .max_redirects = 5 }),
    );

    // 2. Cross-origin (different port) redirect strips Authorization and Cookie
    var jar: storage.CookieJar = .init(std.testing.allocator, .{});
    defer jar.deinit();
    try std.testing.expectEqual(.stored, try jar.setCookie("http://127.0.0.1/", "sid=secret123; Path=/", 100, true));
    const u_cross = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/cross-redir", .{srv1.port});
    var r_cross = try fetch(std.testing.allocator, io, u_cross, .{
        .authorization = "Bearer top-secret",
        .cookies = &jar,
        .now_sec = 100,
    });
    defer r_cross.deinit();
    try std.testing.expectEqual(@as(u16, 200), r_cross.status);
    try std.testing.expect(!srv2.saw_auth_on_target.load(.acquire));
    try std.testing.expect(!srv2.saw_cookie_on_target.load(.acquire));

    // 3. Header count cap rejects flood
    const u_flood = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/header-flood", .{srv1.port});
    try std.testing.expectError(
        error.TooManyHeaders,
        fetch(std.testing.allocator, io, u_flood, .{ .max_header_count = 3 }),
    );

    // 4. Strict framing rejects Transfer-Encoding + Content-Length
    const u_tecl = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/te-cl", .{srv1.port});
    try std.testing.expectError(
        error.ConflictingFraming,
        fetch(std.testing.allocator, io, u_tecl, .{ .strict_framing = true }),
    );
}
