//! The text of a document, read as its server, its first bytes or its kind say.

const std = @import("std");
const charset = @import("charset.zig");
const ContentType = @import("content_type.zig").ContentType;

pub const DocumentText = struct {
    /// UTF-8.
    text: []u8,
    /// What it was read from. Forms and links of the document are written in it.
    encoding: charset.Encoding,

    /// `usual` is for one that says nothing of it. The caller frees the text.
    pub fn read(gpa: std.mem.Allocator, bytes: []const u8, content_type: []const u8, usual: charset.Encoding) !DocumentText {
        const encoding = encodingOf(bytes, content_type, usual);
        return .{ .text = try charset.toUtf8(gpa, bytes, encoding), .encoding = encoding };
    }
};

fn encodingOf(bytes: []const u8, content_type: []const u8, usual: charset.Encoding) charset.Encoding {
    const kind: ContentType = .parse(content_type);
    const essence = kind.mime();
    const label = if (kind.charset().len > 0) kind.charset() else null;
    if (essence.len == 0 or std.mem.eql(u8, essence, "text/html")) return charset.detect(bytes, label, usual);
    if (charset.ofMark(bytes)) |found| return found;
    if (label) |name| if (charset.named(name)) |found| return found;
    if (std.mem.endsWith(u8, essence, "/xml") or std.mem.endsWith(u8, essence, "+xml")) return charset.ofXmlDeclaration(bytes) orelse .utf8;
    return if (std.mem.endsWith(u8, essence, "json")) .utf8 else usual;
}

test "each kind of document has its own way to say how to read it" {
    for ([_]struct { []const u8, []const u8, charset.Encoding }{
        .{ "text/html; charset=big5", "<meta charset=gbk>", .big5 },
        .{ "Text/HTML", "<meta charset=gbk>", .gbk },
        .{ "", "<meta charset=gbk>", .gbk },
        .{ "text/html", "", .koi8r },
        .{ "text/plain", "<meta charset=gbk>", .koi8r },
        .{ "text/plain;charset=\"Shift_JIS\"", "", .shift_jis },
        .{ "text/plain;charset=gbk", "\xef\xbb\xbf", .utf8 },
        .{ "application/xhtml+xml", "<?xml version='1.0' encoding='big5'?><meta charset='gbk'/>", .big5 },
        .{ "text/xml;charset=gbk", "<?xml version='1.0' encoding='big5'?>", .gbk },
        .{ "text/xml", "<a/>", .utf8 },
        .{ "application/json", "\"\"", .utf8 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const read: DocumentText = try .read(std.testing.allocator, case[1], case[0], .koi8r);
        defer std.testing.allocator.free(read.text);
        try std.testing.expectEqual(case[2], read.encoding);
    }
}
