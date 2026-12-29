const std = @import("std");

pub const max_mime_bytes: usize = 64;
pub const max_charset_bytes: usize = 32;

pub const MediaKind = enum {
    html,
    css,
    javascript,
    json,
    png,
    jpeg,
    gif,
    webp,
    svg,
    plain,
    octet_stream,
};

pub const ContentType = struct {
    mime_buf: [max_mime_bytes]u8 = @splat(0),
    mime_len: usize = 0,
    charset_buf: [max_charset_bytes]u8 = @splat(0),
    charset_len: usize = 0,
    kind: MediaKind = .octet_stream,

    pub fn mime(self: *const ContentType) []const u8 {
        return self.mime_buf[0..self.mime_len];
    }

    pub fn charset(self: *const ContentType) []const u8 {
        return self.charset_buf[0..self.charset_len];
    }

    pub fn parse(raw: []const u8) ContentType {
        var out: ContentType = .{};
        var parts = std.mem.splitScalar(u8, raw, ';');
        const first = std.mem.trim(u8, parts.next() orelse "", " \t\r\n");
        const mn = @min(first.len, max_mime_bytes);
        for (first[0..mn], 0..) |ch, i| out.mime_buf[i] = std.ascii.toLower(ch);
        out.mime_len = mn;

        while (parts.next()) |param| {
            const p = std.mem.trim(u8, param, " \t\r\n");
            const eq = std.mem.indexOfScalar(u8, p, '=') orelse continue;
            const k = std.mem.trim(u8, p[0..eq], " \t");
            if (std.ascii.eqlIgnoreCase(k, "charset")) {
                var v = std.mem.trim(u8, p[eq + 1 ..], " \t");
                if (v.len >= 2 and ((v[0] == '"' and v[v.len - 1] == '"') or (v[0] == '\'' and v[v.len - 1] == '\''))) {
                    v = v[1 .. v.len - 1];
                }
                const cn = @min(v.len, max_charset_bytes);
                for (v[0..cn], 0..) |ch, i| out.charset_buf[i] = std.ascii.toLower(ch);
                out.charset_len = cn;
            }
        }

        const m = out.mime();
        if (std.mem.eql(u8, m, "text/html") or std.mem.eql(u8, m, "application/xhtml+xml")) {
            out.kind = .html;
        } else if (std.mem.eql(u8, m, "text/css")) {
            out.kind = .css;
        } else if (std.mem.eql(u8, m, "application/javascript") or std.mem.eql(u8, m, "text/javascript")) {
            out.kind = .javascript;
        } else if (std.mem.eql(u8, m, "application/json")) {
            out.kind = .json;
        } else if (std.mem.eql(u8, m, "image/png")) {
            out.kind = .png;
        } else if (std.mem.eql(u8, m, "image/jpeg") or std.mem.eql(u8, m, "image/jpg")) {
            out.kind = .jpeg;
        } else if (std.mem.eql(u8, m, "image/gif")) {
            out.kind = .gif;
        } else if (std.mem.eql(u8, m, "image/webp")) {
            out.kind = .webp;
        } else if (std.mem.eql(u8, m, "image/svg+xml")) {
            out.kind = .svg;
        } else if (std.mem.eql(u8, m, "text/plain")) {
            out.kind = .plain;
        } else {
            out.kind = .octet_stream;
        }
        return out;
    }
};

test "ContentType parses mime and charset cleanly" {
    const ct1 = ContentType.parse("Text/HTML; Charset=\"UTF-8\"");
    try std.testing.expectEqualStrings("text/html", ct1.mime());
    try std.testing.expectEqualStrings("utf-8", ct1.charset());
    try std.testing.expectEqual(MediaKind.html, ct1.kind);

    const ct2 = ContentType.parse("image/png");
    try std.testing.expectEqual(MediaKind.png, ct2.kind);
    try std.testing.expectEqualStrings("", ct2.charset());

    const ct3 = ContentType.parse("application/javascript; charset=utf-8");
    try std.testing.expectEqual(MediaKind.javascript, ct3.kind);
}
