const std = @import("std");
const units = @import("dom_runtime").text_units;

pub const utf16Length = units.utf16Length;
pub const byteOffset = units.byteOffset;
pub const caretOffset = units.caretOffset;

/// The longest start of `text` within `limit` UTF-16 units that splits no character.
pub fn withinUnits(text: []const u8, limit: usize) []const u8 {
    return text[0..byteOffset(text, limit)];
}

/// The code point at `at`, which is inside the text.
pub fn codePointAt(text: []const u8, at: usize) struct { len: usize, value: u21 } {
    const len = std.unicode.utf8ByteSequenceLength(text[at]) catch 0;
    if (len == 0 or at + len > text.len) return .{ .len = 1, .value = std.unicode.replacement_character };
    const value = std.unicode.utf8Decode(text[at..][0..len]) catch return .{ .len = 1, .value = std.unicode.replacement_character };
    return .{ .len = len, .value = value };
}

const CodePoint = struct { start: usize, value: u21 };

/// The code point that ends at `end`, or 0 at the start of the text.
pub fn codePointBefore(text: []const u8, end: usize) CodePoint {
    if (end == 0) return .{ .start = 0, .value = 0 };
    var start = end - 1;
    while (start > 0 and end - start < 4 and text[start] & 0xc0 == 0x80) start -= 1;
    const len = std.unicode.utf8ByteSequenceLength(text[start]) catch 0;
    // A stray continuation byte stands alone; a cut sequence goes as one.
    if (len != end - start) return .{ .start = if (len < end - start) end - 1 else start, .value = std.unicode.replacement_character };
    return .{ .start = start, .value = std.unicode.utf8Decode(text[start..end]) catch std.unicode.replacement_character };
}

fn isVariationSelector(cp: u21) bool {
    return cp == 0xfe0e or cp == 0xfe0f;
}

pub fn isRegionalIndicator(cp: u21) bool {
    return cp >= 0x1f1e6 and cp <= 0x1f1ff;
}

/// Code points that emoji are made of, by block rather than by exact property.
pub fn isEmoji(cp: u21) bool {
    return switch (cp) {
        0xa9, 0xae, 0x203c, 0x2049, 0x2122, 0x2139, 0x2190...0x2bff, 0x3030, 0x303d, 0x3297, 0x3299, 0x1f000...0x1faff => true,
        else => false,
    };
}

/// Where the tag characters that end at `end` start, when a cancel tag completes them.
fn tagSequenceStart(text: []const u8, end: usize) ?usize {
    const cancel = codePointBefore(text, end);
    if (cancel.value != 0xe007f) return null;
    var start = cancel.start;
    while (true) {
        const tag = codePointBefore(text, start);
        if (tag.value < 0xe0020 or tag.value > 0xe007e) break;
        start = tag.start;
    }
    return if (start < cancel.start) start else null;
}

/// The code point before `end` without the variation selector and skin tone that follow it.
fn styledCodePointBefore(text: []const u8, end: usize) CodePoint {
    var cur = codePointBefore(text, end);
    if (isVariationSelector(cur.value)) cur = codePointBefore(text, cur.start);
    if (cur.value >= 0x1f3fb and cur.value <= 0x1f3ff) {
        var base = codePointBefore(text, cur.start);
        if (isVariationSelector(base.value)) base = codePointBefore(text, base.start);
        if (isEmoji(base.value)) return base;
    }
    return cur;
}

/// Where the text ends after one Backspace. As in Chrome, that removes one code point, but a
/// whole emoji, flag or keycap.
pub fn backspaceEnd(text: []const u8) usize {
    const last = codePointBefore(text, text.len);
    if (last.value == '\n') {
        const before = codePointBefore(text, last.start);
        return if (before.value == '\r') before.start else last.start;
    }
    if (last.value == 0x20e3) {
        const base = styledCodePointBefore(text, last.start);
        return switch (base.value) {
            '0'...'9', '#', '*' => base.start,
            else => last.start,
        };
    }
    if (isRegionalIndicator(last.value)) {
        // Flags are pairs, counted from the first indicator of the run.
        var count: usize = 1;
        var cur = codePointBefore(text, last.start);
        while (isRegionalIndicator(cur.value)) : (cur = codePointBefore(text, cur.start)) count += 1;
        return if (count % 2 == 0) codePointBefore(text, last.start).start else last.start;
    }
    if (tagSequenceStart(text, text.len)) |tags| {
        // The flags of England, Scotland and Wales. As in Chrome, tags go together after any
        // other character too, which then stays.
        const base = styledCodePointBefore(text, tags);
        return if (isEmoji(base.value)) base.start else tags;
    }
    var cur = styledCodePointBefore(text, text.len);
    while (isEmoji(cur.value)) {
        const joiner = codePointBefore(text, cur.start);
        if (joiner.value != 0x200d) break;
        const joined = styledCodePointBefore(text, joiner.start);
        if (!isEmoji(joined.value)) break;
        cur = joined;
    }
    return cur.start;
}
