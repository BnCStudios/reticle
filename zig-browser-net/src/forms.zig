const std = @import("std");
const assert = std.debug.assert;
const url_mod = @import("url.zig");

pub const max_form_encoded_bytes: usize = 64 * 1024;

pub const FormError = error{
    FormTooLarge,
    BufferTooSmall,
    UnsupportedFormMethod,
};

pub const FormField = struct {
    name: []const u8,
    value: []const u8,
};

pub const FormMethod = enum {
    GET,
    POST,
};

/// The bytes of a name or value as a form sends them: every line break is CR LF (HTML, "convert to a
/// list of name-value pairs").
pub const Sent = struct {
    text: []const u8,
    at: usize = 0,
    owes_line_feed: bool = false,

    pub fn next(self: *Sent) ?u8 {
        if (self.owes_line_feed) {
            self.owes_line_feed = false;
            return '\n';
        }
        if (self.at == self.text.len) return null;
        const c = self.text[self.at];
        self.at += 1;
        if (c != '\r' and c != '\n') return c;
        if (c == '\r' and self.at < self.text.len and self.text[self.at] == '\n') self.at += 1;
        self.owes_line_feed = true;
        return '\r';
    }
};

/// Serializes `fields` as `application/x-www-form-urlencoded` per WHATWG URL §5.2:
/// - Space (`0x20`) -> `+`
/// - `A-Z`, `a-z`, `0-9`, `*`, `-`, `.`, `_` -> literal
/// - All other bytes -> uppercase `%XX`
pub fn encodeFormUrlEncoded(fields: []const FormField, out: []u8) FormError![]const u8 {
    var pos: usize = 0;
    for (fields, 0..) |field, idx| {
        if (idx > 0) {
            if (pos + 1 > out.len) return error.BufferTooSmall;
            out[pos] = '&';
            pos += 1;
        }
        pos = try writeFormComponent(field.name, out, pos);
        if (pos + 1 > out.len) return error.BufferTooSmall;
        out[pos] = '=';
        pos += 1;
        pos = try writeFormComponent(field.value, out, pos);
    }
    return out[0..pos];
}

pub fn encodeFormUrlEncodedAlloc(
    allocator: std.mem.Allocator,
    fields: []const FormField,
    max_bytes: usize,
) ![]u8 {
    const cap = @min(max_bytes, max_form_encoded_bytes);
    var total: usize = 0;
    for (fields, 0..) |field, idx| {
        if (idx > 0) total += 1;
        total += encodedComponentLen(field.name) + 1 + encodedComponentLen(field.value);
        if (total > cap) return error.FormTooLarge;
    }
    const buf = try allocator.alloc(u8, total);
    errdefer allocator.free(buf);
    const slice = try encodeFormUrlEncoded(fields, buf);
    assert(slice.len == total);
    return buf;
}

fn encodedComponentLen(s: []const u8) usize {
    var n: usize = 0;
    var sent: Sent = .{ .text = s };
    while (sent.next()) |ch| {
        if (isFormLiteral(ch) or ch == ' ') {
            n += 1;
        } else {
            n += 3;
        }
    }
    return n;
}

fn writeFormComponent(s: []const u8, out: []u8, start: usize) FormError!usize {
    var pos = start;
    var sent: Sent = .{ .text = s };
    while (sent.next()) |ch| {
        if (ch == ' ') {
            if (pos + 1 > out.len) return error.BufferTooSmall;
            out[pos] = '+';
            pos += 1;
        } else if (isFormLiteral(ch)) {
            if (pos + 1 > out.len) return error.BufferTooSmall;
            out[pos] = ch;
            pos += 1;
        } else {
            if (pos + 3 > out.len) return error.BufferTooSmall;
            out[pos] = '%';
            out[pos + 1] = "0123456789ABCDEF"[@as(usize, ch >> 4)];
            out[pos + 2] = "0123456789ABCDEF"[@as(usize, ch & 0x0f)];
            pos += 3;
        }
    }
    return pos;
}

fn isFormLiteral(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '*' or ch == '-' or ch == '.' or ch == '_';
}

/// Builds the resolved target URL for a `<form method="get">` submission.
pub fn buildFormGetUrl(
    doc_url: *const url_mod.Url,
    base_href: ?[]const u8,
    action: []const u8,
    fields: []const FormField,
    out: []u8,
) ![]const u8 {
    var resolved = try url_mod.Url.resolveWithBaseHref(doc_url, base_href, action);
    var encoded_buf: [url_mod.max_query_bytes]u8 = undefined;
    const encoded = encodeFormUrlEncoded(fields, &encoded_buf) catch return error.FormTooLarge;

    if (encoded.len > url_mod.max_query_bytes) return error.FormTooLarge;
    @memcpy(resolved.query_buf[0..encoded.len], encoded);
    resolved.query_len = encoded.len;
    resolved.has_query = encoded.len > 0;
    resolved.has_fragment = false;
    resolved.fragment_len = 0;

    return try resolved.formatHref(out);
}

test "encodeFormUrlEncoded encodes spaces reserved and non-ascii bytes" {
    const fields = [_]FormField{
        .{ .name = "q", .value = "hello world & more=100%" },
        .{ .name = "safe", .value = "A-Z_0.9*" },
    };
    var buf: [256]u8 = undefined;
    const enc = try encodeFormUrlEncoded(&fields, &buf);
    try std.testing.expectEqualStrings("q=hello+world+%26+more%3D100%25&safe=A-Z_0.9*", enc);

    const alloc_enc = try encodeFormUrlEncodedAlloc(std.testing.allocator, &fields, 256);
    defer std.testing.allocator.free(alloc_enc);
    try std.testing.expectEqualStrings(enc, alloc_enc);
}

test "every line break in a form is sent as CR LF" {
    var buf: [64]u8 = undefined;
    const fields = [_]FormField{ .{ .name = "a\nb", .value = "1\r2\r\n3\n\n4\n\r" }, .{ .name = "c", .value = "" } };
    const expected = "a%0D%0Ab=1%0D%0A2%0D%0A3%0D%0A%0D%0A4%0D%0A%0D%0A&c=";
    var small: [expected.len - 1]u8 = undefined;
    try std.testing.expectError(error.BufferTooSmall, encodeFormUrlEncoded(&fields, &small));
    try std.testing.expectEqualStrings(expected, try encodeFormUrlEncoded(&fields, &buf));
    try std.testing.expectEqualStrings(expected, try encodeFormUrlEncoded(&fields, buf[0..expected.len]));
    const owned = try encodeFormUrlEncodedAlloc(std.testing.allocator, &fields, 256);
    defer std.testing.allocator.free(owned);
    try std.testing.expectEqualStrings(expected, owned);
}

test "a form of a few thousand bytes fits in a URL" {
    const doc_url = try url_mod.Url.parse("https://example.com/search?old=1");
    var buf: [url_mod.max_url_bytes]u8 = undefined;
    const text: [6000]u8 = @splat('&');
    const url = try buildFormGetUrl(&doc_url, null, "find", &.{.{ .name = "q", .value = text[0..2500] }}, &buf);
    try std.testing.expectStringStartsWith(url, "https://example.com/find?q=%26%26");
    try std.testing.expectEqual("https://example.com/find?q=".len + 3 * 2500, url.len);
    try std.testing.expectError(error.FormTooLarge, buildFormGetUrl(&doc_url, null, "find", &.{.{ .name = "q", .value = &text }}, &buf));
}
