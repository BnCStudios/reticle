//! Bytes of a document to UTF-8.

const std = @import("std");

pub const Encoding = enum { utf8, utf16le, utf16be, windows1252 };

/// How much of a document may come before its `<meta>`.
const max_prescan = 1024;

/// How `bytes` are to be read. Null for `label` when the answer does not say. An encoding that is not
/// known here counts as none.
pub fn detect(bytes: []const u8, label: ?[]const u8) Encoding {
    if (ofMark(bytes)) |found| return found;
    if (label) |name| if (named(name)) |found| return found;
    if (inMeta(bytes[0..@min(bytes.len, max_prescan)])) |name| if (named(name)) |found| switch (found) {
        // It was read as ASCII, so it cannot be that.
        .utf16le, .utf16be => return .utf8,
        else => return found,
    };
    return if (std.unicode.utf8ValidateSlice(bytes)) .utf8 else .windows1252;
}

/// The encoding that a byte order mark at the start of `bytes` tells.
pub fn ofMark(bytes: []const u8) ?Encoding {
    if (std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) return .utf8;
    if (std.mem.startsWith(u8, bytes, "\xff\xfe")) return .utf16le;
    return if (std.mem.startsWith(u8, bytes, "\xfe\xff")) .utf16be else null;
}

/// The encoding with this name, if it is one that is known here.
pub fn named(raw: []const u8) ?Encoding {
    const label = std.mem.trim(u8, raw, " \t\r\n\x0c\"'");
    const labels = [_]struct { []const u8, Encoding }{
        .{ "utf-8", .utf8 },               .{ "utf8", .utf8 },             .{ "unicode-1-1-utf-8", .utf8 },
        .{ "utf-16", .utf16le },           .{ "utf-16le", .utf16le },      .{ "utf-16be", .utf16be },
        .{ "windows-1252", .windows1252 }, .{ "cp1252", .windows1252 },    .{ "x-cp1252", .windows1252 },
        .{ "iso-8859-1", .windows1252 },   .{ "iso8859-1", .windows1252 }, .{ "iso_8859-1", .windows1252 },
        .{ "latin1", .windows1252 },       .{ "l1", .windows1252 },        .{ "ascii", .windows1252 },
        .{ "us-ascii", .windows1252 },
    };
    for (labels) |entry| if (std.ascii.eqlIgnoreCase(entry[0], label)) return entry[1];
    return null;
}

/// The encoding that a `<meta>` in `html` names.
fn inMeta(html: []const u8) ?[]const u8 {
    var rest = html;
    while (std.mem.indexOfScalar(u8, rest, '<')) |at| {
        rest = rest[at..];
        if (std.mem.startsWith(u8, rest, "<!--")) {
            rest = rest[(std.mem.indexOf(u8, rest[2..], "-->") orelse return null) + 5 ..];
            continue;
        }
        const end = std.mem.indexOfScalar(u8, rest, '>') orelse return null;
        const tag = rest[0..end];
        rest = rest[end..];
        if (!std.ascii.startsWithIgnoreCase(tag, "<meta") or tag.len < 6 or !(std.ascii.isWhitespace(tag[5]) or tag[5] == '/')) continue;
        const found = std.ascii.findIgnoreCase(tag, "charset") orelse continue;
        const after = std.mem.trimStart(u8, tag[found + "charset".len ..], " \t\r\n");
        if (after.len == 0 or after[0] != '=') continue;
        const value = std.mem.trimStart(u8, after[1..], " \t\r\n\"'");
        return value[0 .. std.mem.indexOfAny(u8, value, " \t\r\n\"';/") orelse value.len];
    }
    return null;
}

/// The encoding that the declaration at the start of XML names, if it is one that is known here.
pub fn ofXmlDeclaration(bytes: []const u8) ?Encoding {
    const start = "<?xml";
    if (!std.mem.startsWith(u8, bytes, start)) return null;
    const near = bytes[start.len..@min(bytes.len, max_prescan)];
    var rest = near[0 .. std.mem.indexOf(u8, near, "?>") orelse return null];
    while (true) {
        const trimmed = std.mem.trimStart(u8, rest, " \t\r\n");
        if (trimmed.len == rest.len) return null;
        const equals = std.mem.indexOfScalar(u8, trimmed, '=') orelse return null;
        const value = std.mem.trimStart(u8, trimmed[equals + 1 ..], " \t\r\n");
        if (value.len == 0 or (value[0] != '"' and value[0] != '\'')) return null;
        const end = std.mem.indexOfScalarPos(u8, value, 1, value[0]) orelse return null;
        if (std.mem.eql(u8, std.mem.trimEnd(u8, trimmed[0..equals], " \t\r\n"), "encoding")) return switch (named(value[1..end]) orelse return null) {
            // It was read as ASCII, so it cannot be that.
            .utf16le, .utf16be => .utf8,
            else => |found| found,
        };
        rest = value[end + 1 ..];
    }
}

/// `bytes` as UTF-8 without a byte order mark. What cannot be read becomes U+FFFD. The caller frees it.
pub fn toUtf8(gpa: std.mem.Allocator, bytes: []const u8, encoding: Encoding) ![]u8 {
    switch (encoding) {
        .utf8 => {
            const text = std.mem.cutPrefix(u8, bytes, "\xef\xbb\xbf") orelse bytes;
            if (std.unicode.utf8ValidateSlice(text)) return gpa.dupe(u8, text);
            return std.fmt.allocPrint(gpa, "{f}", .{std.unicode.fmtUtf8(text)});
        },
        .windows1252 => {
            var out: std.ArrayList(u8) = try .initCapacity(gpa, bytes.len + bytes.len / 8);
            errdefer out.deinit(gpa);
            for (bytes) |c| try append(gpa, &out, if (c >= 0x80 and c < 0xa0) high_controls[c - 0x80] else c);
            return out.toOwnedSlice(gpa);
        },
        .utf16le, .utf16be => {
            var out: std.ArrayList(u8) = try .initCapacity(gpa, bytes.len);
            errdefer out.deinit(gpa);
            const endian: std.builtin.Endian = if (encoding == .utf16le) .little else .big;
            var i: usize = 0;
            while (i + 1 < bytes.len) : (i += 2) {
                const unit = std.mem.readInt(u16, bytes[i..][0..2], endian);
                if (i == 0 and unit == 0xfeff) continue;
                if (std.unicode.utf16IsHighSurrogate(unit) and i + 3 < bytes.len) {
                    const low = std.mem.readInt(u16, bytes[i + 2 ..][0..2], endian);
                    if (std.unicode.utf16IsLowSurrogate(low)) {
                        try append(gpa, &out, 0x10000 + (@as(u21, unit & 0x3ff) << 10) + (low & 0x3ff));
                        i += 2;
                        continue;
                    }
                }
                try append(gpa, &out, if (std.unicode.isSurrogateCodepoint(unit)) 0xfffd else unit);
            }
            if (i < bytes.len) try append(gpa, &out, 0xfffd);
            return out.toOwnedSlice(gpa);
        },
    }
}

/// The name of an encoding as the Encoding Standard has it.
pub fn nameOf(encoding: Encoding) []const u8 {
    return switch (encoding) {
        .utf8 => "UTF-8",
        .utf16le => "UTF-16LE",
        .utf16be => "UTF-16BE",
        .windows1252 => "windows-1252",
    };
}

/// "Get an output encoding": nothing is written in UTF-16.
pub fn outputOf(encoding: Encoding) Encoding {
    return switch (encoding) {
        .utf16le, .utf16be => .utf8,
        else => encoding,
    };
}

/// `text` in the output encoding of `encoding`, as forms send it: what the encoding lacks becomes a
/// numeric character reference, and half a surrogate pair U+FFFD. The caller frees it.
pub fn encodeForForm(gpa: std.mem.Allocator, text: []const u8, encoding: Encoding) ![]u8 {
    const is_utf8 = outputOf(encoding) == .utf8;
    if (is_utf8 and std.unicode.utf8ValidateSlice(text)) return gpa.dupe(u8, text);
    var out: std.ArrayList(u8) = try .initCapacity(gpa, text.len);
    errdefer out.deinit(gpa);
    var i: usize = 0;
    while (i < text.len) {
        // Half a pair has the length that its first byte says.
        const len: usize = std.unicode.utf8ByteSequenceLength(text[i]) catch 0;
        const is_whole = len > 0 and i + len <= text.len;
        const code: u21 = if (is_whole) std.unicode.utf8Decode(text[i..][0..len]) catch 0xfffd else 0xfffd;
        i += if (is_whole) len else 1;
        if (is_utf8) try append(gpa, &out, code) else if (toWindows1252(code)) |byte| try out.append(gpa, byte) else try out.print(gpa, "&#{d};", .{code});
    }
    return out.toOwnedSlice(gpa);
}

fn toWindows1252(code: u21) ?u8 {
    if (code < 0x80 or (code >= 0xa0 and code <= 0xff)) return @intCast(code);
    const place = std.mem.indexOfScalar(u21, &high_controls, code) orelse return null;
    return @intCast(0x80 + place);
}

fn append(gpa: std.mem.Allocator, out: *std.ArrayList(u8), code: u21) !void {
    var buf: [4]u8 = undefined;
    try out.appendSlice(gpa, buf[0 .. std.unicode.utf8Encode(code, &buf) catch unreachable]);
}

/// What windows-1252 has from 0x80 on. The five that it lacks stay control characters.
const high_controls = [32]u21{
    0x20ac, 0x81,   0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
    0x90,   0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
};

test "the first of mark, header, meta and content says how to read a document" {
    const cases = [_]struct { []const u8, ?[]const u8, Encoding, []const u8 }{
        .{ "\xef\xbb\xbfa\xc3\xa4", "windows-1252", .utf8, "aä" },
        .{ "\xff\xfea\x00=\xd8\x00\xde", "utf-8", .utf16le, "a😀" },
        .{ "\xfe\xff\x00a\xd8\x3d", null, .utf16be, "a\u{fffd}" },
        .{ "\x93a\xe4", "ISO-8859-1", .windows1252, "“aä" },
        .{ "<meta charset=utf-8>\xe4", null, .utf8, "<meta charset=utf-8>\u{fffd}" },
        .{ "<!-- <meta charset=utf-8> --><META content='text/html; charset=latin1'>\xc3\xa4", null, .windows1252, "<!-- <meta charset=utf-8> --><META content='text/html; charset=latin1'>Ã¤" },
        .{ "\xc3\xa4", null, .utf8, "ä" },
        .{ "\xe4", "x-unknown", .windows1252, "ä" },
        .{ "", null, .utf8, "" },
    };
    for (cases) |case| {
        errdefer std.debug.print("bytes: {x}\n", .{case[0]});
        try std.testing.expectEqual(case[2], detect(case[0], case[1]));
        const text = try toUtf8(std.testing.allocator, case[0], case[2]);
        defer std.testing.allocator.free(text);
        try std.testing.expectEqualStrings(case[3], text);
    }
}

test "XML says in its declaration how to read it" {
    for ([_]struct { []const u8, ?Encoding }{
        .{ "<?xml version=\"1.0\" encoding=\"windows-1252\"?><a/>", .windows1252 },
        .{ "<?xml version = '1.0'\n\tencoding = 'UTF-8' standalone='yes'?>", .utf8 },
        .{ "<?xml version='1.0' encoding='utf-16'?>", .utf8 },
        .{ "<?xml version='1.0' encoding='x-unknown'?>", null },
        .{ "<?xml version=' encoding=\"latin1\"'?>", null },
        .{ "<?xml version='1.0'?><a encoding='latin1'/>", null },
        .{ "<?xml version='1.0'encoding='latin1'?>", null },
        .{ "<?xml-stylesheet encoding='latin1'?>", null },
        .{ " <?xml version='1.0' encoding='latin1'?>", null },
        .{ "<?xml encoding='latin1", null },
        .{ "<?xml encoding=?>", null },
        .{ "<?xml ?>", null },
        .{ "", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try std.testing.expectEqual(case[1], ofXmlDeclaration(case[0]));
    }
}

test "a form is written in its encoding, with references for what that lacks" {
    const gpa = std.testing.allocator;
    for ([_]struct { []const u8, Encoding, []const u8 }{
        .{ "a\u{e1}\u{20ac}\u{4e00}\u{1f4a9}\u{81}", .windows1252, "a\xe1\x80&#19968;&#128169;\x81" },
        .{ "\xed\xa0\x80!", .windows1252, "&#65533;!" },
        .{ "\xed\xa0\x80!\xff", .utf8, "\u{fffd}!\u{fffd}" },
        .{ "\u{e1}", .utf16be, "\u{e1}" },
    }) |case| {
        const got = try encodeForForm(gpa, case[0], case[1]);
        defer gpa.free(got);
        try std.testing.expectEqualStrings(case[2], got);
    }
}
