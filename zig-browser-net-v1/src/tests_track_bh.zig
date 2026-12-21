const std = @import("std");
const flate = std.compress.flate;
const http_wire = @import("http_wire.zig");
const cors = @import("cors.zig");
const streaming = @import("streaming.zig");
const decode = @import("decode.zig");
const cache = @import("cache.zig");
const client = @import("client.zig");
const cookies = @import("cookies.zig");

test "http1 request head rejects missing Host duplicate Host conflicting CL and smuggling" {
    var hdrs: [16]http_wire.HeaderView = undefined;

    const ok = "POST /submit HTTP/1.1\r\nHost: example.com\r\nContent-Length: 4\r\n\r\nbody";
    const req = try http_wire.http1.parseRequestHead(ok, &hdrs, .{});
    try std.testing.expectEqualStrings("POST", req.method);
    try std.testing.expectEqualStrings("/submit", req.target);
    try std.testing.expectEqualStrings("example.com", req.host.?);
    try std.testing.expectEqual(@as(?usize, 4), req.content_length);

    // Missing Host in HTTP/1.1
    try std.testing.expectError(
        error.MissingHostHeader,
        http_wire.http1.parseRequestHead("GET / HTTP/1.1\r\nUser-Agent: x\r\n\r\n", &hdrs, .{}),
    );

    // Duplicate Host
    try std.testing.expectError(
        error.DuplicateHostHeader,
        http_wire.http1.parseRequestHead("GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", &hdrs, .{}),
    );

    // Conflicting Content-Length
    try std.testing.expectError(
        error.InvalidContentLength,
        http_wire.http1.parseRequestHead("POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 4\r\nContent-Length: 8\r\n\r\n", &hdrs, .{}),
    );

    // TE + CL smuggling
    try std.testing.expectError(
        error.ConflictingFraming,
        http_wire.http1.parseRequestHead("POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\nContent-Length: 4\r\n\r\n", &hdrs, .{}),
    );

    // Duplicate chunked in Transfer-Encoding
    try std.testing.expectError(
        error.InvalidTransferEncoding,
        http_wire.http1.parseRequestHead("POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked, chunked\r\n\r\n", &hdrs, .{}),
    );

    // Header block size cap
    try std.testing.expectError(
        error.ResponseHeadersTooLarge,
        http_wire.http1.parseResponseHead("HTTP/1.1 200 OK\r\nX-A: 1234567890\r\n\r\n", &hdrs, .{ .max_header_bytes = 24 }),
    );
}

test "http2 hostile frames: oversized frame, bad padding, self-dependency, bad settings, uppercase and pseudo-order" {
    // Frame exceeding max_frame_size
    const oversized = [_]u8{ 0x00, 0x40, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01 };
    try std.testing.expectError(error.FrameSizeError, http_wire.http2.parseFrameHeader(&oversized, http_wire.http2.min_max_frame_size));

    // DATA on stream 0
    const data_s0 = [_]u8{ 0, 0, 2, 0x00, 0, 0, 0, 0, 0, 'h', 'i' };
    const h0 = try http_wire.http2.parseFrameHeader(&data_s0, http_wire.http2.min_max_frame_size);
    try std.testing.expectError(error.ProtocolError, http_wire.http2.validateFrame(h0, data_s0[9..], .{}));

    // DATA with pad_length >= payload.len
    const bad_pad = [_]u8{ 0, 0, 3, 0x00, http_wire.http2.flag_padded, 0, 0, 0, 1, 3, 'a', 'b' };
    const hp = try http_wire.http2.parseFrameHeader(&bad_pad, http_wire.http2.min_max_frame_size);
    try std.testing.expectError(error.ProtocolError, http_wire.http2.validateFrame(hp, bad_pad[9..], .{}));

    // HEADERS with PRIORITY self-dependency on stream 3
    const self_dep = [_]u8{
        0, 0, 6, 0x01, http_wire.http2.flag_priority | http_wire.http2.flag_end_headers,
        0, 0, 0, 3, // stream 3
        0,    0, 0, 3, 16, // dep=3, weight=16
        0x88,
    };
    const hsd = try http_wire.http2.parseFrameHeader(&self_dep, http_wire.http2.min_max_frame_size);
    try std.testing.expectError(error.ProtocolError, http_wire.http2.validateFrame(hsd, self_dep[9..], .{}));

    // SETTINGS with invalid ENABLE_PUSH = 2
    const bad_set = [_]u8{ 0, 0, 6, 0x04, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 2 };
    const hs = try http_wire.http2.parseFrameHeader(&bad_set, http_wire.http2.min_max_frame_size);
    try std.testing.expectError(error.ProtocolError, http_wire.http2.validateFrame(hs, bad_set[9..], .{}));

    // HPACK uppercase header name rejection
    const upper_hpack = [_]u8{ 0x00, 0x04, 'H', 'o', 's', 't', 0x01, 'a' };
    try std.testing.expectError(
        error.UppercaseHeaderName,
        http_wire.http2.decodeHpackHeaderBlockAlloc(std.testing.allocator, &upper_hpack, .{}),
    );

    // HPACK pseudo-header after regular header rejection
    const bad_order = [_]u8{
        0x00, 0x03, 'f', 'o', 'o', 0x01, '1',
        0x88, // :status 200 after regular header
    };
    try std.testing.expectError(
        error.InvalidPseudoHeader,
        http_wire.http2.decodeHpackHeaderBlockAlloc(std.testing.allocator, &bad_order, .{}),
    );

    // HPACK connection-specific header rejection
    const bad_conn = [_]u8{ 0x00, 0x0a, 'c', 'o', 'n', 'n', 'e', 'c', 't', 'i', 'o', 'n', 0x05, 'c', 'l', 'o', 's', 'e' };
    try std.testing.expectError(
        error.ProtocolError,
        http_wire.http2.decodeHpackHeaderBlockAlloc(std.testing.allocator, &bad_conn, .{}),
    );
}

test "redirect transition enforces cross-origin credential stripping, scheme downgrade, and method rules" {
    const start = try client.ParsedUrl.parse("https://auth.example.com/login");

    // Cross-origin redirect strips Authorization and Cookie
    const cross = try client.evaluateRedirectTransition(&start, 302, "https://cdn.other.org/next", .POST, true);
    try std.testing.expect(cross.cross_origin);
    try std.testing.expect(cross.strip_authorization);
    try std.testing.expect(cross.strip_cookie);
    try std.testing.expectEqual(client.Method.GET, cross.next_method);
    try std.testing.expect(!cross.keep_body);

    // Same-origin 307 preserves method, body, and credentials
    const same = try client.evaluateRedirectTransition(&start, 307, "/step2", .POST, true);
    try std.testing.expect(!same.cross_origin);
    try std.testing.expect(!same.strip_authorization);
    try std.testing.expect(!same.strip_cookie);
    try std.testing.expectEqual(client.Method.POST, same.next_method);
    try std.testing.expect(same.keep_body);

    // HTTPS -> HTTP scheme downgrade blocked when enabled
    try std.testing.expectError(
        error.SchemeDowngradeBlocked,
        client.evaluateRedirectTransition(&start, 302, "http://auth.example.com/insecure", .GET, true),
    );
}

test "decode zip-bomb ratio guard and chunk count cap reject hostile payloads" {
    var payload: [16384]u8 = undefined;
    @memset(&payload, 'Z');

    var gz_buf: [16384]u8 = undefined;
    var gz_writer: std.Io.Writer = .fixed(&gz_buf);
    var comp_buf: [flate.max_window_len]u8 = undefined;
    var gz_comp = try flate.Compress.Huffman.init(&gz_writer, &comp_buf, .gzip);
    try gz_comp.writer.writeAll(&payload);
    try gz_comp.finish();
    const gz_bytes = gz_writer.buffered();

    // 16384 bytes of 'Z' with Huffman gzip compresses ~8x (>4x ratio cap)
    var out_big: [16384]u8 = undefined;
    try std.testing.expectError(
        error.DecompressionRatioExceeded,
        decode.decompressBoundedWithRatio(.gzip, gz_bytes, out_big.len, 4, &out_big),
    );

    // Oversized chunk line without CRLF is rejected immediately
    var bad_chunk_line: [decode.max_chunk_line_bytes + 16]u8 = undefined;
    @memset(&bad_chunk_line, '1');
    try std.testing.expectError(
        error.InvalidChunkedEncoding,
        decode.isChunkedComplete(&bad_chunk_line, 65536),
    );
}

test "cache ETag strong/weak matching, If-None-Match lists, and extended Cache-Control directives" {
    try std.testing.expect(cache.etagMatches("\"abc\"", "\"abc\"", true));
    try std.testing.expect(!cache.etagMatches("W/\"abc\"", "\"abc\"", true));
    try std.testing.expect(cache.etagMatches("W/\"abc\"", "\"abc\"", false));
    try std.testing.expect(cache.etagMatches("W/\"abc\"", "W/\"abc\"", false));
    try std.testing.expect(!cache.etagMatches("\"abc\"", "\"def\"", false));

    try std.testing.expect(cache.ifNoneMatchMatches("*", "\"v1\""));
    try std.testing.expect(cache.ifNoneMatchMatches("\"v0\", W/\"v1\", \"v2\"", "\"v1\""));
    try std.testing.expect(!cache.ifNoneMatchMatches("\"v0\", \"v2\"", "\"v1\""));

    const cc = cache.CacheControl.parse("public, max-age=60, s-maxage=300, stale-while-revalidate=120, immutable");
    try std.testing.expect(cc.is_public);
    try std.testing.expect(cc.immutable);
    try std.testing.expectEqual(@as(?u64, 60), cc.max_age);
    try std.testing.expectEqual(@as(?u64, 300), cc.s_maxage);
    try std.testing.expectEqual(@as(?u64, 120), cc.stale_while_revalidate);
}

test "cors enforces Authorization non-wildcard rule, credentials exact true, and preflight status" {
    const auth_req: cors.CorsRequest = .{
        .request_origin = "https://app.example",
        .target_origin = "https://api.example",
        .method = "GET",
        .headers = &.{.{ .name = "Authorization", .value = "Bearer secret" }},
        .credentials_mode = .omit,
    };
    // Per Fetch Standard, Authorization is NOT matched by Access-Control-Allow-Headers: *
    try std.testing.expectError(
        error.HeaderNotAllowed,
        cors.validatePreflightResponse(auth_req, .{
            .status = 200,
            .allow_origin = "*",
            .allow_headers = "*",
        }),
    );

    // Non-2xx preflight fails
    try std.testing.expectError(
        error.PreflightStatusNotOk,
        cors.validatePreflightResponse(auth_req, .{
            .status = 403,
            .allow_origin = "*",
            .allow_headers = "Authorization",
        }),
    );

    // Case-sensitive "true" required for Access-Control-Allow-Credentials
    const cred_req: cors.CorsRequest = .{
        .request_origin = "https://app.example",
        .target_origin = "https://api.example",
        .method = "GET",
        .credentials_mode = .include,
    };
    try std.testing.expectError(
        error.CredentialsNotAllowed,
        cors.validateActualResponse(cred_req, .{
            .status = 200,
            .allow_origin = "https://app.example",
            .allow_credentials = "TRUE",
        }),
    );
}

test "FailingAllocator OOM sweep: HPACK decode, SSE parser, and HttpCache store" {
    const hpack_fn = struct {
        fn run(allocator: std.mem.Allocator) !void {
            const block = [_]u8{
                0x88, // :status 200
                0x0f,
                0x10,
                0x09,
                't',
                'e',
                'x',
                't',
                '/',
                'h',
                't',
                'm',
                'l',
                0x00,
                0x06,
                'x',
                '-',
                't',
                'e',
                's',
                't',
                0x02,
                'o',
                'k',
            };
            var decoded = try http_wire.http2.decodeHpackHeaderBlockAlloc(allocator, &block, .{});
            defer decoded.deinit(allocator);
            try std.testing.expectEqual(@as(usize, 3), decoded.items.len);
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, hpack_fn, .{});

    const sse_fn = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var parser = streaming.SseParser.init(allocator, .{});
            defer parser.deinit();
            var events: std.ArrayList(streaming.SseEvent) = .empty;
            defer {
                for (events.items) |*ev| ev.deinit(allocator);
                events.deinit(allocator);
            }
            try parser.feed("event: ping\nid: 7\ndata: line1\ndata: line2\n\n", &events);
            try std.testing.expectEqual(@as(usize, 1), events.items.len);
            try std.testing.expectEqualStrings("line1\nline2", events.items[0].data);
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, sse_fn, .{});

    const cache_fn = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var hc = cache.HttpCache.init(allocator, .{});
            defer hc.deinit();
            const stored = try hc.store(.{
                .origin = "https://example.com",
                .canonical_url = "https://example.com/a",
                .cache_control = cache.CacheControl.parse("max-age=60"),
                .etag = "\"e1\"",
                .body = "payload-bytes",
                .now_sec = 100,
            });
            try std.testing.expect(stored);
            const hit = hc.lookup("https://example.com", "https://example.com/a", .{}, 110);
            try std.testing.expect(hit == .fresh);
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, cache_fn, .{});
}

// Live loopback integration test for redirect loop detection, cross-origin Authorization/Cookie
// stripping, header count flood rejection, and strict TE+CL rejection.
const LoopbackFixture = struct {
    server: std.Io.net.Server,
    port: u16,
    stop: std.atomic.Value(bool) = .init(false),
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
        while (handled < max_conns and !self.stop.load(.acquire)) : (handled += 1) {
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
    defer {
        srv1.stop.store(true, .release);
        srv2.stop.store(true, .release);
        grp.await(io) catch {};
    }

    var url_buf: [256]u8 = undefined;

    // 1. Redirect loop (/loop-a -> /loop-b -> /loop-a) fails fast with error.RedirectLoop
    const u_loop = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/loop-a", .{srv1.port});
    try std.testing.expectError(
        error.RedirectLoop,
        client.fetch(std.testing.allocator, io, u_loop, .{ .max_redirects = 5 }),
    );

    // 2. Cross-origin (different port) redirect strips Authorization and Cookie
    var jar: cookies.CookieJar = .{};
    _ = jar.storeSetCookie("127.0.0.1", "/", false, "sid=secret123; Path=/", 100);
    const u_cross = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/cross-redir", .{srv1.port});
    var r_cross = try client.fetch(std.testing.allocator, io, u_cross, .{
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
        client.fetch(std.testing.allocator, io, u_flood, .{ .max_header_count = 3 }),
    );

    // 4. Strict framing rejects Transfer-Encoding + Content-Length
    const u_tecl = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/te-cl", .{srv1.port});
    try std.testing.expectError(
        error.ConflictingFraming,
        client.fetch(std.testing.allocator, io, u_tecl, .{ .strict_framing = true }),
    );
}
