//! Pure bounded authored aspect-ratio grammar. An exact decimal scale avoids
//! accidental drift before integer geometry certification.
const std = @import("std");

pub const Ratio = struct { wide: u32, tall: u32, content_basis: bool = false };
pub const Value = union(enum) { auto, ratio: Ratio };
const unit = 1_000_000;
const blank = " \t\r\n\x0c";

fn trim(value: []const u8) []const u8 {
    return std.mem.trim(u8, value, blank);
}

fn number(value: []const u8) error{Unsupported}!u32 {
    var chars = value;
    if (chars.len > 1 and chars[0] == '+') chars = chars[1..];
    var split = std.mem.splitScalar(u8, chars, '.');
    const whole = split.next() orelse unreachable;
    const fraction = split.next();
    const fraction_len = if (fraction) |digits| digits.len else 0;
    if (split.next() != null or (whole.len == 0 and fraction_len == 0))
        return error.Unsupported;
    if (whole.len > 4 or fraction_len > 6) return error.Unsupported;
    var value_fixed: u64 = 0;
    for (whole) |digit| {
        if (!std.ascii.isDigit(digit)) return error.Unsupported;
        value_fixed = value_fixed * 10 + digit - '0';
    }
    value_fixed *= unit;
    if (fraction) |digits| {
        if (digits.len == 0) return error.Unsupported;
        var pow: u32 = unit;
        for (digits) |digit| {
            if (!std.ascii.isDigit(digit)) return error.Unsupported;
            pow /= 10;
            value_fixed += @as(u64, pow) * (digit - '0');
        }
    }
    return std.math.cast(u32, value_fixed) orelse error.Unsupported;
}

pub fn parse(source: []const u8) error{Unsupported}!Value {
    var raw = trim(source);
    if (std.ascii.eqlIgnoreCase(raw, "auto")) return .auto;
    var content_basis = false;
    if (raw.len > 4 and std.ascii.eqlIgnoreCase(raw[0..4], "auto") and
        std.mem.indexOfScalar(u8, blank, raw[4]) != null)
    {
        raw = trim(raw[4..]);
        content_basis = true;
    } else if (raw.len > 4 and std.ascii.eqlIgnoreCase(raw[raw.len - 4 ..], "auto") and
        std.mem.indexOfScalar(u8, blank, raw[raw.len - 5]) != null)
    {
        raw = trim(raw[0 .. raw.len - 4]);
        content_basis = true;
    }
    var components = std.mem.splitScalar(u8, raw, '/');
    const wide = try number(trim(components.next() orelse unreachable));
    const tall = if (components.next()) |component| try number(trim(component)) else unit;
    if (components.next() != null) return error.Unsupported;
    // A degenerate ratio behaves as auto in used non-replaced layout.
    if (wide == 0 or tall == 0) return .auto;
    const gcd = std.math.gcd(wide, tall);
    return .{ .ratio = .{ .wide = wide / gcd, .tall = tall / gcd, .content_basis = content_basis } };
}

test "non-replaced preferred ratios normalize exact decimals and auto alternatives" {
    try std.testing.expectEqual(Ratio{ .wide = 3, .tall = 2, .content_basis = true }, (try parse("AuTO 1.5")).ratio);
    try std.testing.expectEqual(Ratio{ .wide = 3, .tall = 2, .content_basis = true }, (try parse("+3 / 2 AUTO")).ratio);
    try std.testing.expectEqual(Ratio{ .wide = 2, .tall = 1 }, (try parse("1 / .5")).ratio);
    try std.testing.expectEqual(Value.auto, try parse("5 / 0"));
    for ([_][]const u8{ "-1", "1 /", "auto auto", "1 / 2 / 3", "1.0000001", "NaN", "3/**/4", "3." }) |value|
        try std.testing.expectError(error.Unsupported, parse(value));
}
