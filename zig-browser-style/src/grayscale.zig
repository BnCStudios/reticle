//! Narrow render leaf for one computed, full-strength grayscale filter.
//! Does not consume raw custom properties, multiple filters, opacity,
//! clipping or provenance. Color proof is for opaque sRGB pixels.
const std = @import("std");
pub const Held = error{UnprovedFullGrayscale};
pub const Effect = enum {
    none,
    full,
    pub fn resolved(raw: []const u8) Held!Effect {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, raw, " \t\r\n\x0c"), "none")) return .none;
        _ = try FullGrayscale.parseResolved(raw);
        return .full;
    }
    pub fn fullEffect(self: Effect) ?FullGrayscale {
        return if (self == .full) .full else null;
    }
};
pub const FullGrayscale = enum {
    full,

    pub fn parseResolved(raw: []const u8) Held!FullGrayscale {
        const s = std.mem.trim(u8, raw, " \t\r\n\x0c");
        if (!std.ascii.startsWithIgnoreCase(s, "grayscale(") or !std.mem.endsWith(u8, s, ")"))
            return error.UnprovedFullGrayscale;
        const value = std.mem.trim(u8, s["grayscale(".len .. s.len - 1], " \t\r\n\x0c");
        if (!std.mem.eql(u8, value, "1") and !std.mem.eql(u8, value, "100%")) return error.UnprovedFullGrayscale;
        return .full;
    }

    pub fn applyNeutralPremultiplied(self: FullGrayscale, rgb: [3]u8, alpha: u8) Held![3]u8 {
        // The opaque matrix cannot stand in for arbitrary fractional color.
        // For the measured signed mask its premultiplied channels are all the
        // same; the exact unity sum of the coefficients preserves every byte.
        if (rgb[0] != rgb[1] or rgb[1] != rgb[2] or rgb[0] > alpha) return error.UnprovedFullGrayscale;
        return self.applyOpaque(rgb);
    }

    pub fn applyOpaque(_: FullGrayscale, rgb: [3]u8) [3]u8 {
        const gray: u8 = @intCast((@as(u32, rgb[0]) * 2126 + @as(u32, rgb[1]) * 7152 + @as(u32, rgb[2]) * 722 + 5000) / 10000);
        return @splat(gray);
    }
};
test "exact computed grayscale admits only one proved effect" {
    for ([_][]const u8{ "grayscale(1)", "grayscale(100%)", " GRAYSCALE( 100% ) " }) |s|
        try std.testing.expectEqual(FullGrayscale.full, try FullGrayscale.parseResolved(s));
    for ([_][]const u8{ "grayscale(0.5)", "grayscale(1) blur(0px)", "grayscale(1) grayscale(1)", "var(--g)", "none", "grayscale(1/**/)", "grayscale(calc(100%))" }) |s|
        try std.testing.expectError(error.UnprovedFullGrayscale, FullGrayscale.parseResolved(s));
}
