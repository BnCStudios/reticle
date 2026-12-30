//! What kind of document an answer is. The engine shows HTML, so other kinds become that, as in Chrome.

const std = @import("std");
const net = @import("net");

pub const Type = struct {
    /// In lower case, without parameters. Empty when the answer does not say.
    essence: []const u8 = "",

    /// `buf` holds what the result points to, as `value` does.
    pub fn parse(value: []const u8, buf: *[128]u8) Type {
        const end = std.mem.indexOfScalar(u8, value, ';') orelse value.len;
        const essence = std.mem.trim(u8, value[0..end], " \t");
        return .{ .essence = if (essence.len <= buf.len) std.ascii.lowerString(buf, essence) else "" };
    }
};

/// `body` as a document at `url`, which is read as `usual` when nothing says how. The caller frees the text.
pub fn toHtml(gpa: std.mem.Allocator, url: []const u8, value: ?[]const u8, body: []const u8, usual: net.charset.Encoding) !net.DocumentText {
    var buf: [128]u8 = undefined;
    const kind: Type = .parse(value orelse "", &buf);
    const shape = shapeOf(kind.essence, body) orelse return error.UnsupportedContentType;
    if (shape == .image) {
        var out: std.Io.Writer.Allocating = .init(gpa);
        errdefer out.deinit();
        try out.writer.writeAll("<!doctype html><html><head><meta name=\"viewport\" content=\"width=device-width, minimum-scale=0.1\"></head><body style=\"margin: 0px\"><img src=\"");
        try writeText(&out.writer, url);
        try out.writer.writeAll("\"></body></html>");
        return .{ .text = try out.toOwnedSlice(), .encoding = .utf8 };
    }
    const read: net.DocumentText = try .read(gpa, body, value orelse if (shape == .html) "text/html" else "text/plain", usual);
    if (shape == .html) return read;
    const text = read.text;
    defer gpa.free(text);
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    try out.writer.writeAll("<html><head><meta name=\"color-scheme\" content=\"light dark\"></head><body><pre style=\"word-wrap: break-word; white-space: pre-wrap;\">");
    // The parser drops a line break right after the tag.
    if (std.mem.startsWith(u8, text, "\n")) try out.writer.writeByte('\n');
    try writeText(&out.writer, text);
    try out.writer.writeAll("</pre></body></html>");
    return .{ .text = try out.toOwnedSlice(), .encoding = read.encoding };
}

/// Whether an answer of this type can be a document. One that does not say its type can.
pub fn canShow(value: ?[]const u8) bool {
    var buf: [128]u8 = undefined;
    return shapeOf(Type.parse(value orelse "", &buf).essence, "") != null;
}

fn shapeOf(essence: []const u8, body: []const u8) ?enum { html, text, image } {
    if (essence.len == 0) {
        if (std.mem.indexOfScalar(u8, body[0..@min(body.len, 512)], 0) != null) return null;
        const start = std.mem.trimStart(u8, body, " \t\r\n");
        return if (std.mem.startsWith(u8, start, "<")) .html else .text;
    }
    for ([_][]const u8{ "text/html", "application/xhtml+xml" }) |html| if (std.mem.eql(u8, essence, html)) return .html;
    if (std.mem.startsWith(u8, essence, "image/")) return .image;
    if (std.mem.startsWith(u8, essence, "text/") or std.mem.endsWith(u8, essence, "+json") or std.mem.endsWith(u8, essence, "+xml")) return .text;
    for ([_][]const u8{ "application/json", "application/javascript", "application/xml" }) |text| if (std.mem.eql(u8, essence, text)) return .text;
    return null;
}

fn writeText(writer: *std.Io.Writer, text: []const u8) !void {
    for (text) |c| switch (c) {
        '&' => try writer.writeAll("&amp;"),
        '<' => try writer.writeAll("&lt;"),
        '"' => try writer.writeAll("&quot;"),
        else => try writer.writeByte(c),
    };
}

test "what is no HTML is shown as text or as an image, or not at all" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { ?[]const u8, []const u8, []const u8, net.charset.Encoding }{
        .{ "Text/HTML; Charset=latin1", "\xe4", "ä", .windows1252 },
        .{ null, " <p>a", " <p>a", .koi8r },
        .{ "application/json", "{\"a\":\"<b>&\"}", "{&quot;a&quot;:&quot;&lt;b>&amp;&quot;}</pre>", .utf8 },
        .{ null, "a<b\xc1", "a&lt;bа</pre>", .koi8r },
        .{ "text/plain", "\na", ";\">\n\na</pre>", .koi8r },
        .{ "image/png", "\x89PNG", "<img src=\"http://a/&quot;x\">", .utf8 },
    };
    for (cases) |case| {
        const shown = try toHtml(gpa, "http://a/\"x", case[0], case[1], .koi8r);
        defer gpa.free(shown.text);
        errdefer std.debug.print("{s}\n", .{shown.text});
        try std.testing.expect(std.mem.indexOf(u8, shown.text, case[2]) != null);
        try std.testing.expectEqual(case[3], shown.encoding);
    }
    try std.testing.expectError(error.UnsupportedContentType, toHtml(gpa, "http://a/", "application/pdf", "x", .utf8));
    try std.testing.expectError(error.UnsupportedContentType, toHtml(gpa, "http://a/", null, "a\x00b", .utf8));
}
