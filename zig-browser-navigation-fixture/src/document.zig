const std = @import("std");

pub const max_bytes = 16 * 1024;
pub const max_links = 16;
const max_label = 120;
const max_href = 256;
const eql = std.mem.eql;

pub const Link = struct { name: []const u8, href: []const u8 };
pub const Document = struct {
    title: []const u8,
    links: [max_links]Link = undefined,
    len: usize = 0,

    pub fn lookup(self: *const Document, name: []const u8) ![]const u8 {
        for (self.links[0..self.len]) |link| {
            if (eql(u8, link.name, name)) return link.href;
        }
        return error.LinkNotFound;
    }
};

pub fn parse(bytes: []const u8) !Document {
    if (bytes.len > max_bytes) return error.DocumentTooLarge;
    if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
    const title_start = (std.mem.find(u8, bytes, "<title>") orelse return error.MissingTitle) + "<title>".len;
    const title_end = std.mem.find(u8, bytes[title_start..], "</title>") orelse return error.MalformedTitle;
    const title = bytes[title_start..][0..title_end];
    if (!plain(title) or title.len > max_label) return error.InvalidTitle;

    var doc: Document = .{ .title = title };
    var remain = bytes;
    while (std.mem.find(u8, remain, "<a href=\"")) |offset| {
        remain = remain[offset + "<a href=\"".len ..];
        const href_end = std.mem.find(u8, remain, "\">") orelse return error.MalformedLink;
        const href = remain[0..href_end];
        remain = remain[href_end + "\">".len ..];
        const label_end = std.mem.find(u8, remain, "</a>") orelse return error.MalformedLink;
        const label = remain[0..label_end];
        remain = remain[label_end + "</a>".len ..];
        if (!plain(href) or href.len > max_href or std.mem.findScalar(u8, href, '"') != null or
            !plain(label) or label.len > max_label) return error.UnsupportedLink;
        if (doc.len == doc.links.len) return error.TooManyLinks;
        for (doc.links[0..doc.len]) |other| {
            if (eql(u8, label, other.name)) return error.AmbiguousLink;
        }
        doc.links[doc.len] = .{ .href = href, .name = label };
        doc.len += 1;
    }
    return doc;
}

fn plain(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| {
        if (c < 32 or c == '<' or c == '>' or c == '&') return false;
    }
    return true;
}

test "name and href come from controlled document bytes" {
    const doc = try parse("<title>Home</title><a href=\"/details\">Details</a>");
    try std.testing.expectEqualStrings("Home", doc.title);
    try std.testing.expectEqualStrings("/details", try doc.lookup("Details"));
    try std.testing.expectError(error.LinkNotFound, doc.lookup("Other"));
}

test "reject malformed and ambiguous links" {
    try std.testing.expectError(error.MalformedLink, parse("<title>Home</title><a href=\"/details\">Details"));
    try std.testing.expectError(error.AmbiguousLink, parse("<title>Home</title><a href=\"/one\">Details</a><a href=\"/two\">Details</a>"));
    try std.testing.expectError(error.InvalidUtf8, parse("\xff"));
    const oversized: [max_bytes + 1]u8 = @splat('x');
    try std.testing.expectError(error.DocumentTooLarge, parse(&oversized));
}
