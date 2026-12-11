//! Bounded typed absolute opaque Lab token for native vector paint.
const std = @import("std");
const numeric = @import("rgb.zig");

pub const Lab = struct {
    l: f64,
    a: f64,
    b: f64,

    pub fn deviceSrgb(self: Lab) [3]f64 {
        const absolute = @import("absolute_color.zig");
        const linear = absolute.labToLinearSrgb(.{ self.l, self.a, self.b });
        return .{ absolute.encodeExtendedSrgb(linear[0]), absolute.encodeExtendedSrgb(linear[1]), absolute.encodeExtendedSrgb(linear[2]) };
    }

    pub fn parse(raw: []const u8) ?Lab {
        const text = std.mem.trim(u8, raw, " \t\r\n\x0c");
        if (!std.ascii.startsWithIgnoreCase(text, "lab(") or text.len < 6 or text[text.len - 1] != ')')
            return null;
        var components = std.mem.tokenizeAny(u8, text[4 .. text.len - 1], " \t\r\n\x0c");
        const l = component(components.next() orelse return null, true) orelse return null;
        const a = component(components.next() orelse return null, false) orelse return null;
        const b = component(components.next() orelse return null, false) orelse return null;
        if (components.next() != null or l < 0 or l > 100 or @abs(a) > 125 or @abs(b) > 125) return null;
        return .{ .l = l, .a = a, .b = b };
    }

    fn component(term: []const u8, lightness: bool) ?f64 {
        // The downstream typed serializer prints at most 10 fractional
        // digits. Refuse a token that would lose its authored precision.
        const text = if (lightness and std.mem.endsWith(u8, term, "%")) term[0 .. term.len - 1] else term;
        if (text.len == 0 or text.len > 16) return null;
        for (text) |c| if (!std.ascii.isDigit(c) and c != '.' and c != '-' and c != '+') return null;
        if (std.mem.indexOfScalar(u8, text, '.')) |at| if (text.len - at - 1 > 10) return null;
        const n = numeric.number(text) orelse return null;
        if (n.percent or !std.math.isFinite(n.value)) return null;
        return n.value;
    }
};

test "typed absolute opaque Lab keeps capture components without gamut quantization" {
    const expected: Lab = .{ .l = 70.687, .a = -23.6078, .b = -45.9483 };
    try std.testing.expectEqualDeep(expected, Lab.parse("lab(70.687% -23.6078 -45.9483)").?);
    try std.testing.expectEqualDeep(expected, Lab.parse("LAB(70.687 -23.6078 -45.9483)").?);
    for ([_][]const u8{ "lab(70.687 -23.6078 -45.9483 / .5)", "lab(from red l a b)", "lab(1 2 3)</path>", "lab(101 2 3)", "lab(1.12345678901 2 3)" }) |bad| {
        try std.testing.expectEqual(@as(?Lab, null), Lab.parse(bad));
    }
}
