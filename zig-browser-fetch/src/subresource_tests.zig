const std = @import("std");
const net = @import("net");
const submitForm = @import("subresource.zig").submitForm;
const fetchSubresource = @import("subresource.zig").fetchSubresource;

const FormField = net.forms.FormField;

const FormTestServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    port: u16,
    max_requests: usize,
    stop: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,

    fn start(io: std.Io, max_requests: usize) !FormTestServer {
        const bind_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
        const srv = try bind_addr.listen(io, .{ .reuse_address = true });
        return .{
            .server = srv,
            .io = io,
            .port = srv.socket.address.getPort(),
            .max_requests = max_requests,
        };
    }

    fn spawn(self: *FormTestServer) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    fn finish(self: *FormTestServer) void {
        self.stop.store(true, .release);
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

    fn readChunk(r: *std.Io.Reader, dst: []u8) !usize {
        if (r.bufferedLen() == 0) {
            r.fillMore() catch |err| switch (err) {
                error.EndOfStream => return 0,
                else => return err,
            };
        }
        const avail = r.buffered();
        const n = @min(avail.len, dst.len);
        @memcpy(dst[0..n], avail[0..n]);
        r.toss(n);
        return n;
    }

    fn run(self: *FormTestServer) void {
        var served: usize = 0;
        while (served < self.max_requests and !self.stop.load(.acquire)) : (served += 1) {
            var stream = self.server.accept(self.io) catch return;
            defer stream.close(self.io);
            if (self.stop.load(.acquire)) return;

            var rbuf: [4096]u8 = undefined;
            var wbuf: [4096]u8 = undefined;
            var reader = stream.reader(self.io, &rbuf);
            var writer = stream.writer(self.io, &wbuf);

            var req_bytes: [4096]u8 = undefined;
            var req_len: usize = 0;
            var hdr_end: ?usize = null;
            var expected_body: usize = 0;
            while (req_len < req_bytes.len) {
                const n = readChunk(&reader.interface, req_bytes[req_len..]) catch break;
                if (n == 0) break;
                req_len += n;
                if (hdr_end == null) {
                    if (std.mem.indexOf(u8, req_bytes[0..req_len], "\r\n\r\n")) |idx| {
                        hdr_end = idx + 4;
                        if (std.mem.indexOf(u8, req_bytes[0..idx], "Content-Length: ")) |cl_idx| {
                            const cl_start = cl_idx + "Content-Length: ".len;
                            const cl_end = std.mem.indexOf(u8, req_bytes[cl_start..idx], "\r\n") orelse (idx - cl_start);
                            expected_body = std.fmt.parseInt(usize, req_bytes[cl_start .. cl_start + cl_end], 10) catch 0;
                        }
                    }
                }
                if (hdr_end) |he| {
                    if (req_len >= he + expected_body) break;
                }
            }
            if (req_len == 0 or self.stop.load(.acquire)) continue;

            const req = req_bytes[0..req_len];
            const w = &writer.interface;
            if (std.mem.startsWith(u8, req, "GET /search?q=zig+lang&tag=a%26b ")) {
                const body = "FORM_GET_OK";
                w.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ body.len, body }) catch {};
            } else if (std.mem.startsWith(u8, req, "POST /submit ")) {
                const has_ct = std.mem.indexOf(u8, req, "Content-Type: application/x-www-form-urlencoded") != null;
                const has_body = std.mem.endsWith(u8, req, "name=Alice+Smith&note=100%25");
                const body = if (has_ct and has_body) "FORM_POST_OK" else "FORM_POST_BAD";
                w.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ body.len, body }) catch {};
            } else if (std.mem.startsWith(u8, req, "GET /static/app.css ")) {
                const has_same_ref = std.mem.indexOf(u8, req, "Referer: http://127.0.0.1:") != null and
                    std.mem.indexOf(u8, req, "/docs/index.html?k=1") != null;
                const has_no_ref = std.mem.indexOf(u8, req, "Referer:") == null;
                const body = if (has_same_ref) "SUB_SAME_ORIGIN_REF" else if (has_no_ref) "SUB_NO_REF_DOWNGRADE" else "SUB_OTHER_REF";
                w.print("HTTP/1.1 200 OK\r\nContent-Type: text/css\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ body.len, body }) catch {};
            }
            w.flush() catch {};
        }
    }
};

test "live loopback form get post subresource base href referer downgrade and ssrf gate" {
    var srv = try FormTestServer.start(std.testing.io, 5);
    try srv.spawn();
    defer srv.finish();

    var doc_buf: [128]u8 = undefined;
    const doc_url = try std.fmt.bufPrint(&doc_buf, "http://127.0.0.1:{d}/docs/index.html?k=1#frag", .{srv.port});

    // 1. Form GET submission
    const get_fields = [_]FormField{
        .{ .name = "q", .value = "zig lang" },
        .{ .name = "tag", .value = "a&b" },
    };
    var r_get = try submitForm(std.testing.allocator, std.testing.io, doc_url, null, "/search", .GET, &get_fields, .{});
    defer r_get.deinit();
    try std.testing.expectEqualStrings("FORM_GET_OK", r_get.body);

    // 2. Form POST submission
    const post_fields = [_]FormField{
        .{ .name = "name", .value = "Alice Smith" },
        .{ .name = "note", .value = "100%" },
    };
    var r_post = try submitForm(std.testing.allocator, std.testing.io, doc_url, null, "../submit", .POST, &post_fields, .{});
    defer r_post.deinit();
    try std.testing.expectEqualStrings("FORM_POST_OK", r_post.body);

    // 3. Same-origin subresource with <base href="/static/"> sends full document Referer (without fragment)
    var r_sub = try fetchSubresource(std.testing.allocator, std.testing.io, doc_url, "/static/", "app.css", .{});
    defer r_sub.deinit();
    try std.testing.expectEqualStrings("SUB_SAME_ORIGIN_REF", r_sub.body);

    // 4. HTTPS document fetching HTTP subresource strips Referer on protocol downgrade
    var target_http_buf: [128]u8 = undefined;
    const target_http = try std.fmt.bufPrint(&target_http_buf, "http://127.0.0.1:{d}/static/app.css", .{srv.port});
    var r_down = try fetchSubresource(
        std.testing.allocator,
        std.testing.io,
        "https://secure.example.com/secret/page",
        null,
        target_http,
        .{},
    );
    defer r_down.deinit();
    try std.testing.expectEqualStrings("SUB_NO_REF_DOWNGRADE", r_down.body);

    // 5. Fail-closed on javascript:/data:/file: subresources and SSRF policy gate
    try std.testing.expectError(
        error.UnsupportedScheme,
        fetchSubresource(std.testing.allocator, std.testing.io, doc_url, null, "javascript:alert(1)", .{}),
    );
    try std.testing.expectError(
        error.UnsupportedScheme,
        fetchSubresource(std.testing.allocator, std.testing.io, doc_url, null, "file:///etc/passwd", .{}),
    );
    try std.testing.expectError(
        error.PrivateIpBlocked,
        fetchSubresource(
            std.testing.allocator,
            std.testing.io,
            "https://example.com/page",
            null,
            "http://169.254.169.254/latest/meta-data/",
            .{ .request = .{ .policy = .public_web } },
        ),
    );
}
