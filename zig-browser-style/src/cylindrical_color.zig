const std = @import("std");
const rgb = @import("rgb.zig");
const spaces = " \t\r\n\x0c";

fn angle(input: []const u8) ?f64 {
    const text = std.mem.trim(u8, input, spaces);
    const Unit = struct { suffix: []const u8, period: f64 };
    const units = [_]Unit{
        .{ .suffix = "grad", .period = 400 },
        .{ .suffix = "deg", .period = 360 },
        .{ .suffix = "rad", .period = 2 * std.math.pi },
        .{ .suffix = "turn", .period = 1 },
    };
    var digits = text;
    var period: f64 = 360;
    for (units) |unit| {
        if (!std.ascii.endsWithIgnoreCase(text, unit.suffix)) continue;
        digits = text[0 .. text.len - unit.suffix.len];
        if (digits.len == 0 or std.mem.trimEnd(u8, digits, spaces).len != digits.len) return null;
        period = unit.period;
        break;
    }
    const n = rgb.number(digits) orelse return null;
    if (n.percent or !std.math.isFinite(n.value)) return null;
    return @mod(n.value, period) / period;
}

fn chromatic(hue: f64) [3]f64 {
    const sector = hue * 6;
    const intermediate = 1 - @abs(@mod(sector, 2.0) - 1);
    return switch (@as(u8, @intFromFloat(sector))) {
        0, 6 => .{ 1, intermediate, 0 },
        1 => .{ intermediate, 1, 0 },
        2 => .{ 0, 1, intermediate },
        3 => .{ 0, intermediate, 1 },
        4 => .{ intermediate, 0, 1 },
        5 => .{ 1, 0, intermediate },
        else => unreachable,
    };
}

fn quantize(base: [3]f64, scale: f64, offset: f64) [3]u8 {
    var result: [3]u8 = undefined;
    for (&result, base) |*out, primary|
        out.* = @intFromFloat(@round(std.math.clamp(@mulAdd(f64, primary, scale, offset), 0, 100) * 255 / 100));
    return result;
}

/// Opaque CSS Color 4 HSL/HWB samples for the SDR raster. Extended
/// Modern HSL saturation stays extended until device conversion. The
/// legacy comma grammar clamps saturation before conversion, matching
/// the observed Chromium compatibility behavior. Missing channels,
/// and HSL lightness outside the measured range stay unsupported.
pub fn parse(raw: []const u8) ?[3]u8 {
    const open = std.mem.indexOfScalar(u8, raw, '(') orelse return null;
    const name = raw[0..open];
    const hwb = std.ascii.eqlIgnoreCase(name, "hwb");
    if (!hwb and !std.ascii.eqlIgnoreCase(name, "hsl") and !std.ascii.eqlIgnoreCase(name, "hsla")) return null;
    if (raw[raw.len - 1] != ')') return null;
    const args = raw[open + 1 .. raw.len - 1];
    const legacy = std.mem.indexOfScalar(u8, args, ',') != null;
    var parts: [3][]const u8 = undefined;
    if (legacy) {
        if (hwb) return null;
        var list = std.mem.splitScalar(u8, args, ',');
        for (&parts) |*part| part.* = list.next() orelse return null;
        if (list.next()) |alpha| if (!rgb.isOpaque(alpha)) return null;
        if (list.next() != null) return null;
    } else {
        var sections = std.mem.splitScalar(u8, args, '/');
        var list = std.mem.tokenizeAny(u8, sections.next() orelse return null, spaces);
        for (&parts) |*part| part.* = list.next() orelse return null;
        if (list.next() != null) return null;
        if (sections.next()) |alpha| if (!rgb.isOpaque(alpha)) return null;
        if (sections.next() != null) return null;
    }

    const hue = angle(parts[0]) orelse return null;
    const first = rgb.number(parts[1]) orelse return null;
    const second = rgb.number(parts[2]) orelse return null;
    if (legacy and (!first.percent or !second.percent)) return null;
    if (!std.math.isFinite(first.value) or !std.math.isFinite(second.value) or second.value < 0) return null;
    const a = first.value;
    const b = second.value;
    if (hwb) {
        if (a < 0) return null;
        // Stay in percentage units until the final rounding. Computing
        // 1 - 0.3 - 0.5 in binary before mixing shifts an exact 50% tie.
        if (a + b >= 100) {
            const largest = @max(a, b);
            const white = a / largest;
            const black = b / largest;
            return quantize(@splat(0), 0, 100 * white / (white + black));
        }
        return quantize(chromatic(hue), 100 - (a + b), a);
    }
    if (a > 1_000_000 or b > 100) return null;
    const saturation = if (legacy) std.math.clamp(a, 0, 100) else @max(a, 0);
    const chroma = (100 - @abs(2 * b - 100)) * (saturation / 100);
    return quantize(chromatic(hue), chroma, b - chroma / 2);
}

test "opaque colors normalize hue, clamp negative saturation, and normalize gray HWB" {
    const eq = std.testing.expectEqual;
    try eq(@as(?[3]u8, .{ 0, 128, 0 }), parse("hsl(120,100%,25%)"));
    try eq(@as(?[3]u8, .{ 0, 0, 255 }), parse("hsla(-.3333333333333333turn 100 50% / 100%)"));
    try eq(@as(?[3]u8, .{ 102, 102, 102 }), parse("hsl(30deg,-5%,40%)"));
    try eq(@as(?[3]u8, .{ 77, 128, 77 }), parse("hwb(120 30% 50%)"));
    try eq(@as(?[3]u8, .{ 153, 77, 128 }), parse("hwb(320deg 30% 40%)"));
    try eq(@as(?[3]u8, .{ 51, 179, 51 }), parse("hwb(120 20% 30%)"));
    try eq(@as(?[3]u8, .{ 170, 170, 170 }), parse("hwb(0 200% 100%)"));
    try eq(@as(?[3]u8, .{ 137, 137, 137 }), parse("hwb(120 70% 60%)"));
    for ([_][]const u8{ "hwb(0,10%,20%)", "hsl(10 deg,20%,30%)", "hsl(0,20,30%)", "hsl(0 20% 30% /.5)", "hsl(none 20% 30%)", "hsl(3e999turn 20% 30%)", "hsl(0 1000001% 40%)", "hsl(60 140% 120%)" }) |value|
        try eq(@as(?[3]u8, null), parse(value));
}

test "extended HSL saturation is applied before clipping at the SDR surface" {
    const eq = std.testing.expectEqual;
    try eq(@as(?[3]u8, .{ 0, 255, 0 }), parse("hsl(120deg 140% 50%)"));
    try eq(@as(?[3]u8, .{ 153, 0, 0 }), parse("hsl(0, 200%, 30%)"));
    try eq(@as(?[3]u8, .{ 230, 0, 0 }), parse("hsla(360deg 200 30% / 1)"));
    try eq(@as(?[3]u8, .{ 255, 255, 34 }), parse("hsl(.16666666666666666turn 117% 60%)"));
}
