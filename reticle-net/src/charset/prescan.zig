//! Finds the `<meta>` that says in which encoding a document is, before anything else is read of it.
//! As in Chrome it may stand anywhere in the head, or else in the first bytes. Without one, what looks like
//! the declaration of XML counts.

const std = @import("std");
const encoding_mod = @import("encoding.zig");

const Encoding = encoding_mod.Encoding;

/// How far to look after the head has ended.
const max_after_head = 1024;

/// What does not end the head.
const of_head = [_][]const u8{ "html", "head", "meta", "link", "base", "title", "style", "script", "noscript", "object" };
/// What has no tags in it but its own end.
const of_text = [_][]const u8{ "title", "style", "script", "textarea", "xmp", "iframe", "noembed", "noframes" };

const spaces = " \t\r\n\x0c";

pub fn find(html: []const u8) ?Encoding {
    if (std.mem.startsWith(u8, html, "<\x00?\x00x\x00")) return .utf16le;
    if (std.mem.startsWith(u8, html, "\x00<\x00?\x00x")) return .utf16be;
    return inMeta(html) orelse inDeclaration(html);
}

/// "Get an XML encoding."
fn inDeclaration(html: []const u8) ?Encoding {
    if (!std.mem.startsWith(u8, html, "<?xml")) return null;
    const declaration = html[0 .. std.mem.indexOfScalar(u8, html, '>') orelse return null];
    var at = (std.mem.indexOf(u8, declaration, "encoding") orelse return null) + "encoding".len;
    while (at < declaration.len and declaration[at] <= 0x20) at += 1;
    if (at == declaration.len or declaration[at] != '=') return null;
    at += 1;
    while (at < declaration.len and declaration[at] <= 0x20) at += 1;
    if (at == declaration.len or (declaration[at] != '"' and declaration[at] != '\'')) return null;
    const end = std.mem.indexOfScalarPos(u8, declaration, at + 1, declaration[at]) orelse return null;
    const label = declaration[at + 1 .. end];
    for (label) |c| if (c <= 0x20) return null;
    return readAsAscii(encoding_mod.ofLabel(label) orelse return null);
}

/// It was found in text that was read as ASCII, so it cannot be UTF-16.
fn readAsAscii(encoding: Encoding) Encoding {
    return switch (encoding) {
        .utf16le, .utf16be => .utf8,
        else => encoding,
    };
}

fn inMeta(html: []const u8) ?Encoding {
    var is_in_head = true;
    var at: usize = 0;
    while (std.mem.indexOfScalarPos(u8, html, at, '<')) |start| {
        if (!is_in_head and start >= max_after_head) return null;
        const rest = html[start..];
        if (std.mem.startsWith(u8, rest, "<!--")) {
            at = start + 2 + (std.mem.indexOf(u8, rest[2..], "-->") orelse return null) + 3;
            continue;
        }
        const is_end = std.mem.startsWith(u8, rest, "</");
        const name_at = start + 1 + @intFromBool(is_end);
        if (name_at >= html.len) return null;
        if (!std.ascii.isAlphabetic(html[name_at])) {
            const is_markup = html[name_at] == '!' or html[name_at] == '?' or is_end;
            at = if (is_markup) std.mem.indexOfScalarPos(u8, html, name_at, '>') orelse return null else start + 1;
            continue;
        }
        const name_end = std.mem.indexOfAnyPos(u8, html, name_at, spaces ++ "/>") orelse return null;
        const name = html[name_at..name_end];
        var attributes: Attributes = .{ .text = html, .at = name_end };
        if (!is_end and std.ascii.eqlIgnoreCase(name, "meta")) {
            if (ofMeta(&attributes)) |found| return found;
        } else while (attributes.next()) |_| {}
        at = attributes.at;
        if (!isOne(&of_head, name) or is_end and std.ascii.eqlIgnoreCase(name, "head")) is_in_head = false;
        if (!is_end and isOne(&of_text, name)) at = endOf(html, at, name) orelse return null;
    }
    return null;
}

fn isOne(names: []const []const u8, name: []const u8) bool {
    for (names) |one| if (std.ascii.eqlIgnoreCase(one, name)) return true;
    return false;
}

/// Where the end tag of an element with only text in it is.
fn endOf(html: []const u8, from: usize, name: []const u8) ?usize {
    var at = from;
    while (std.mem.indexOfPos(u8, html, at, "</")) |found| : (at = found + 2) {
        const rest = html[found + 2 ..];
        if (std.ascii.startsWithIgnoreCase(rest, name) and rest.len > name.len and std.mem.indexOfScalar(u8, spaces ++ "/>", rest[name.len]) != null) return found;
    }
    return null;
}

fn ofMeta(attributes: *Attributes) ?Encoding {
    var charset: ?[]const u8 = null;
    var content: ?[]const u8 = null;
    var is_pragma: ?bool = null;
    while (attributes.next()) |attribute| {
        if (std.ascii.eqlIgnoreCase(attribute.name, "charset")) {
            if (charset == null) charset = attribute.value;
        } else if (std.ascii.eqlIgnoreCase(attribute.name, "content")) {
            if (content == null) content = attribute.value;
        } else if (std.ascii.eqlIgnoreCase(attribute.name, "http-equiv")) {
            if (is_pragma == null) is_pragma = std.ascii.eqlIgnoreCase(attribute.value, "content-type");
        }
    }
    const label = charset orelse if (is_pragma orelse false) ofContent(content orelse return null) orelse return null else return null;
    const found = readAsAscii(encoding_mod.ofLabel(label) orelse return null);
    return if (found == .x_user_defined) .windows1252 else found;
}

/// "Extracting a character encoding from a meta element."
fn ofContent(content: []const u8) ?[]const u8 {
    var rest = content;
    while (std.ascii.findIgnoreCase(rest, "charset")) |found| {
        rest = std.mem.trimStart(u8, rest[found + "charset".len ..], spaces);
        if (rest.len == 0 or rest[0] != '=') continue;
        rest = std.mem.trimStart(u8, rest[1..], spaces);
        if (rest.len == 0) return null;
        if (rest[0] == '"' or rest[0] == '\'') return rest[1 .. std.mem.indexOfScalarPos(u8, rest, 1, rest[0]) orelse return null];
        return rest[0 .. std.mem.indexOfAny(u8, rest, spaces ++ ";") orelse rest.len];
    }
    return null;
}

/// The attributes of a tag. Afterwards `at` is behind it, or at the end of the text.
const Attributes = struct {
    text: []const u8,
    at: usize,

    const Attribute = struct { name: []const u8, value: []const u8 = "" };

    fn next(self: *Attributes) ?Attribute {
        self.skip(spaces ++ "/");
        if (self.at >= self.text.len) return null;
        if (self.text[self.at] == '>') {
            self.at += 1;
            return null;
        }
        const start = self.at;
        self.at += 1;
        self.find(spaces ++ "/>=");
        var found: Attribute = .{ .name = self.text[start..self.at] };
        self.skip(spaces);
        if (self.at >= self.text.len or self.text[self.at] != '=') return found;
        self.at += 1;
        self.skip(spaces);
        if (self.at >= self.text.len) return found;
        const quote = self.text[self.at];
        if (quote == '"' or quote == '\'') {
            const from = self.at + 1;
            self.at = std.mem.indexOfScalarPos(u8, self.text, from, quote) orelse self.text.len;
            found.value = self.text[from..self.at];
            self.at = @min(self.at + 1, self.text.len);
        } else {
            const from = self.at;
            self.find(spaces ++ ">");
            found.value = self.text[from..self.at];
        }
        return found;
    }

    fn skip(self: *Attributes, some: []const u8) void {
        self.at = std.mem.indexOfNonePos(u8, self.text, self.at, some) orelse self.text.len;
    }

    fn find(self: *Attributes, some: []const u8) void {
        self.at = std.mem.indexOfAnyPos(u8, self.text, self.at, some) orelse self.text.len;
    }
};

test "a meta in the head or near the start says the encoding" {
    const far: [max_after_head]u8 = comptime @splat(' ');
    for ([_]struct { []const u8, ?Encoding }{
        .{ "<!-- <meta charset=utf-8> --><META content='text/html; charset=latin1' http-equiv=Content-Type>", .windows1252 },
        .{ "<meta content='text/html; charset=latin1'>", null },
        .{ "<meta charset = \"Shift_JIS\" / >", .shift_jis },
        .{ "<meta name='a>b' charset=euc-kr>", .euc_kr },
        .{ "<meta/charset=koi8-r>", .koi8r },
        .{ "<meta charset=x-unknown><meta charset=big5>", .big5 },
        .{ "<meta charset=utf-16>", .utf8 },
        .{ "<meta charset=x-user-defined>", .windows1252 },
        .{ "<metadata charset=big5>", null },
        .{ "<title><meta charset=big5></title>", null },
        .{ "<script>'</scripts><meta charset=big5>'</script><meta charset=gbk>", .gbk },
        .{ "<a title='<meta charset=big5>'>", null },
        .{ "<!DOCTYPE html><? <meta charset=big5>", null },
        .{ "</head><meta charset=big5>", .big5 },
        .{ "<head>" ++ far ++ "<meta charset=big5>", .big5 },
        .{ "<head></head>" ++ far ++ "<meta charset=big5>", null },
        .{ "<p>" ++ far ++ "<meta charset=big5>", null },
        .{ "<meta http-equiv=content-type content='charset charset = \"gb2312\"'>", .gbk },
        .{ "<head><template></template>" ++ far ++ "<meta charset=big5>", null },
        .{ "<?xml version='1.0' encoding = \"koi8-r\"?><p>", .koi8r },
        .{ "<?xml encoding='koi8-r'?><meta charset=big5>", .big5 },
        .{ "<?xml encoding='utf-16'", null },
        .{ "<?xml encoding='utf-16'>", .utf8 },
        .{ "<?xml encoding= koi8-r>", null },
        .{ "<?xml encoding=' koi8-r'>", null },
        .{ "<?xml>encoding='koi8-r'>", null },
        .{ "<?xml encoding=>", null },
        .{ "<\x00?\x00x\x00", .utf16le },
        .{ "\x00<\x00?\x00x<meta charset=big5>", .utf16be },
        .{ "<meta charset=big5", .big5 },
        .{ "<meta charset", null },
        .{ "<meta charset='", null },
        .{ "<", null },
        .{ "</", null },
        .{ "", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0][0..@min(case[0].len, 100)]});
        try std.testing.expectEqual(case[1], find(case[0]));
    }
}
