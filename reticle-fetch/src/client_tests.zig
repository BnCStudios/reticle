const std = @import("std");
const net = @import("net");
const cache_mod = net.cache;
const storage = @import("storage");
const request = @import("request.zig");
const head_limit = @import("request.zig").max_header_bytes_cap;
const TestServer = @import("test_server.zig").TestServer;
const fetch = @import("client.zig").fetch;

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
        var pad: [head_limit]u8 = undefined;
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
    try std.testing.expectEqual(net.content_type.MediaKind.html, r1.content_type.kind);
    try std.testing.expectEqualStrings("<h1>Hi</h1>", r1.body);

    const url2 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/gzip", .{srv.port});
    var r2 = try fetch(std.testing.allocator, std.testing.io, url2, .{});
    defer r2.deinit();
    try std.testing.expectEqual(@as(u16, 200), r2.status);
    try std.testing.expectEqual(request.ContentEncoding.gzip, r2.content_encoding);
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

    var jar: storage.CookieJar = .init(std.testing.allocator, .{});
    defer jar.deinit();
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
    var jar2: storage.CookieJar = .init(std.testing.allocator, .{});
    defer jar2.deinit();
    try std.testing.expectEqual(.stored, try jar2.setCookie("http://127.0.0.1/", "acct=yes; Path=/account", 0, true));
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

    // 6. The response head limit applies before redirect resolution.
    const u_loc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/long-loc", .{srv.port});
    try std.testing.expectError(error.ResponseHeadersTooLarge, fetch(std.testing.allocator, std.testing.io, u_loc, .{}));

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

test "a caller has bodies go elsewhere, with a limit of their own" {
    var srv = try TestServer.start(std.testing.io, testHandlerChunkedAndGzip, 6);
    try srv.spawn();
    defer srv.finish();

    const Target = struct {
        buffer: [64]u8 = undefined,
        writer: std.Io.Writer = undefined,
        takes: bool = true,

        fn choose(ctx: *anyopaque, status: u16, headers: *const @import("headers.zig").HeaderBlock) anyerror!?*std.Io.Writer {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (status != 200 or headers.get("connection") == null) return error.Unexpected;
            self.writer = .fixed(&self.buffer);
            return if (self.takes) &self.writer else null;
        }
    };
    var url_buf: [128]u8 = undefined;
    for ([_]struct { []const u8, []const u8 }{ .{ "/chunked", "<h1>Hi</h1>" }, .{ "/gzip", "compressed-body-ok" } }) |case| {
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}{s}", .{ srv.port, case[0] });
        var target: Target = .{};
        // Smaller than the body, for which the limit of the target counts.
        var options: request.RequestOptions = .{ .max_response_bytes = 4, .body_target = .{ .ctx = &target, .choose = Target.choose, .max_bytes = 64 } };
        var response = try fetch(std.testing.allocator, std.testing.io, url, options);
        defer response.deinit();
        try std.testing.expectEqualStrings(case[1], target.writer.buffered());
        try std.testing.expectEqual(0, response.body.len);

        target.takes = false;
        const expected = if (std.mem.eql(u8, case[0], "/gzip")) error.DecompressionOverflow else error.ResponseBodyTooLarge;
        try std.testing.expectError(expected, fetch(std.testing.allocator, std.testing.io, url, options));
        options.max_response_bytes = case[1].len;
        var kept = try fetch(std.testing.allocator, std.testing.io, url, options);
        defer kept.deinit();
        try std.testing.expectEqualStrings(case[1], kept.body);
    }
}

test "a GET form at the URL limit reaches the wire and owns its final target" {
    const Handler = struct {
        fn serve(req: []const u8, writer: *std.Io.Writer, _: *std.atomic.Value(bool)) void {
            if (!std.mem.startsWith(u8, req, "GET /search?q=") or std.mem.indexOf(u8, req, "z HTTP/1.1") == null) return;
            writer.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") catch {};
        }
    };
    const a = std.testing.allocator;
    const limit = @import("request_url.zig").max_url_bytes;
    const buffer = try a.alloc(u8, limit + 4096);
    defer a.free(buffer);
    var srv = try TestServer.start(std.testing.io, Handler.serve, 1);
    srv.request_buffer = buffer;
    try srv.spawn();
    defer srv.finish();
    var buf: [64]u8 = undefined;
    const origin = try std.fmt.bufPrint(&buf, "http://127.0.0.1:{d}", .{srv.port});
    const value = try a.alloc(u8, limit - origin.len - "/search?q=".len);
    defer a.free(value);
    @memset(value, 'x');
    value[value.len - 1] = 'z';
    var response = try @import("subresource.zig").submitForm(a, std.testing.io, origin, null, "/search", .GET, &.{.{ .name = "q", .value = value }}, .{});
    defer response.deinit();
    try std.testing.expectEqual(200, response.status);
    try std.testing.expectEqual(limit - origin.len, response.final_url.path().len);
    try std.testing.expectEqualStrings(value, response.final_url.path()["/search?q=".len..]);
}
