const std = @import("std");
const http = @import("http_wire");
const dom = @import("dom");

pub fn body(raw: []const u8) ![]const u8 {
    const response = try http.parseHttp1ResponseHead(raw);
    if (response.status != 200) return error.UnsupportedStatus;
    var seen_type = false;
    for (response.headers[0..response.header_count]) |header| {
        if (dom.eq(header.name, "Content-Encoding") or dom.eq(header.name, "Transfer-Encoding")) return error.UnsupportedEncoding;
        if (!dom.eq(header.name, "Content-Type")) continue;
        if (seen_type) return error.DuplicateContentType;
        const mime = dom.trim(header.value);
        if (!dom.eq(mime, "text/html") and !dom.eq(mime, "text/html; charset=UTF-8")) return error.UnsupportedMediaType;
        seen_type = true;
    }
    if (!seen_type) return error.MissingContentType;
    const bytes = raw[response.body_offset..];
    if (response.content_length == null or response.content_length.? != bytes.len) return error.ContentLengthMismatch;
    return bytes;
}

test "only accepts a complete unencoded HTML response fixture" {
    const good = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 8\r\n\r\n<b>x</b>";
    try std.testing.expectEqualStrings("<b>x</b>", try body(good));
    try std.testing.expectError(error.ContentLengthMismatch, body(good[0 .. good.len - 1]));
    try std.testing.expectError(error.ContentLengthMismatch, body(good ++ "x"));
    try std.testing.expectError(error.UnsupportedMediaType, body("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 1\r\n\r\nx"));
    try std.testing.expectError(error.UnsupportedStatus, body("HTTP/1.1 404 Not Found\r\nContent-Type: text/html\r\nContent-Length: 1\r\n\r\nx"));
}
