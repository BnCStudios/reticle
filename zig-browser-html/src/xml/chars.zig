//! The characters of XML 1.0: productions Char, S, NameStartChar and NameChar.

const std = @import("std");

pub fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r';
}

pub fn isChar(c: u21) bool {
    return switch (c) {
        '\t', '\n', '\r', 0x20...0xd7ff, 0xe000...0xfffd, 0x10000...0x10ffff => true,
        else => false,
    };
}

pub fn isNameStart(c: u21) bool {
    return switch (c) {
        ':', '_', 'A'...'Z', 'a'...'z' => true,
        0xc0...0xd6, 0xd8...0xf6, 0xf8...0x2ff, 0x370...0x37d, 0x37f...0x1fff, 0x200c...0x200d => true,
        0x2070...0x218f, 0x2c00...0x2fef, 0x3001...0xd7ff, 0xf900...0xfdcf, 0xfdf0...0xfffd, 0x10000...0xeffff => true,
        else => false,
    };
}

pub fn isNamePart(c: u21) bool {
    return isNameStart(c) or switch (c) {
        '-', '.', '0'...'9', 0xb7, 0x300...0x36f, 0x203f...0x2040 => true,
        else => false,
    };
}

/// How long the name at the start of `text` is, zero without one. `text` is valid UTF-8.
pub fn nameLength(text: []const u8) usize {
    var i: usize = 0;
    while (i < text.len) {
        const step = std.unicode.utf8ByteSequenceLength(text[i]) catch return i;
        if (step > text.len - i) return i;
        const c = std.unicode.utf8Decode(text[i..][0..step]) catch return i;
        if (!(if (i == 0) isNameStart(c) else isNamePart(c))) return i;
        i += step;
    }
    return i;
}

pub fn isName(text: []const u8) bool {
    return text.len > 0 and nameLength(text) == text.len;
}

/// What keeps a text from being XML from the byte `at` on.
pub const Bad = struct { at: usize, char: ?u21 };

/// The first byte that is no character, or null.
pub fn findBad(text: []const u8) ?Bad {
    var i: usize = 0;
    while (i < text.len) {
        const first = text[i];
        if (first < 0x80) {
            if (first < 0x20 and !isSpace(first)) return .{ .at = i, .char = first };
            i += 1;
            continue;
        }
        const step = std.unicode.utf8ByteSequenceLength(first) catch return .{ .at = i, .char = null };
        if (step > text.len - i) return .{ .at = i, .char = null };
        const c = std.unicode.utf8Decode(text[i..][0..step]) catch return .{ .at = i, .char = null };
        if (!isChar(c)) return .{ .at = i, .char = c };
        i += step;
    }
    return null;
}

test "names and characters" {
    const testing = std.testing;
    try testing.expectEqual(3, nameLength("a:b c"));
    try testing.expectEqual(0, nameLength("-a"));
    try testing.expectEqual(4, nameLength("a-.1>"));
    try testing.expectEqual(4, nameLength("\u{e9}\u{b7}\u{d7}"));
    try testing.expectEqual(null, findBad("a\tb\u{10ffff}"));
    try testing.expectEqual(Bad{ .at = 1, .char = 1 }, findBad("a\x01").?);
    try testing.expectEqual(Bad{ .at = 1, .char = 0xffff }, findBad("a\u{ffff}").?);
    try testing.expectEqual(Bad{ .at = 1, .char = null }, findBad("a\xc3").?);
    try testing.expectEqual(Bad{ .at = 0, .char = null }, findBad("\xed\xa0\x80").?);
}
