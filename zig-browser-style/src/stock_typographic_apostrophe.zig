//! Narrow stock-font fallback for an authored U+2019 inside an ASCII word.
//! This validates source scalars only; only the real font provider can
//! authenticate selection, glyph mapping and positions.
const std = @import("std");

pub const apostrophe = "’";

/// Return the number of glyph slots, not storage bytes. No string rewriting.
pub fn slots(text: []const u8) ?usize {
    if (text.len == 0) return null;
    var i: usize = 0;
    var n: usize = 0;
    var found = false;
    while (i < text.len) : (n += 1) {
        const c = text[i];
        if (c >= ' ' and c <= '~') {
            i += 1;
            continue;
        }
        if (!std.mem.startsWith(u8, text[i..], apostrophe) or i == 0 or
            apostrophe.len >= text.len - i or
            !std.ascii.isAlphabetic(text[i - 1]) or !std.ascii.isAlphabetic(text[i + apostrophe.len])) return null;
        i += apostrophe.len;
        found = true;
    }
    return if (found) n else null;
}

test "retain an authored letter apostrophe and its one scalar slot" {
    const t = std.testing;
    try t.expectEqual(@as(?usize, 9), slots("You don’t"));
    try t.expectEqual(@as(?usize, 6), slots("a’b’cd"));
    for ([_][]const u8{ "You don't", "a ‘word’", "quote’ ", "’word", "x’1", "x’", "x\xe2\x80a" }) |invalid|
        try t.expectEqual(@as(?usize, null), slots(invalid));
}
