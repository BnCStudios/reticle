//! Offsets in text. Scripts count UTF-16 units; the text itself is UTF-8.

pub fn unitsOf(c: u8) usize {
    return if (c >= 0xf0) 2 else @intFromBool(c & 0xc0 != 0x80);
}

/// Length of `text` in UTF-16 units.
pub fn utf16Length(text: []const u8) usize {
    var units: usize = 0;
    for (text) |c| units += unitsOf(c);
    return units;
}

/// The byte offset of a caret, which is after a character that its offset splits.
pub fn caretOffset(text: []const u8, units: usize) usize {
    return byteOffset(text, if (units > 0 and utf16Length(text[0..byteOffset(text, units)]) < units) units +| 1 else units);
}

/// The byte offset of a UTF-16 offset. One that splits a character is before it, and one past the
/// end is the end.
pub fn byteOffset(text: []const u8, units: usize) usize {
    var passed: usize = 0;
    for (text, 0..) |c, i| {
        if (c & 0xc0 == 0x80) continue;
        if (passed + unitsOf(c) > units) return i;
        passed += unitsOf(c);
    }
    return text.len;
}
