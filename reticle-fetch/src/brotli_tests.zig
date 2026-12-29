//! Brotli bodies, which a request offers to take over TLS only.

const std = @import("std");
const certificate = @import("test_certificate.zig");
const Origin = @import("test_origin.zig").Origin;
const Network = @import("network.zig").Network;
const fetch = @import("client.zig").fetch;

const io = std.testing.io;
const gpa = std.testing.allocator;
const Writer = std.Io.Writer;

const word: [20][8]u8 = @splat("reticle ".*);
const page = "<p>caf\u{e9} " ++ @as(*const [160]u8, @ptrCast(&word)) ++ "</p>";
const packed_page = "\x1b\xac\x00\xf8\x9d\x07\x76\x4c\x7a\x40\xeb\xe0\x2f\xd6\x20\x3c\x72\xa9\xd2\x27\x0c\x2e\xc7\xcc\xe8\xba\x2c\x8d\x6d\x58\x09\xa2\x60\x39\xe0\x4c\x27\xa7\x9e\x58\xc1\x0a";
/// 1 MiB of the letter Z.
const bomb = "\x5b\xff\xff\x8f\x5f\x42\x2b\x1e\x0b\x04\x72\xef\x1f\x00";
const bomb_bytes = 1024 * 1024;

fn answer(request: []const u8, out: *Writer) Writer.Error!void {
    const offered = "\r\nAccept-Encoding: gzip, deflate, br\r\n";
    const body = if (std.mem.startsWith(u8, request, "GET /page "))
        packed_page
    else if (std.mem.startsWith(u8, request, "GET /bomb "))
        bomb
    else if (std.mem.startsWith(u8, request, "GET /cut "))
        packed_page[0 .. packed_page.len / 2]
    else
        return out.writeAll("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
    if (std.mem.indexOf(u8, request, offered) == null) return out.writeAll("HTTP/1.1 406 No br\r\nContent-Length: 0\r\n\r\n");
    try out.print("HTTP/1.1 200 OK\r\nContent-Encoding: br\r\nContent-Length: {d}\r\n\r\n{s}", .{ body.len, body });
}

test "a brotli page arrives decoded over TLS, and one that grows too much or is cut does not" {
    const ca = try certificate.authority("Test CA", 1);
    const leaf = try certificate.issue(&ca, "localhost");
    var origin: Origin = undefined;
    try origin.start(&leaf, answer);
    defer origin.stop();
    var network: Network = try .trusting(gpa, try certificate.bundleOf(gpa, &ca));
    defer network.deinit(io);
    var buf: [128]u8 = undefined;

    for (0..2) |_| {
        var response = try fetch(gpa, io, origin.url(&buf, "localhost", "/page"), .{ .network = &network });
        defer response.deinit();
        try std.testing.expectEqual(200, response.status);
        try std.testing.expectEqual(.br, response.content_encoding);
        try std.testing.expectEqualStrings(page, response.body);
    }
    // The end of a decoded body is the end of the response, so the connection serves again.
    try origin.expectCounts(2, 1);

    const url = origin.url(&buf, "localhost", "/bomb");
    var whole = try fetch(gpa, io, url, .{ .network = &network, .max_response_bytes = bomb_bytes });
    defer whole.deinit();
    try std.testing.expectEqual(bomb_bytes, whole.body.len);
    try std.testing.expect(std.mem.trimStart(u8, whole.body, "Z").len == 0);
    try std.testing.expectError(error.DecompressionOverflow, fetch(gpa, io, url, .{ .network = &network, .max_response_bytes = bomb_bytes - 1 }));
    try std.testing.expectError(error.DecompressionRatioExceeded, fetch(gpa, io, url, .{ .network = &network, .max_response_bytes = bomb_bytes, .max_decompression_ratio = 1000 }));
    try std.testing.expectError(error.DecompressionFailed, fetch(gpa, io, origin.url(&buf, "localhost", "/cut"), .{ .network = &network }));
}

test "brotli is not offered without TLS" {
    var origin: Origin = undefined;
    try origin.start(null, answer);
    defer origin.stop();
    var buf: [128]u8 = undefined;
    var response = try fetch(gpa, io, origin.url(&buf, "127.0.0.1", "/page"), .{});
    defer response.deinit();
    try std.testing.expectEqual(406, response.status);
}
