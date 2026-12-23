//! Source-bound measured solitary inline word. Intrinsic width, first
//! baseline, painted ink and final fit use the same physical units.
const std = @import("std");

pub const OwnedFlexWord = struct {
    source: u32,
    parent: u32,
    measured: Measurement,
    /// Only issued at the bounded ordinary Chromium/Linux face entrance.
    /// Never implied by a similar nominal width or the flex item flag.
    ordinary_stock_serif: bool = false,

    pub const Measurement = struct {
        min: u32,
        max: u32,
        line: u32,
        baseline: u32,
        ink_above: u32,
        ink_below: u32,
        ink_right: u32,
    };

    pub fn init(source: u32, parent: u32, measured: Measurement) ?OwnedFlexWord {
        if (parent == 0 or source <= parent or measured.min == 0 or measured.min != measured.max or
            measured.line == 0 or measured.baseline > measured.line or
            measured.ink_above > measured.baseline or measured.ink_below > measured.line - measured.baseline or
            measured.ink_right == 0 or measured.ink_right > measured.max)
            return null;
        return .{ .source = source, .parent = parent, .measured = measured };
    }

    pub fn matches(self: OwnedFlexWord, measured: Measurement) bool {
        return init(self.source, self.parent, measured) != null and std.meta.eql(self.measured, measured);
    }

    pub fn fitsInline(self: OwnedFlexWord, inline_size: u32) bool {
        return self.measured.max <= inline_size;
    }

    pub fn fits(self: OwnedFlexWord, inline_size: u32, block_size: u32) bool {
        return self.fitsInline(inline_size) and self.measured.line <= block_size;
    }

    /// Nonreplaced, non-scrollable single normal line on a column's main
    /// axis. The content suggestion is one actual line, not glyph height,
    /// and is capped by an authored definite preferred and maximum size.
    pub fn automaticBlockMinimum(self: OwnedFlexWord, preferred: ?u32, maximum: u32) u32 {
        return @min(self.measured.line, @min(preferred orelse maximum, maximum));
    }
};

test "whole run requires matching advances and ink bounds and keeps line separate from preferred height" {
    const m: OwnedFlexWord.Measurement = .{
        .min = 1099,
        .max = 1099,
        .line = 1280,
        .baseline = 832,
        .ink_above = 652,
        .ink_below = 127,
        .ink_right = 1091,
    };
    const word = OwnedFlexWord.init(9, 7, m).?;
    try std.testing.expect(word.fits(1099, 1280));
    try std.testing.expect(!word.fits(1098, 1280));
    try std.testing.expect(!word.fits(1200, 1279));
    try std.testing.expectEqual(@as(u32, 1280), word.automaticBlockMinimum(1600, 1800));
    try std.testing.expectEqual(@as(u32, 1173), word.automaticBlockMinimum(1173, 1800));
    var inconsistent = m;
    inconsistent.ink_below = 449;
    try std.testing.expect(OwnedFlexWord.init(9, 7, inconsistent) == null);
    inconsistent = m;
    inconsistent.min = 1000;
    try std.testing.expect(!word.matches(inconsistent));
    try std.testing.expect(OwnedFlexWord.init(9, 9, m) == null);
}
