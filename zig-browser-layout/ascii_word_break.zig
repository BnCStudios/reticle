//! Ordinary Latin word cut policy, deliberately *not* a general UAX #14
//! implementation. Only normalized, single-run ASCII alphanumeric text
//! is admitted by this profile; the host separately proves its stock
//! face advertises independent measured glyphs.
const std = @import("std");

pub fn independent(text: []const u8) bool {
    if (text.len == 0 or text[0] == ' ' or text[text.len - 1] == ' ') return false;
    var space = false;
    for (text) |c| {
        if (c == ' ') {
            if (space) return false;
            space = true;
        } else {
            if (!after(c)) return false;
            space = false;
        }
    }
    return true;
}

/// Preserve real ASCII spaces. Segment breaks, bidi and joined clusters
/// require another source owner; spaces alone cannot prove a text span.
pub fn independentPreserved(text: []const u8) bool {
    var glyph = false;
    for (text) |c| {
        if (c == ' ') continue;
        if (!after(c)) return false;
        glyph = true;
    }
    return glyph;
}

pub fn after(c: u8) bool {
    return std.ascii.isAlphanumeric(c);
}

test "Latin owned soft-break profile refuses extra run, direction and shaping hazards" {
    try std.testing.expect(independent("a11 BB cc3"));
    try std.testing.expect(independentPreserved(" AA  BB "));
    try std.testing.expect(!independentPreserved("   "));
    try std.testing.expect(!independentPreserved(" A\nB "));
    for ([_][]const u8{ "", " leading", "trailing ", "A  B", "A\tB", "A\nB", "A-B", "A世", "e\u{0301}" }) |s|
        try std.testing.expect(!independent(s));
}
