//! Where characters and words of a text begin and end, in bytes. A character is what the reader
//! takes for one, a grapheme cluster; words break where Chrome breaks them.

const std = @import("std");
const text_units = @import("text_units.zig");
const isCombiningMark = @import("combining_marks.zig").isCombiningMark;

const codePointAt = text_units.codePointAt;
const codePointBefore = text_units.codePointBefore;
const isEmoji = text_units.isEmoji;
const isRegionalIndicator = text_units.isRegionalIndicator;

const joiner = 0x200d;

/// What follows a character without starting a new one.
fn extends(cp: u21) bool {
    return switch (cp) {
        0x200c, joiner, 0xfe00...0xfe0f, 0x1f3fb...0x1f3ff, 0xe0020...0xe007f => true,
        else => isCombiningMark(cp),
    };
}

const Hangul = enum { leading, vowel, trailing, open_syllable, closed_syllable };

fn hangul(cp: u21) ?Hangul {
    return switch (cp) {
        0x1100...0x115f, 0xa960...0xa97c => .leading,
        0x1160...0x11a7, 0xd7b0...0xd7c6 => .vowel,
        0x11a8...0x11ff, 0xd7cb...0xd7fb => .trailing,
        0xac00...0xd7a3 => if ((cp - 0xac00) % 28 == 0) .open_syllable else .closed_syllable,
        else => null,
    };
}

fn joinsHangul(before: u21, after: u21) bool {
    const a = hangul(before) orelse return false;
    const b = hangul(after) orelse return false;
    return switch (a) {
        .leading => b != .trailing,
        .vowel, .open_syllable => b == .vowel or b == .trailing,
        .trailing, .closed_syllable => b == .trailing,
    };
}

/// The end of the character that starts at `at`.
pub fn nextCharacter(text: []const u8, at: usize) usize {
    if (at >= text.len) return text.len;
    if (std.mem.startsWith(u8, text[at..], "\r\n")) return at + 2;
    const first = codePointAt(text, at);
    var end = at + first.len;
    if (first.value < 0x20) return end;
    var previous = first.value;
    var joins_emoji = false;
    var emoji = isEmoji(first.value);
    var flag = isRegionalIndicator(first.value);
    while (end < text.len) {
        const next = codePointAt(text, end);
        if (extends(next.value)) {
            joins_emoji = emoji and next.value == joiner;
        } else if (joins_emoji and isEmoji(next.value)) {
            joins_emoji = false;
        } else if (flag and previous == first.value and isRegionalIndicator(next.value)) {
            flag = false;
        } else if (!joinsHangul(previous, next.value)) {
            break;
        }
        emoji = emoji or isEmoji(next.value);
        previous = next.value;
        end += next.len;
    }
    return end;
}

/// The start of the character that ends at `at`.
pub fn previousCharacter(text: []const u8, at: usize) usize {
    if (at == 0) return 0;
    // Goes back to where a character starts for certain, and from there forwards again.
    var start = at;
    while (start > 0) {
        const cp = codePointBefore(text, start);
        start = cp.start;
        if (start == 0) break;
        const before = codePointBefore(text, start).value;
        if (before == '\r' and cp.value == '\n') continue;
        if (extends(cp.value) and before >= 0x20) continue;
        if (before == joiner) continue;
        if (isRegionalIndicator(cp.value) and isRegionalIndicator(before)) continue;
        if (!joinsHangul(before, cp.value)) break;
    }
    while (true) {
        const next = nextCharacter(text, start);
        if (next >= at) return start;
        start = next;
    }
}

const Class = enum { space, line_feed, letter, digit, other };

fn classify(cp: u21) Class {
    return switch (cp) {
        '\n' => .line_feed,
        ' ', '\t', '\r', 0x0b, 0x0c, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000 => .space,
        '0'...'9' => .digit,
        'a'...'z', 'A'...'Z', '_', 0xaa, 0xb5, 0xba => .letter,
        0xd7, 0xf7 => .other,
        0x2070...0x209c, 0x2c00...0x2dff, 0x3005...0x3007, 0x3021...0x3029, 0x3031...0xd7ff => .letter,
        0x2010...0x2027, 0x2030...0x205e, 0x20a0...0x20cf, 0x2100...0x2bff, 0x2e00...0x2fff => .other,
        0x3001...0x3004, 0x3008...0x3020, 0x3030 => .other,
        0xfe10...0xfe6f, 0xff01...0xff0f, 0xff1a...0xff20, 0xff3b...0xff40, 0xff5b...0xff65, 0xffe0...0xffff => .other,
        else => if (cp < 0xc0 or isEmoji(cp) or isRegionalIndicator(cp)) .other else .letter,
    };
}

/// Whether the mark at `at` belongs to the word around it, as in "it's" and "3.14".
fn isInsideWord(text: []const u8, at: usize, before: Class) bool {
    const mark = codePointAt(text, at);
    if (at + mark.len >= text.len) return false;
    const after = classify(codePointAt(text, at + mark.len).value);
    return switch (mark.value) {
        '\'', 0x2019 => after == before,
        '.', ',' => before == .digit and after == .digit,
        else => false,
    };
}

/// The end of the word, the run of spaces or the single other character that starts at `at`.
fn segmentEnd(text: []const u8, at: usize) usize {
    var class = classify(codePointAt(text, at).value);
    var end = nextCharacter(text, at);
    if (class == .other or class == .line_feed) return end;
    while (end < text.len) {
        const next = classify(codePointAt(text, end).value);
        const same = if (class == .space) next == .space else next == .letter or next == .digit;
        if (!same and (class == .space or !isInsideWord(text, end, class))) break;
        if (next == .letter or next == .digit) class = next;
        end = nextCharacter(text, end);
    }
    return end;
}

fn isSpaceAt(text: []const u8, at: usize) bool {
    return at < text.len and classify(codePointAt(text, at).value) == .space;
}

/// Where a segment starts for certain at or before `at`: after spaces or a line feed.
fn segmentsFrom(text: []const u8, at: usize) usize {
    var start = @min(at, text.len);
    while (start > 0) {
        const before = codePointBefore(text, start);
        const class = classify(before.value);
        if (class == .line_feed or (class == .space and !isSpaceAt(text, start))) break;
        start = before.start;
    }
    return start;
}

/// The end of the first word that ends after `at`. A line feed counts as one.
pub fn nextWordEnd(text: []const u8, at: usize) usize {
    var end = @min(at, text.len);
    if (isSpaceAt(text, end)) end = segmentEnd(text, end);
    return if (end < text.len) runEnd(text, end) else end;
}

/// The end of a word, or of marks that follow each other, which the keyboard passes in one go.
fn runEnd(text: []const u8, at: usize) usize {
    var end = segmentEnd(text, at);
    if (classify(codePointAt(text, at).value) != .other) return end;
    while (end < text.len) {
        const next = codePointAt(text, end).value;
        if (classify(next) != .other and next != '_') break;
        end = segmentEnd(text, end);
    }
    return end;
}

/// The start of the last word that starts before `at`. Chrome cannot leave the start of a line this
/// way; here the last word of the line before comes next.
pub fn previousWordStart(text: []const u8, at: usize) usize {
    var from = @min(at, text.len);
    while (from > 0) {
        const before = codePointBefore(text, from);
        switch (classify(before.value)) {
            .space, .line_feed => {},
            else => break,
        }
        from = before.start;
    }
    if (from == 0) return 0;
    var start = segmentsFrom(text, from);
    while (true) {
        const end = runEnd(text, start);
        if (end >= from) return start;
        start = end;
    }
}

/// The word, or what lies between two words, that a double click at `at` selects.
pub fn wordAround(text: []const u8, at: usize) [2]usize {
    if (text.len == 0) return .{ 0, 0 };
    const within = @min(at, text.len - 1);
    var start = segmentsFrom(text, within);
    while (true) {
        const end = segmentEnd(text, start);
        if (end > within) return .{ start, end };
        start = end;
    }
}
