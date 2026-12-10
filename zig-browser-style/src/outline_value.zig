//! Computed rectangular CSS outline lanes. No layout edges are changed.
const std = @import("std");
const font = @import("font_length.zig");
const Visual = @import("visual_values.zig");

pub const Stroke = enum {
    none,
    solid,
    double,
    dotted,
    dashed,
    groove,
    ridge,
    inset,
    outset,
    auto,

    pub fn parse(raw: []const u8) ?Stroke {
        for (std.enums.values(Stroke)) |value| {
            if (std.ascii.eqlIgnoreCase(raw, @tagName(value))) return value;
        }
        return null;
    }
};

pub const Length = struct {
    source: font.Length,

    pub const medium: Length = .{ .source = .{ .unit = .px, .magnitude = 3 } };
    pub const zero: Length = .{ .source = .{ .unit = .px, .magnitude = 0 } };

    pub fn parse(raw: []const u8, signed: bool) error{ InvalidSyntax, UnsupportedValue }!Length {
        const plain = if (signed) font.parse(raw) else Visual.borderWidth(raw);
        if (plain) |value| {
            if (value.unit == .percent) return error.InvalidSyntax;
            return .{ .source = value };
        }
        // Negative widths and percentages are invalid, not unimplemented
        // geometry: do not replace a previous valid cascade declaration.
        if (font.parse(raw)) |value| {
            if (value.magnitude < 0 or value.unit == .percent) return error.InvalidSyntax;
        }
        // A CSS length multiplied by zero is independent of its font or
        // viewport basis. Negative widths are invalid before unit resolution.
        var unit = raw.len;
        while (unit > 0 and std.ascii.isAlphabetic(raw[unit - 1])) unit -= 1;
        if (unit != raw.len) {
            const value = font.number(raw[0..unit]);
            const units = .{ "ex", "rex", "ch", "rch", "ic", "ric", "cap", "rcap", "lh", "rlh", "vw", "vh", "vi", "vb", "vmin", "vmax", "svw", "svh", "lvw", "lvh", "dvw", "dvh", "cqw", "cqh", "cqi", "cqb", "cqmin", "cqmax" };
            if (value) |n| inline for (units) |suffix| {
                if (std.ascii.eqlIgnoreCase(raw[unit..], suffix)) {
                    if (n == 0) return .zero;
                    if (!signed and n < 0) return error.InvalidSyntax;
                }
            };
        }
        if (font.number(raw) != null) return error.InvalidSyntax;
        return error.UnsupportedValue;
    }

    pub fn computed(self: Length, em: f64, rem: f64) error{UnsupportedValue}!Length {
        const px = self.source.resolve(em, rem);
        if (!std.math.isFinite(px) or @abs(px) > 8192) return error.UnsupportedValue;
        return .{ .source = .{ .unit = .px, .magnitude = px } };
    }
};

test "outline dimensions retain signed offsets and canonicalize inherited lengths" {
    const width = try (try Length.parse("1.5em", false)).computed(20, 16);
    try std.testing.expectEqual(@as(f64, 30), width.source.magnitude);
    try std.testing.expectEqual(font.Unit.px, width.source.unit);
    try std.testing.expectEqual(@as(f64, -5), (try Length.parse("-5px", true)).source.magnitude);
    try std.testing.expectError(error.InvalidSyntax, Length.parse("-1px", false));
    try std.testing.expectError(error.InvalidSyntax, Length.parse("10%", false));
    try std.testing.expectError(error.UnsupportedValue, Length.parse("10ex", false));
    try std.testing.expectError(error.InvalidSyntax, Length.parse("-1ex", false));
    try std.testing.expectEqual(Length.zero, try Length.parse("0ex", false));
}
