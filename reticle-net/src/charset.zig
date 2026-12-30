//! The encodings of documents: which one it is, its text as UTF-8, and text in it.
//! - charset/encoding.zig: names and labels
//! - charset/prescan.zig: what a `<meta>` says
//! - charset/decoder.zig, charset/encoder.zig: the characters
//! - charset/*_index.zig: data

const std = @import("std");
const decoder = @import("charset/decoder.zig");
const encoder = @import("charset/encoder.zig");
const encoding_mod = @import("charset/encoding.zig");
const prescan = @import("charset/prescan.zig");

pub const Encoding = encoding_mod.Encoding;
pub const Decoder = decoder.Decoder;
pub const nameOf = encoding_mod.nameOf;
pub const ofLabel = encoding_mod.ofLabel;

/// How much of XML may come before the end of its declaration.
const max_declaration = 1024;

/// How the bytes of an HTML document are to be read. `label` is what the answer says, if it does, and
/// `usual` counts when nothing else tells.
pub fn detect(bytes: []const u8, label: ?[]const u8, usual: Encoding) Encoding {
    if (ofMark(bytes)) |found| return found;
    if (label) |name| if (named(name)) |found| return found;
    return prescan.find(bytes) orelse usual;
}

/// What Chrome takes a file for that says nothing itself.
pub fn guess(bytes: []const u8) Encoding {
    return if (std.unicode.utf8ValidateSlice(bytes)) .utf8 else .windows1252;
}

/// The encoding that a byte order mark at the start of `bytes` tells.
pub fn ofMark(bytes: []const u8) ?Encoding {
    if (std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) return .utf8;
    if (std.mem.startsWith(u8, bytes, "\xff\xfe")) return .utf16le;
    return if (std.mem.startsWith(u8, bytes, "\xfe\xff")) .utf16be else null;
}

/// The encoding with this label, which can still have its quotes.
pub fn named(raw: []const u8) ?Encoding {
    return ofLabel(std.mem.trim(u8, raw, " \t\r\n\x0c\"'"));
}

/// The encoding that the declaration at the start of XML names, if it is one that is known here.
pub fn ofXmlDeclaration(bytes: []const u8) ?Encoding {
    const start = "<?xml";
    if (!std.mem.startsWith(u8, bytes, start)) return null;
    const near = bytes[start.len..@min(bytes.len, max_declaration)];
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
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var reader: Decoder = .{ .encoding = encoding };
    reader.write(gpa, &out, withoutMark(bytes, encoding), .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => unreachable,
    };
    return out.toOwnedSlice(gpa);
}

fn withoutMark(bytes: []const u8, encoding: Encoding) []const u8 {
    return bytes[if (ofMark(bytes) != encoding) 0 else if (encoding == .utf8) 3 else 2..];
}

/// "Get an output encoding": nothing is written in these.
pub fn outputOf(encoding: Encoding) Encoding {
    return switch (encoding) {
        .utf16le, .utf16be, .replacement => .utf8,
        else => encoding,
    };
}

/// `text` in the output encoding of `encoding`, as forms send it: what the encoding lacks becomes a
/// numeric character reference, and half a surrogate pair U+FFFD. The caller frees it.
pub fn encodeForForm(gpa: std.mem.Allocator, text: []const u8, encoding: Encoding) ![]u8 {
    if (outputOf(encoding) == .utf8 and std.unicode.utf8ValidateSlice(text)) return gpa.dupe(u8, text);
    return encode(gpa, text, encoding, .html);
}

/// What the query of an address becomes in a document in `encoding`. The caller frees it.
pub fn encodeQuery(gpa: std.mem.Allocator, text: []const u8, encoding: Encoding) ![]u8 {
    return encode(gpa, text, encoding, .query);
}

/// Whether `encodeQuery` makes of `text` something else than UTF-8 would be.
pub fn changesQuery(text: []const u8, encoding: Encoding) bool {
    return switch (outputOf(encoding)) {
        .utf8 => false,
        .iso2022_jp => for (text) |c| {
            if (c >= 0x80 or c == 0x0e or c == 0x0f or c == 0x1b) break true;
        } else false,
        else => for (text) |c| {
            if (c >= 0x80) break true;
        } else false,
    };
}

fn encode(gpa: std.mem.Allocator, text: []const u8, encoding: Encoding, shape: encoder.Shape) ![]u8 {
    var out: std.ArrayList(u8) = try .initCapacity(gpa, text.len);
    errdefer out.deinit(gpa);
    try encoder.encode(gpa, &out, text, outputOf(encoding), shape);
    return out.toOwnedSlice(gpa);
}

test {
    _ = encoding_mod;
    _ = prescan;
    _ = @import("charset/tests.zig");
}

test "the first of mark, header, meta and what is usual says how to read a document" {
    for ([_]struct { []const u8, ?[]const u8, Encoding, []const u8 }{
        .{ "\xef\xbb\xbfa\xc3\xa4", "windows-1252", .utf8, "aä" },
        .{ "\xff\xfea\x00=\xd8\x00\xde", "utf-8", .utf16le, "a😀" },
        .{ "\xfe\xff\x00a\xd8\x3d", null, .utf16be, "a\u{fffd}" },
        .{ "\x93a\xe4", "ISO-8859-1", .windows1252, "“aä" },
        .{ "<meta charset=utf-8>\xe4", null, .utf8, "<meta charset=utf-8>\u{fffd}" },
        .{ "<meta charset=utf-8>\xb8", "'big5'", .big5, "<meta charset=utf-8>\u{fffd}" },
        .{ "\xe6", "x-unknown", .windows1251, "ж" },
        .{ "\xef\xbb\xbf\xef\xbb\xbf", null, .utf8, "\u{feff}" },
        .{ "", null, .windows1251, "" },
    }) |case| {
        errdefer std.debug.print("bytes: {x}\n", .{case[0]});
        try std.testing.expectEqual(case[2], detect(case[0], case[1], .windows1251));
        const text = try toUtf8(std.testing.allocator, case[0], case[2]);
        defer std.testing.allocator.free(text);
        try std.testing.expectEqualStrings(case[3], text);
    }
    try std.testing.expectEqual(.utf8, guess("\xc3\xa4"));
    try std.testing.expectEqual(.windows1252, guess("\xe4"));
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
