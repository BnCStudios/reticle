const std = @import("std");
const http_wire = @import("http_wire.zig");
const cors = @import("cors.zig");
const streaming = @import("streaming.zig");
const cache = @import("cache.zig");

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
