//! What answers may do, and what of a request reaches the server.

const std = @import("std");
const storage = @import("storage");
const Header = @import("headers.zig").Header;
const Network = @import("network.zig").Network;
const Origin = @import("test_origin.zig").Origin;
const RequestOptions = @import("request.zig").RequestOptions;
const fetch = @import("client.zig").fetch;

const io = std.testing.io;
const gpa = std.testing.allocator;
const Writer = std.Io.Writer;

const Reply = struct { path: []const u8, bytes: []const u8 };
const ok = "HTTP/1.1 200 OK\r\n";

fn answerWith(comptime replies: []const Reply) @FieldType(Origin, "answer") {
    return struct {
        fn answer(request: []const u8, out: *Writer) Writer.Error!void {
            var words = std.mem.splitScalar(u8, request, ' ');
            _ = words.first();
            const path = words.next().?;
            inline for (replies) |reply| if (std.mem.eql(u8, reply.path, path)) return out.writeAll(reply.bytes);
            try out.print(ok ++ "Content-Length: {d}\r\n\r\n{s}", .{ request.len, request });
        }
    }.answer;
}

const long_line: [8192]u8 = @splat('1');
const pad: [16 * 1024]u8 = @splat('p');

const refused = [_]struct { reply: Reply, expected: anyerror, opts: RequestOptions = .{} }{
    .{ .reply = .{ .path = "/chunk-line", .bytes = ok ++ "Transfer-Encoding: chunked\r\n\r\n" ++ long_line }, .expected = error.InvalidChunkedEncoding },
    .{ .reply = .{ .path = "/chunk-size", .bytes = ok ++ "Transfer-Encoding: chunked\r\n\r\nxyz\r\n" }, .expected = error.InvalidChunkedEncoding },
    .{ .reply = .{ .path = "/chunk-too-large", .bytes = ok ++ "Transfer-Encoding: chunked\r\n\r\n2000\r\n" ++ long_line }, .expected = error.ResponseBodyTooLarge, .opts = .{ .max_response_bytes = 1000 } },
    .{ .reply = .{ .path = "/too-large", .bytes = ok ++ "Content-Length: 1001\r\n\r\n" ++ long_line[0..1001] }, .expected = error.ResponseBodyTooLarge, .opts = .{ .max_response_bytes = 1000 } },
    .{ .reply = .{ .path = "/not-gzip", .bytes = ok ++ "Content-Encoding: gzip\r\nContent-Length: 4\r\n\r\nplain" }, .expected = error.DecompressionFailed },
    .{ .reply = .{ .path = "/unknown-coding", .bytes = ok ++ "Content-Encoding: rot13\r\nContent-Length: 2\r\n\r\nbx" }, .expected = error.UnsupportedContentEncoding },
    .{ .reply = .{ .path = "/upgrade", .bytes = "HTTP/1.1 101 Switching Protocols\r\n\r\n" }, .expected = error.UnsupportedUpgrade },
    .{ .reply = .{ .path = "/head-too-large", .bytes = ok ++ "X: " ++ pad ++ "\r\n\r\n" }, .expected = error.ResponseHeadersTooLarge },
    .{ .reply = .{ .path = "/many-headers", .bytes = ok ++ repeated("X: a\r\n", 128) ++ "Content-Length: 0\r\n\r\n" }, .expected = error.TooManyHeaders },
    .{ .reply = .{ .path = "/folded", .bytes = ok ++ "X: a\r\n b\r\nContent-Length: 0\r\n\r\n" }, .expected = error.InvalidHeaderName },
    .{ .reply = .{ .path = "/space-in-name", .bytes = ok ++ "Content-Length : 0\r\n\r\n" }, .expected = error.InvalidHeaderName },
    .{ .reply = .{ .path = "/no-http", .bytes = "SSH-2.0-OpenSSH_9.6\r\n\r\n" }, .expected = error.InvalidHttpResponse },
    .{ .reply = .{ .path = "/lengths", .bytes = ok ++ "Content-Length: 2, 3\r\n\r\nok" }, .expected = error.InvalidContentLength },
    .{ .reply = .{ .path = "/unequal", .bytes = ok ++ "Content-Length: 2\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nok" }, .expected = error.InvalidContentLength },
    .{ .reply = .{ .path = "/bad-coding", .bytes = ok ++ "Content-Length: 2\r\nTransfer-Encoding: xchunked\r\n\r\nok" }, .expected = error.InvalidTransferEncoding },
    .{ .reply = .{ .path = "/still-bad", .bytes = ok ++ "Content-Length: 2\r\nContent-Length: 2\r\nBad Name: x\r\n\r\nok" }, .expected = error.InvalidHeaderName },
    .{ .reply = .{ .path = "/count", .bytes = ok ++ "Content-Length: 2\r\nContent-Length: 2\r\n\r\nok" }, .opts = .{ .max_header_count = 1 }, .expected = error.TooManyHeaders },
    .{ .reply = .{ .path = "/size", .bytes = ok ++ "X: " ++ pad[0..970] ++ "\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\nok" }, .opts = .{ .max_header_bytes = 1024 }, .expected = error.ResponseHeadersTooLarge },
    .{ .reply = .{ .path = "/interim", .bytes = repeated("HTTP/1.1 103 Hints\r\n\r\n", 9) }, .expected = error.ResponseHeadersTooLarge },
};

fn repeated(comptime text: []const u8, comptime count: usize) *const [text.len * count]u8 {
    return @ptrCast(&@as([count][text.len]u8, @splat(text[0..text.len].*)));
}

test "a hostile answer is refused with a name for what is wrong, and ends its connection" {
    const replies = comptime blk: {
        var all: [refused.len]Reply = undefined;
        for (&all, refused) |*reply, case| reply.* = case.reply;
        break :blk all;
    };
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&replies));
    defer origin.stop();
    var network: Network = .init(gpa);
    defer network.deinit(io);
    var buf: [128]u8 = undefined;
    for (refused, 1..) |case, n| {
        errdefer std.debug.print("answer: {s}\n", .{case.reply.path});
        var opts = case.opts;
        opts.network = &network;
        try std.testing.expectError(case.expected, fetch(gpa, io, origin.url(&buf, "127.0.0.1", case.reply.path), opts));
        try origin.expectCounts(n, n);
    }
}

fn compressible(_: []const u8, out: *Writer) Writer.Error!void {
    var packed_buf: [4096]u8 = undefined;
    var fixed: Writer = .fixed(&packed_buf);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var gzip = std.compress.flate.Compress.Huffman.init(&fixed, &window, .gzip) catch unreachable;
    gzip.writer.splatByteAll('Z', 16 * 1024) catch unreachable;
    gzip.finish() catch unreachable;
    try out.print(ok ++ "Content-Encoding: gzip\r\nContent-Length: {d}\r\n\r\n{s}", .{ fixed.end, fixed.buffered() });
}

test "a body that grows more than the caller allows is stopped by its size and by its ratio" {
    var origin: Origin = undefined;
    try origin.start(null, compressible);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    const url = origin.url(&buf, "127.0.0.1", "/");
    // It grows about eightfold.
    var response = try fetch(gpa, io, url, .{ .max_response_bytes = 16 * 1024, .max_decompression_ratio = 100 });
    defer response.deinit();
    try std.testing.expectEqual(16 * 1024, response.body.len);
    try std.testing.expectEqual(.gzip, response.content_encoding);
    try std.testing.expectError(error.DecompressionRatioExceeded, fetch(gpa, io, url, .{ .max_decompression_ratio = 4 }));
    try std.testing.expectError(error.DecompressionOverflow, fetch(gpa, io, url, .{ .max_response_bytes = 16 * 1024 - 1 }));
}

test "every cookie of a response is kept, also when its body fails" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{
        .{ .path = "/set", .bytes = ok ++ "Set-Cookie: a=1\r\nX: y\r\nset-cookie: b=2, c=3\r\nSet-Cookie: d=4\r\nContent-Length: 0\r\n\r\n" },
        .{ .path = "/broken", .bytes = ok ++ "Set-Cookie: e=5\r\nTransfer-Encoding: chunked\r\n\r\nxyz\r\n" },
    }));
    defer origin.stop();
    var buf: [128]u8 = undefined;
    var jar: storage.CookieJar = .init(gpa, .{});
    defer jar.deinit();
    var first = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/set"), .{ .cookies = &jar });
    first.deinit();
    try std.testing.expectError(error.InvalidChunkedEncoding, fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/broken"), .{ .cookies = &jar }));
    var second = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/show"), .{ .cookies = &jar });
    defer second.deinit();
    for ([_][]const u8{ "a=1", "b=2, c=3", "d=4", "e=5" }) |cookie| {
        errdefer std.debug.print("cookie {s} in:\n{s}\n", .{ cookie, second.body });
        try std.testing.expect(std.mem.indexOf(u8, second.body, cookie) != null);
    }
}

test "a server without TLS neither changes nor makes a secure cookie, and an old one goes" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{.{ .path = "/set", .bytes = ok ++ "Set-Cookie: safe=stolen; Path=/\r\nSet-Cookie: made=1; Secure\r\n" ++
        "Set-Cookie: old=2; Expires=Thu, 01 Jan 1970 00:00:10 GMT\r\nSet-Cookie: new=3; Expires=Fri, 01 Jan 2100 00:00:00 GMT\r\nContent-Length: 0\r\n\r\n" }}));
    defer origin.stop();
    var buf: [128]u8 = undefined;
    var jar: storage.CookieJar = .init(gpa, .{});
    defer jar.deinit();
    const now_sec = 1_700_000_000;
    try std.testing.expectEqual(.stored, try jar.setCookie("https://127.0.0.1/", "safe=1; Path=/; Secure", now_sec, true));
    try std.testing.expectEqual(.stored, try jar.setCookie("http://127.0.0.1/", "old=1", now_sec, true));
    var first = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/set"), .{ .cookies = &jar, .now_sec = now_sec });
    first.deinit();
    var second = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/show"), .{ .cookies = &jar, .now_sec = now_sec });
    defer second.deinit();
    errdefer std.debug.print("{s}\n", .{second.body});
    try std.testing.expect(std.mem.indexOf(u8, second.body, "Cookie: new=3\r\n") != null);
    const kept = try jar.cookieHeaderAlloc(gpa, "https://127.0.0.1/", now_sec, .{});
    defer gpa.free(kept);
    try std.testing.expectEqualStrings("safe=1; new=3", kept);
}

test "a clean head can use all 128 fields" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{.{ .path = "/", .bytes = ok ++ repeated("X: a\r\n", 127) ++ "Content-Length: 2\r\n\r\nok" }}));
    defer origin.stop();
    var buf: [128]u8 = undefined;
    var response = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/"), .{});
    defer response.deinit();
    try std.testing.expectEqual(128, response.headers.items.len);
    try std.testing.expectEqualStrings("ok", response.body);
}

test "identical lengths keep one field and spend the connection" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{
        .{ .path = "/same", .bytes = ok ++ "Content-Length: 2\r\nX: a\r\ncontent-length:\t2 \r\nContent-Length: 2\r\nY: b\r\n\r\nok" },
        .{ .path = "/hints", .bytes = "HTTP/1.1 103 Early Hints\r\nContent-Length: 0\r\nContent-Length: 0\r\n\r\n" ++ ok ++ "Content-Length: 2\r\nX: a\r\nY: b\r\n\r\nok" },
    }));
    defer origin.stop();
    var network: Network = .init(gpa);
    defer network.deinit(io);
    var buf: [128]u8 = undefined;
    for ([_][]const u8{ "/same", "/hints", "/same" }) |path| {
        var response = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", path), .{ .network = &network });
        defer response.deinit();
        try std.testing.expectEqualStrings("ok", response.body);
        try std.testing.expectEqualStrings(ok ++ "Content-Length: 2\r\nX: a\r\nY: b\r\n\r\n", response.headers.text);
    }
    try origin.expectCounts(3, 3);
}

test "chunked answers drop every length and spend the connection" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{
        .{ .path = "/before", .bytes = ok ++ "Content-Length: 9\r\ntransfer-encoding: Chunked \r\n\r\n2\r\nok\r\n0\r\n\r\n" },
        .{ .path = "/after", .bytes = ok ++ "Transfer-Encoding: chunked\r\nContent-Length: 9\r\nContent-Length: 9\r\n\r\n2\r\nok\r\n0\r\n\r\n" },
    }));
    defer origin.stop();
    var network: Network = .init(gpa);
    defer network.deinit(io);
    var buf: [128]u8 = undefined;
    for ([_][]const u8{ "/before", "/after", "/before" }) |path| {
        var response = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", path), .{ .network = &network });
        defer response.deinit();
        try std.testing.expect(response.was_chunked);
        try std.testing.expectEqualStrings("ok", response.body);
        try std.testing.expect(response.headers.get("content-length") == null);
    }
    try origin.expectCounts(3, 3);
}

test "bytes after a response do not become the answer to the next request" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{.{ .path = "/more", .bytes = ok ++ "Content-Length: 2\r\n\r\nok" ++ ok ++ "Content-Length: 6\r\n\r\npoison" }}));
    defer origin.stop();
    var network: Network = .init(gpa);
    defer network.deinit(io);
    var buf: [128]u8 = undefined;
    for ([_][]const u8{ "/more", "/next" }) |path| {
        var response = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", path), .{ .network = &network });
        defer response.deinit();
        try std.testing.expect(std.mem.indexOf(u8, response.body, "poison") == null);
    }
    try origin.expectCounts(2, 2);
}

test "a caller sends headers of its own and sees all that came" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{.{ .path = "/moved", .bytes = "HTTP/1.1 302 Found Elsewhere\r\nLocation: /there\r\nX-One: a \r\nx-one:b\r\nContent-Length: 0\r\n\r\n" }}));
    defer origin.stop();
    var buf: [128]u8 = undefined;
    var moved = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/moved"), .{ .keep_redirects = true });
    defer moved.deinit();
    try std.testing.expectEqual(302, moved.status);
    try std.testing.expectEqualStrings("Found Elsewhere", moved.headers.reason);
    try std.testing.expectEqual(4, moved.headers.items.len);
    try std.testing.expectEqualStrings("/there", moved.headers.get("location").?);
    try std.testing.expectEqualStrings("a", moved.headers.items[1].value);
    try std.testing.expectEqualStrings("b", moved.headers.items[2].value);
    try std.testing.expectEqual(origin.server.socket.address, moved.peer.?);

    const url = origin.url(&buf, "127.0.0.1", "/echo");
    var got = try fetch(gpa, io, url, .{ .method = .PATCH, .headers = &.{ .{ .name = "x-own", .value = "1" }, .{ .name = "user-agent", .value = "mine" } } });
    defer got.deinit();
    try std.testing.expect(std.mem.startsWith(u8, got.body, "PATCH /echo HTTP/1.1\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, got.body, "\r\nContent-Length: 0\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got.body, "\r\nx-own: 1\r\nuser-agent: mine\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, got.body, "User-Agent") == null);

    for ([_]Header{ .{ .name = "", .value = "" }, .{ .name = "a", .value = "b\r\nc: d" }, .{ .name = "Host", .value = "elsewhere" } }) |bad| {
        try std.testing.expectError(error.InvalidHeaderValue, fetch(gpa, io, url, .{ .headers = &.{bad} }));
    }
    for ([_]RequestOptions{ .{ .referer = "a\r\nb: c" }, .{ .user_agent = "a\nb" }, .{ .content_type = "a\r\nb: c" }, .{ .authorization = "\x00" } }) |bad| {
        try std.testing.expectError(error.InvalidHeaderValue, fetch(gpa, io, url, bad));
    }
    try origin.expectCounts(2, 2);
}

fn toOther(request: []const u8, out: *Writer) Writer.Error!void {
    if (!std.mem.startsWith(u8, request, "GET /leave ")) return answerWith(&.{})(request, out);
    const host = request[std.mem.indexOf(u8, request, "Host: ").? + "Host: ".len ..];
    const port = host[std.mem.indexOfScalar(u8, host, ':').? + 1 .. std.mem.indexOf(u8, host, "\r\n").?];
    try out.print("HTTP/1.1 307 Away\r\nLocation: http://localhost:{s}/end\r\nContent-Length: 0\r\n\r\n", .{port});
}

test "credentials among a caller's own headers do not follow it to another origin" {
    var origin: Origin = undefined;
    try origin.start(null, toOther);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    const headers = [_]Header{ .{ .name = "x-own", .value = "kept" }, .{ .name = "authorization", .value = "secret" }, .{ .name = "cookie", .value = "secret" }, .{ .name = "Proxy-Authorization", .value = "secret" } };
    for ([_][]const u8{ "/stay", "/leave" }) |path| {
        var got = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", path), .{ .headers = &headers });
        defer got.deinit();
        try std.testing.expect(std.mem.indexOf(u8, got.body, "kept") != null);
        try std.testing.expectEqual(@as(usize, if (path.len == 5) 3 else 0), std.mem.count(u8, got.body, "secret"));
    }
}

fn silent(_: []const u8, out: *Writer) Writer.Error!void {
    try out.writeAll(ok ++ "Content-Length: 9\r\n\r\nhalf");
}

test "a peer that falls silent is left when either limit is reached, and when the caller cancels" {
    var origin: Origin = undefined;
    try origin.start(null, silent);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    const url = origin.url(&buf, "127.0.0.1", "/");
    for ([_]RequestOptions{ .{ .timeout_ms = 80 }, .{ .idle_timeout_ms = 80 } }) |opts| {
        const began = std.Io.Clock.awake.now(io);
        try std.testing.expectError(error.Timeout, fetch(gpa, io, url, opts));
        const took = began.untilNow(io, .awake).toMilliseconds();
        try std.testing.expect(took >= 75 and took < 5000);
    }
    var task = try io.concurrent(fetch, .{ gpa, io, url, RequestOptions{ .timeout_ms = 60_000 } });
    try io.sleep(.fromMilliseconds(50), .awake);
    try std.testing.expectError(error.Canceled, task.cancel(io));
}

test "a host that only looks like a name for this machine is refused" {
    for ([_][]const u8{ "http://2130706433/", "http://0x7f.1/", "http://127.1/", "http://user@127.0.0.1/" }) |url| {
        errdefer std.debug.print("url: {s}\n", .{url});
        try std.testing.expectError(error.InvalidUrl, fetch(gpa, io, url, .{ .policy = .public_web }));
    }
    try std.testing.expectError(error.PrivateIpBlocked, fetch(gpa, io, "http://[::ffff:127.0.0.1]/", .{ .policy = .public_web }));
}

fn fetchAll(allocator: std.mem.Allocator, url: []const u8) !void {
    var response = try fetch(allocator, io, url, .{});
    defer response.deinit();
    try std.testing.expectEqualStrings("a, b", response.content_security_policy.?);
    try std.testing.expectEqualStrings("ok", response.body);
}

test "a request that runs out of memory at any point says so and loses nothing" {
    var origin: Origin = undefined;
    try origin.start(null, answerWith(&.{.{ .path = "/", .bytes = ok ++ "Content-Security-Policy: a\r\nContent-Security-Policy:\r\nContent-Security-Policy: b\r\nContent-Length: 2\r\n\r\nok" }}));
    defer origin.stop();
    var buf: [128]u8 = undefined;
    try std.testing.checkAllAllocationFailures(gpa, fetchAll, .{origin.url(&buf, "127.0.0.1", "/")});
}
