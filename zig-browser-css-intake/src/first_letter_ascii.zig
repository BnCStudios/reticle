//! CSS Pseudo-Elements 4 §2.2 classifier for one direct normalized text
//! run in an LTR block. Scalar units only; shaping controls are refused. No glyph or
//! punctuation-specific fixture ever becomes a runtime exception.
const std = @import("std");
const cascade = @import("cascade");

const Category = enum { letter_number_symbol, opening, dash, punctuation, space };
const Span = struct { start: usize, end: usize };

fn category(c: u8) error{UnsupportedText}!Category {
    if (std.ascii.isAlphanumeric(c)) return .letter_number_symbol;
    return switch (c) {
        ' ' => .space,
        '(', '[', '{' => .opening,
        '-' => .dash,
        '!', '"', '#', '%', '&', '\'', ')', '*', ',', '.', '/', ':', ';', '?', '@', ']', '\\', '_', '}' => .punctuation,
        '$', '+', '<', '=', '>', '^', '`', '|', '~' => .letter_number_symbol,
        else => error.UnsupportedText,
    };
}

const Scalar = struct { kind: Category, end: usize };
fn atByte(text: []const u8, i: usize) error{UnsupportedText}!Scalar {
    if (text[i] < 0x80) return .{ .kind = try category(text[i]), .end = i + 1 };
    const len = std.unicode.utf8ByteSequenceLength(text[i]) catch return error.UnsupportedText;
    if (len > text.len - i) return error.UnsupportedText;
    const cp = std.unicode.utf8Decode(text[i..][0..len]) catch return error.UnsupportedText;
    const kind: Category = switch (cascade.directPunctuation(cp) orelse return error.UnsupportedText) {
        .opening => .opening,
        .dash => .dash,
        .other => .punctuation,
    };
    return .{ .kind = kind, .end = i + len };
}

pub fn validateTypography(text: []const u8) error{UnsupportedText}!void {
    var i: usize = 0;
    while (i < text.len) : (i = (try atByte(text, i)).end) {}
}

pub fn firstLetter(text: []const u8) error{UnsupportedText}!?Span {
    try validateTypography(text);
    var start: usize = 0;
    while (start < text.len and text[start] == ' ') : (start += 1) {}
    if (start == text.len) return null;
    var at = start;
    while (at < text.len) {
        const item = try atByte(text, at);
        at = item.end;
        if (item.kind == .letter_number_symbol) break;
    } else return null;
    while (at < text.len) {
        const item = try atByte(text, at);
        if (item.kind != .punctuation) break;
        at = item.end;
    }
    return .{ .start = start, .end = at };
}

test "first letter includes punctuated prefixes and closing punctuation, but not a following opening or dash" {
    try std.testing.expectEqual(Span{ .start = 0, .end = 3 }, (try firstLetter(")T)est")).?);
    try std.testing.expectEqual(Span{ .start = 2, .end = 10 }, (try firstLetter("  ( ... 6! new")).?);
    try std.testing.expectEqual(Span{ .start = 0, .end = 1 }, (try firstLetter("T-")).?);
    try std.testing.expectEqual(Span{ .start = 0, .end = 1 }, (try firstLetter("T(")).?);
    try std.testing.expectEqual(null, try firstLetter("..."));
    try std.testing.expectError(error.UnsupportedText, firstLetter("E\u{0301}"));
}

test "Unicode punctuation is selected by exact scalar bytes and refuses shaping/bidi dependencies" {
    try std.testing.expectEqual(Span{ .start = 0, .end = "’T’".len }, (try firstLetter("’T’")).?);
    try std.testing.expectEqual(Span{ .start = 0, .end = "।T।".len }, (try firstLetter("।T।est")).?);
    try std.testing.expectError(error.UnsupportedText, firstLetter("T؛"));
    try std.testing.expectError(error.UnsupportedText, firstLetter("“T\u{0301}”"));
    try std.testing.expectError(error.UnsupportedText, firstLetter("T\u{200f}"));
}
