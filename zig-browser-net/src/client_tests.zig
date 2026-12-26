const std = @import("std");
const decode = @import("decode.zig");
const cookies = @import("cookies.zig");
const cache_mod = @import("cache.zig");
const client = @import("client.zig");
const request_url = @import("request_url.zig");
const http1_exchange = @import("http1_exchange.zig");

const fetch = client.fetch;
const max_url_bytes = request_url.max_url_bytes;
const ParsedUrl = request_url.ParsedUrl;
const executeHttp1Exchange = http1_exchange.executeHttp1Exchange;
const readSome = http1_exchange.readSome;

const TestServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    port: u16,
    handler: *const fn (req: []const u8, writer: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void,
    max_requests: usize,
    stop: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,

    fn start(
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

    fn spawn(self: *TestServer) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    fn finish(self: *TestServer) void {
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

            var req_bytes: [4096]u8 = undefined;
            var req_len: usize = 0;
            while (req_len < req_bytes.len) {
                const n = readSome(&reader.interface, req_bytes[req_len..]) catch break;
                if (n == 0) break;
                req_len += n;
                if (std.mem.indexOf(u8, req_bytes[0..req_len], "\r\n\r\n") != null) break;
            }
            if (req_len == 0 or self.stop.load(.acquire)) continue;
            self.handler(req_bytes[0..req_len], &writer.interface, &self.stop);
            writer.interface.flush() catch {};
        }
    }
};

fn testHandlerChunkedAndGzip(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    _ = stop_flag;
    if (std.mem.startsWith(u8, req, "GET /chunked ")) {
        w.writeAll(
            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n" ++
                "6\r\n<h1>Hi\r\n5\r\n</h1>\r\n0\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /gzip ")) {
        var gz_buf: [2048]u8 = undefined;
        var gz_w: std.Io.Writer = .fixed(&gz_buf);
        var comp_buf: [std.compress.flate.max_window_len]u8 = undefined;
        var comp = std.compress.flate.Compress.Huffman.init(&gz_w, &comp_buf, .gzip) catch return;
        comp.writer.writeAll("compressed-body-ok") catch return;
        comp.finish() catch return;
        const gz = gz_w.buffered();
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Encoding: gzip\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
            .{gz.len},
        ) catch return;
        w.writeAll(gz) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /bomb ")) {
        var big: [8192]u8 = undefined;
        @memset(&big, 'Z');
        var gz_buf: [2048]u8 = undefined;
        var gz_w: std.Io.Writer = .fixed(&gz_buf);
        var comp_buf: [std.compress.flate.max_window_len]u8 = undefined;
        var comp = std.compress.flate.Compress.Huffman.init(&gz_w, &comp_buf, .gzip) catch return;
        comp.writer.writeAll(&big) catch return;
        comp.finish() catch return;
        const gz = gz_w.buffered();
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
            .{gz.len},
        ) catch return;
        w.writeAll(gz) catch {};
    }
}

fn testHandlerRedirectsAndCookies(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    _ = stop_flag;
    if (std.mem.startsWith(u8, req, "POST /login ")) {
        w.writeAll(
            "HTTP/1.1 302 Found\r\nLocation: /welcome\r\n" ++
                "Set-Cookie: sid=xyz789; Path=/; HttpOnly; SameSite=Lax\r\n" ++
                "Set-Cookie: sec_only=secret; Path=/; Secure\r\n" ++
                "Content-Length: 0\r\nConnection: close\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /welcome ")) {
        const has_sid = std.mem.indexOf(u8, req, "Cookie: sid=xyz789") != null;
        const has_sec = std.mem.indexOf(u8, req, "sec_only=") != null;
        const body = if (has_sid and !has_sec) "COOKIE_OK_GET" else "COOKIE_BAD";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "POST /preserve ")) {
        w.writeAll(
            "HTTP/1.1 307 Temporary Redirect\r\nLocation: /preserve-dest\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "POST /preserve-dest ")) {
        const body = "POST_PRESERVED";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /account?tab=profile ")) {
        const ok = std.mem.indexOf(u8, req, "Cookie: acct=yes") != null;
        const body = if (ok) "ACCT_OK" else "ACCT_MISS";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    }
}

const long_query = "?" ++ @as([3000]u8, @splat('q'));

fn testHandlerEdgeCases(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    if (std.mem.startsWith(u8, req, "GET /truncated ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\nabc") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /early-hints ")) {
        w.writeAll(
            "HTTP/1.1 103 Early Hints\r\nLink: </style.css>; rel=preload\r\n\r\n" ++
                "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /big-header ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nX-Pad: ") catch {};
        var pad: [1400]u8 = undefined;
        @memset(&pad, 'a');
        w.writeAll(&pad) catch {};
        w.writeAll("\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /bad-cl ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: invalid\r\nConnection: close\r\n\r\nhello") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /dup-cl ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 6\r\nConnection: close\r\n\r\nhello") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /chunked-and-cl ")) {
        w.writeAll(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\nConnection: close\r\n\r\n" ++
                "5\r\nhello\r\n0\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /chunked-keepalive ")) {
        w.writeAll(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" ++
                "5\r\nhello\r\n0\r\n\r\n",
        ) catch {};
        w.flush() catch {};
        // Hold the socket open until the test finishes; client must return immediately.
        var spins: usize = 0;
        while (!stop_flag.load(.acquire) and spins < 200) : (spins += 1) {
            std.Io.sleep(std.testing.io, std.Io.Duration.fromMilliseconds(10), .awake) catch break;
        }
    } else if (std.mem.startsWith(u8, req, "GET /long-loc ")) {
        w.writeAll("HTTP/1.1 302 Found\r\nLocation: /") catch {};
        var pad: [max_url_bytes + 64]u8 = undefined;
        @memset(&pad, 'x');
        w.writeAll(&pad) catch {};
        w.writeAll("\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /to-long ")) {
        w.print("HTTP/1.1 302 Found\r\nLocation: /{s}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", .{long_query}) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /" ++ long_query ++ " ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nwhole") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /stall ")) {
        var spins: usize = 0;
        while (!stop_flag.load(.acquire) and spins < 200) : (spins += 1) {
            std.Io.sleep(std.testing.io, std.Io.Duration.fromMilliseconds(10), .awake) catch break;
        }
    }
}

var cache_test_hits: std.atomic.Value(usize) = std.atomic.Value(usize).init(0);

fn testHandlerCacheAndReferer(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    _ = stop_flag;
    _ = cache_test_hits.fetchAdd(1, .acq_rel);

    if (std.mem.startsWith(u8, req, "GET /cached ")) {
        if (std.mem.indexOf(u8, req, "If-None-Match: \"etag-1\"") != null) {
            w.writeAll(
                "HTTP/1.1 304 Not Modified\r\n" ++
                    "ETag: \"etag-1\"\r\n" ++
                    "Cache-Control: public, max-age=120\r\n" ++
                    "Connection: close\r\n\r\n",
            ) catch {};
        } else {
            const body = "CACHED_ASSET_V1";
            w.print(
                "HTTP/1.1 200 OK\r\nContent-Type: text/css\r\nETag: \"etag-1\"\r\nCache-Control: public, max-age=30\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
                .{ body.len, body },
            ) catch {};
        }
    } else if (std.mem.startsWith(u8, req, "GET /no-store ")) {
        const body = "SECRET_LIVE_BODY";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nETag: \"never\"\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /vary-lang ")) {
        const is_fr = std.mem.indexOf(u8, req, "Accept-Language: fr") != null;
        const body = if (is_fr) "BONJOUR" else "HELLO";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nCache-Control: max-age=60\r\nVary: Accept-Language\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /check-referer ")) {
        const has_ref = std.mem.indexOf(u8, req, "Referer:") != null;
        const body = if (has_ref) "HAS_REFERER" else "NO_REFERER";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /redir-ref ")) {
        w.writeAll(
            "HTTP/1.1 302 Found\r\nLocation: /check-referer\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
        ) catch {};
    }
}

test "live loopback chunked transfer gzip decompression and zip-bomb rejection" {
    var srv = try TestServer.start(std.testing.io, testHandlerChunkedAndGzip, 3);
    try srv.spawn();
    defer srv.finish();

    var url_buf: [128]u8 = undefined;

    const url1 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/chunked", .{srv.port});
    var r1 = try fetch(std.testing.allocator, std.testing.io, url1, .{});
    defer r1.deinit();
    try std.testing.expectEqual(@as(u16, 200), r1.status);
    try std.testing.expect(r1.was_chunked);
    try std.testing.expectEqual(decode.MediaKind.html, r1.content_type.kind);
    try std.testing.expectEqualStrings("<h1>Hi</h1>", r1.body);

    const url2 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/gzip", .{srv.port});
    var r2 = try fetch(std.testing.allocator, std.testing.io, url2, .{});
    defer r2.deinit();
    try std.testing.expectEqual(@as(u16, 200), r2.status);
    try std.testing.expectEqual(decode.ContentEncoding.gzip, r2.content_encoding);
    try std.testing.expectEqualStrings("compressed-body-ok", r2.body);

    const url3 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/bomb", .{srv.port});
    try std.testing.expectError(
        error.DecompressionOverflow,
        fetch(std.testing.allocator, std.testing.io, url3, .{ .max_response_bytes = 2048 }),
    );
}

test "live loopback redirect method downgrade 307 preservation and cookie query path matching" {
    var srv = try TestServer.start(std.testing.io, testHandlerRedirectsAndCookies, 5);
    try srv.spawn();
    defer srv.finish();

    var jar = cookies.CookieJar.init();
    var url_buf: [128]u8 = undefined;

    const url1 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/login", .{srv.port});
    var r1 = try fetch(std.testing.allocator, std.testing.io, url1, .{
        .method = .POST,
        .body = "user=alice",
        .content_type = "application/x-www-form-urlencoded",
        .cookies = &jar,
    });
    defer r1.deinit();
    try std.testing.expectEqual(@as(u16, 200), r1.status);
    try std.testing.expectEqual(@as(u8, 1), r1.redirects_followed);
    try std.testing.expectEqualStrings("COOKIE_OK_GET", r1.body);

    const url2 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/preserve", .{srv.port});
    var r2 = try fetch(std.testing.allocator, std.testing.io, url2, .{
        .method = .POST,
        .body = "payload=1",
        .cookies = &jar,
    });
    defer r2.deinit();
    try std.testing.expectEqual(@as(u16, 200), r2.status);
    try std.testing.expectEqualStrings("POST_PRESERVED", r2.body);

    // Cookie with Path=/account must match /account?tab=profile
    var jar2 = cookies.CookieJar.init();
    try std.testing.expect(jar2.storeSetCookie("127.0.0.1", "/", false, "acct=yes; Path=/account", 0));
    const url3 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/account?tab=profile", .{srv.port});
    var r3 = try fetch(std.testing.allocator, std.testing.io, url3, .{ .cookies = &jar2 });
    defer r3.deinit();
    try std.testing.expectEqualStrings("ACCT_OK", r3.body);
}

test "live loopback framing edge cases 1xx early hints headers cap chunked keepalive and timeout" {
    var srv = try TestServer.start(std.testing.io, testHandlerEdgeCases, 12);
    try srv.spawn();
    defer srv.finish();

    var url_buf: [128]u8 = undefined;

    // 1. Truncated Content-Length body -> IncompleteResponse
    const u_trunc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/truncated", .{srv.port});
    try std.testing.expectError(error.IncompleteResponse, fetch(std.testing.allocator, std.testing.io, u_trunc, .{}));

    // 2. 103 Early Hints followed by 200 OK
    const u_103 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/early-hints", .{srv.port});
    var r_103 = try fetch(std.testing.allocator, std.testing.io, u_103, .{});
    defer r_103.deinit();
    try std.testing.expectEqual(@as(u16, 200), r_103.status);
    try std.testing.expectEqualStrings("OK", r_103.body);

    // 3. Completed header block exceeding max_header_bytes in one read
    const u_big = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/big-header", .{srv.port});
    try std.testing.expectError(
        error.ResponseHeadersTooLarge,
        fetch(std.testing.allocator, std.testing.io, u_big, .{ .max_header_bytes = 1024 }),
    );

    // 4. Invalid and conflicting Content-Length headers
    const u_bad_cl = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/bad-cl", .{srv.port});
    try std.testing.expectError(error.InvalidContentLength, fetch(std.testing.allocator, std.testing.io, u_bad_cl, .{}));

    const u_dup_cl = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/dup-cl", .{srv.port});
    try std.testing.expectError(error.InvalidContentLength, fetch(std.testing.allocator, std.testing.io, u_dup_cl, .{}));

    // 5. Transfer-Encoding: chunked overrides Content-Length
    const u_cc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/chunked-and-cl", .{srv.port});
    var r_cc = try fetch(std.testing.allocator, std.testing.io, u_cc, .{});
    defer r_cc.deinit();
    try std.testing.expectEqualStrings("hello", r_cc.body);

    // 6. Overlong Location header -> UrlTooLong
    const u_loc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/long-loc", .{srv.port});
    try std.testing.expectError(error.UrlTooLong, fetch(std.testing.allocator, std.testing.io, u_loc, .{}));

    // One of a few thousand bytes is followed.
    const u_to_long = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/to-long", .{srv.port});
    var r_long = try fetch(std.testing.allocator, std.testing.io, u_to_long, .{});
    defer r_long.deinit();
    try std.testing.expectEqualStrings("whole", r_long.body);

    // 7. Chunked response completes immediately without waiting for peer socket close
    const u_ka = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/chunked-keepalive", .{srv.port});
    var r_ka = try fetch(std.testing.allocator, std.testing.io, u_ka, .{ .timeout_ms = 500 });
    defer r_ka.deinit();
    try std.testing.expectEqualStrings("hello", r_ka.body);

    // 8. Stalled peer triggers configured timeout_ms cleanly
    const u_stall = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/stall", .{srv.port});
    try std.testing.expectError(
        error.Timeout,
        fetch(std.testing.allocator, std.testing.io, u_stall, .{ .timeout_ms = 100 }),
    );
}

test "live loopback http cache 304 revalidation no-store vary and referer downgrade" {
    cache_test_hits.store(0, .release);
    var srv = try TestServer.start(std.testing.io, testHandlerCacheAndReferer, 12);
    try srv.spawn();
    defer srv.finish();

    var http_cache = cache_mod.HttpCache.init(std.testing.allocator, .{});
    defer http_cache.deinit();

    var url_buf: [128]u8 = undefined;
    const u_cached = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/cached", .{srv.port});

    // 1. Initial miss -> 200 OK stored in cache (network hits = 1)
    var r1 = try fetch(std.testing.allocator, std.testing.io, u_cached, .{
        .cache = &http_cache,
        .now_sec = 1000,
    });
    defer r1.deinit();
    try std.testing.expectEqual(@as(u16, 200), r1.status);
    try std.testing.expect(!r1.from_cache);
    try std.testing.expectEqualStrings("\"etag-1\"", r1.etag());
    try std.testing.expectEqualStrings("CACHED_ASSET_V1", r1.body);
    try std.testing.expectEqual(@as(usize, 1), cache_test_hits.load(.acquire));

    // 2. Fresh cache hit at t=1010 -> 0 additional network calls
    var r2 = try fetch(std.testing.allocator, std.testing.io, u_cached, .{
        .cache = &http_cache,
        .now_sec = 1010,
    });
    defer r2.deinit();
    try std.testing.expectEqual(@as(u16, 200), r2.status);
    try std.testing.expect(r2.from_cache);
    try std.testing.expect(!r2.revalidated);
    try std.testing.expectEqualStrings("CACHED_ASSET_V1", r2.body);
    try std.testing.expectEqual(@as(usize, 1), cache_test_hits.load(.acquire));

    // 3. Stale at t=1050 -> sends If-None-Match -> server returns 304 Not Modified -> merged & refreshed
    var r3 = try fetch(std.testing.allocator, std.testing.io, u_cached, .{
        .cache = &http_cache,
        .now_sec = 1050,
    });
    defer r3.deinit();
    try std.testing.expectEqual(@as(u16, 200), r3.status);
    try std.testing.expect(r3.from_cache);
    try std.testing.expect(r3.revalidated);
    try std.testing.expectEqualStrings("CACHED_ASSET_V1", r3.body);
    try std.testing.expectEqual(@as(usize, 2), cache_test_hits.load(.acquire));

    // 4. Merged max-age=120 keeps entry fresh at t=1150 (0 additional network calls)
    var r4 = try fetch(std.testing.allocator, std.testing.io, u_cached, .{
        .cache = &http_cache,
        .now_sec = 1150,
    });
    defer r4.deinit();
    try std.testing.expect(r4.from_cache);
    try std.testing.expect(!r4.revalidated);
    try std.testing.expectEqual(@as(usize, 2), cache_test_hits.load(.acquire));

    // 5. Cache-Control: no-store must never be cached (hits server both times)
    const u_nostore = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/no-store", .{srv.port});
    var ns1 = try fetch(std.testing.allocator, std.testing.io, u_nostore, .{
        .cache = &http_cache,
        .now_sec = 1150,
    });
    defer ns1.deinit();
    try std.testing.expect(!ns1.from_cache);
    try std.testing.expectEqualStrings("SECRET_LIVE_BODY", ns1.body);

    var ns2 = try fetch(std.testing.allocator, std.testing.io, u_nostore, .{
        .cache = &http_cache,
        .now_sec = 1151,
    });
    defer ns2.deinit();
    try std.testing.expect(!ns2.from_cache);
    try std.testing.expectEqual(@as(usize, 4), cache_test_hits.load(.acquire));

    // 6. Vary: Accept-Language isolates en vs fr variants
    const u_vary = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/vary-lang", .{srv.port});
    var v_en = try fetch(std.testing.allocator, std.testing.io, u_vary, .{
        .cache = &http_cache,
        .accept_language = "en",
        .now_sec = 1200,
    });
    defer v_en.deinit();
    try std.testing.expectEqualStrings("HELLO", v_en.body);

    var v_fr = try fetch(std.testing.allocator, std.testing.io, u_vary, .{
        .cache = &http_cache,
        .accept_language = "fr",
        .now_sec = 1201,
    });
    defer v_fr.deinit();
    try std.testing.expect(!v_fr.from_cache);
    try std.testing.expectEqualStrings("BONJOUR", v_fr.body);

    var v_fr_hit = try fetch(std.testing.allocator, std.testing.io, u_vary, .{
        .cache = &http_cache,
        .accept_language = "fr",
        .now_sec = 1202,
    });
    defer v_fr_hit.deinit();
    try std.testing.expect(v_fr_hit.from_cache);
    try std.testing.expectEqualStrings("BONJOUR", v_fr_hit.body);

    // 7. Redirect with HTTPS Referer to HTTP strips Referer cleanly
    const u_redir = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/redir-ref", .{srv.port});
    var r_ref = try fetch(std.testing.allocator, std.testing.io, u_redir, .{
        .referer = "https://secure.example.com/private",
    });
    defer r_ref.deinit();
    try std.testing.expectEqualStrings("NO_REFERER", r_ref.body);
}

fn testHandlerSecurityPolicy(req: []const u8, w: *std.Io.Writer, _: *std.atomic.Value(bool)) void {
    const end = "Content-Length: 2\r\nConnection: close\r\n\r\nOK";
    if (std.mem.startsWith(u8, req, "GET /two ")) {
        w.writeAll("HTTP/1.1 200 OK\r\ncontent-SECURITY-policy: img-src 'self'\r\n" ++
            "Content-Security-Policy-Report-Only: style-src 'none'\r\n" ++
            "Content-Security-Policy:  script-src 'none' \r\n" ++ end) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /report-only ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Security-Policy-Report-Only: script-src 'none'\r\n" ++
            "Content-Security-Policy:\r\n" ++ end) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /to-plain ")) {
        w.writeAll("HTTP/1.1 302 Found\r\nLocation: /report-only\r\nContent-Security-Policy: script-src 'none'\r\n" ++ end) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /to-two ")) {
        w.writeAll("HTTP/1.1 302 Found\r\nLocation: /two\r\nContent-Security-Policy: default-src 'none'\r\n" ++ end) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /large ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Security-Policy: script-src ") catch {};
        w.splatByteAll('a', 1100) catch {};
        w.writeAll("\r\n" ++ end) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /cached ")) {
        const revalidated = std.mem.indexOf(u8, req, "If-None-Match") != null;
        w.writeAll(if (revalidated) "HTTP/1.1 304 Not Modified\r\n" else "HTTP/1.1 200 OK\r\n") catch {};
        w.writeAll("ETag: \"e\"\r\nCache-Control: max-age=30\r\n") catch {};
        if (revalidated or cache_test_hits.fetchAdd(1, .acq_rel) > 0) w.writeAll("Content-Security-Policy: script-src 'none'\r\n") catch {};
        w.writeAll(if (revalidated) "Connection: close\r\n\r\n" else end) catch {};
    }
}

test "live loopback security policy comes whole from the final response and is never lost" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var srv = try TestServer.start(io, testHandlerSecurityPolicy, 16);
    try srv.spawn();
    defer srv.finish();
    var url_buf: [128]u8 = undefined;
    const two: ?[]const u8 = "img-src 'self', script-src 'none'";
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "/two", two },
        .{ "/report-only", null },
        .{ "/to-plain", null },
        .{ "/to-two", two },
    }) |case| {
        errdefer std.debug.print("path: {s}\n", .{case[0]});
        var got = try fetch(gpa, io, try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}{s}", .{ srv.port, case[0] }), .{});
        defer got.deinit();
        try std.testing.expectEqualStrings("OK", got.body);
        try std.testing.expectEqualDeep(case[1], @as(?[]const u8, got.content_security_policy));
    }

    const large = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/large", .{srv.port});
    try std.testing.expectError(error.ResponseHeadersTooLarge, fetch(gpa, io, large, .{ .max_header_bytes = 1024 }));

    // Kept without a policy, then revalidated with one, then sent with one: no later hit lacks it.
    cache_test_hits.store(0, .release);
    var http_cache = cache_mod.HttpCache.init(gpa, .{});
    defer http_cache.deinit();
    const cached = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/cached", .{srv.port});
    for ([_]i64{ 1000, 1050, 1051, 1052 }, 0..) |now_sec, index| {
        errdefer std.debug.print("fetch {d}\n", .{index});
        var got = try fetch(gpa, io, cached, .{ .cache = &http_cache, .now_sec = now_sec });
        defer got.deinit();
        try std.testing.expectEqualStrings("OK", got.body);
        try std.testing.expectEqual(index == 1, got.revalidated);
        try std.testing.expectEqualDeep(if (index == 0) null else @as(?[]const u8, "script-src 'none'"), @as(?[]const u8, got.content_security_policy));
    }
}

test "live loopback revalidation that runs out of memory leaves no cached body without its new policy" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var srv = try TestServer.start(io, testHandlerSecurityPolicy, 256);
    try srv.spawn();
    defer srv.finish();
    var url_buf: [128]u8 = undefined;
    const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/cached", .{srv.port});
    var fail_index: usize = 0;
    while (fail_index < 64) : (fail_index += 1) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        cache_test_hits.store(0, .release);
        var http_cache = cache_mod.HttpCache.init(gpa, .{});
        defer http_cache.deinit();
        var first = try fetch(gpa, io, url, .{ .cache = &http_cache, .now_sec = 1000 });
        first.deinit();
        var failing: std.testing.FailingAllocator = .init(gpa, .{ .fail_index = fail_index });
        const failed = if (fetch(failing.allocator(), io, url, .{ .cache = &http_cache, .now_sec = 1050 })) |got| blk: {
            var response = got;
            response.deinit();
            break :blk false;
        } else |_| true;
        var next = try fetch(gpa, io, url, .{ .cache = &http_cache, .now_sec = 1051 });
        defer next.deinit();
        try std.testing.expectEqualDeep(@as(?[]const u8, "script-src 'none'"), @as(?[]const u8, next.content_security_policy));
        if (!failed) break;
    }
    // The policy and the body copy at least.
    try std.testing.expect(fail_index >= 2 and fail_index < 64);
}

fn exchangeWithPolicies(allocator: std.mem.Allocator, ending: []const u8) !void {
    var raw_buf: [512]u8 = undefined;
    var reader: std.Io.Reader = .fixed(try std.fmt.bufPrint(&raw_buf, "HTTP/1.1 200 OK\r\nContent-Security-Policy: a\r\nContent-Security-Policy: b\r\n{s}", .{ending}));
    var out: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&out);
    const target = try ParsedUrl.parse("http://127.0.0.1/");
    const hop = try executeHttp1Exchange(allocator, &reader, &writer, null, &target, .GET, "", null, null, null, null, false, null, true, 0, .{ .max_response_bytes = 64 });
    defer hop.deinit(allocator);
    try std.testing.expectEqualStrings("a, b", hop.content_security_policy.?);
}

test "a security policy is freed when the response fails after it, and an allocation failure fails the response" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, exchangeWithPolicies, .{"Content-Length: 2\r\n\r\nOK"});
    try std.testing.expectError(error.InvalidContentLength, exchangeWithPolicies(std.testing.allocator, "Content-Length: x\r\n\r\n"));
    try std.testing.expectError(error.IncompleteResponse, exchangeWithPolicies(std.testing.allocator, "Content-Length: 3\r\n\r\nOK"));
}

test "network policy blocks public ip by default and blocks ssrf ips in public_web mode" {
    try std.testing.expectError(
        error.NonLoopbackBlocked,
        fetch(std.testing.allocator, std.testing.io, "https://93.184.216.34/", .{}),
    );
    try std.testing.expectError(
        error.PrivateIpBlocked,
        fetch(std.testing.allocator, std.testing.io, "http://169.254.169.254/latest/meta-data/", .{ .policy = .public_web }),
    );
    try std.testing.expectError(
        error.PrivateIpBlocked,
        fetch(std.testing.allocator, std.testing.io, "http://127.0.0.1:8080/", .{ .policy = .public_web }),
    );
}
