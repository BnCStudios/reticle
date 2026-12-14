//! Intake-side proof of a true, unbroken ASCII word and dense shaped pens.
//! CSS/tree eligibility and layout ownership are checked by the caller.
const std = @import("std");
const font_contract = @import("browser_font_contract");

pub fn singleWord(text: []const u8) bool {
    if (text.len == 0 or text.len > 96) return false;
    for (text) |byte| if (!std.ascii.isAlphanumeric(byte)) return false;
    return true;
}

pub fn measureAdvance(positions: []const font_contract.PositionedAsciiGlyph) ?u32 {
    if (positions.len == 0 or positions[0].draw_pen_65536 != 0) return null;
    var advance: u32 = 0;
    var previous: u32 = 0;
    for (positions, 0..) |slot, i| {
        if (slot.substitute_glyph != 0 or slot.layout_advance_64 == 0 or
            slot.draw_pen_65536 / 1024 != advance or (i != 0 and slot.draw_pen_65536 <= previous))
            return null;
        previous = slot.draw_pen_65536;
        advance = std.math.add(u32, advance, slot.layout_advance_64) catch return null;
    }
    if (@as(u64, previous) >= @as(u64, advance) * 1024) return null;
    return advance;
}

test "one ASCII word is not a whole paragraph, and substitute glyph slots do not borrow its certificate" {
    try std.testing.expect(singleWord("Cab12"));
    try std.testing.expect(!singleWord("Cab 12"));
    try std.testing.expect(!singleWord("Cab-12"));
    try std.testing.expect(!singleWord("caf\xc3\xa9"));
    var pens = [_]font_contract.PositionedAsciiGlyph{
        .{ .layout_advance_64 = 227, .draw_pen_65536 = 0 },
        .{ .layout_advance_64 = 236, .draw_pen_65536 = 232562 },
    };
    try std.testing.expectEqual(@as(?u32, 463), measureAdvance(&pens));
    pens[1].substitute_glyph = 11;
    try std.testing.expect(measureAdvance(&pens) == null);
    pens[1].substitute_glyph = 0;
    pens[1].draw_pen_65536 += 1024;
    try std.testing.expect(measureAdvance(&pens) == null);
}
