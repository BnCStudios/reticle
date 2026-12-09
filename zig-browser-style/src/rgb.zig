const std = @import("std");

const spaces = " \t\r\n\x0c";
const Number = struct { value: f64, percent: bool };

/// CSS <number> syntax, checked before using Zig's numeric conversion. In
/// particular Zig's hex, underscore, NaN and infinity spellings aren't CSS.
pub fn number(text: []const u8) ?Number {
    var raw = std.mem.trim(u8, text, spaces);
    if (raw.len == 0) return null;
    const percent = raw[raw.len - 1] == '%';
    if (percent) raw = raw[0 .. raw.len - 1];
    if (raw.len == 0 or raw.len > 64) return null;
    var i: usize = if (raw[0] == '+' or raw[0] == '-') 1 else 0;
    const begin = i;
    while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    const leading = i - begin;
    if (i + 1 < raw.len and raw[i] == '.' and std.ascii.isDigit(raw[i + 1])) {
        i += 1;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    } else if (leading == 0) return null;
    if (i < raw.len and (raw[i] == 'e' or raw[i] == 'E')) {
        i += 1;
        if (i < raw.len and (raw[i] == '+' or raw[i] == '-')) i += 1;
        const start = i;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
        if (i == start) return null;
    }
    if (i != raw.len) return null;
    const value = std.fmt.parseFloat(f64, raw) catch return null;
    return .{ .value = value, .percent = percent };
}

pub fn isOpaque(raw: []const u8) bool {
    const alpha = number(raw) orelse return false;
    var token = std.mem.trim(u8, raw, spaces);
    if (alpha.percent) token = token[0 .. token.len - 1];
    if (token[0] == '-') return false;
    if (token[0] == '+') token = token[1..];
    const e = std.mem.indexOfAny(u8, token, "eE") orelse token.len;
    const exponent: i32 = if (e == token.len) 0 else blk: {
        const spelling = token[e + 1 ..];
        break :blk std.fmt.parseInt(i32, spelling, 10) catch (if (spelling[0] == '-') @as(i32, -1000) else 1000);
    };
    const mantissa = token[0..e];
    const decimal = std.mem.indexOfScalar(u8, mantissa, '.') orelse mantissa.len;
    var leading: i32 = 0;
    for (mantissa) |ch| {
        if (ch == '.') continue;
        if (ch != '0') {
            const order = @as(i32, @intCast(decimal)) - leading - 1 + std.math.clamp(exponent, -1000, 1000);
            // Compare to the exact power-of-ten threshold below. Do not let
            // conversion to binary64 round a just-sub-opaque alpha up to one.
            return order >= (if (alpha.percent) @as(i32, 2) else 0);
        }
        leading += 1;
    }
    return false;
}

fn bytes(channels: [3]Number) [3]u8 {
    var result: [3]u8 = undefined;
    for (channels, &result) |channel, *out| {
        const value = if (channel.percent)
            std.math.clamp(channel.value, 0.0, 100.0) * 255.0 / 100.0
        else
            std.math.clamp(channel.value, 0.0, 255.0);
        out.* = @intFromFloat(@round(value));
    }
    return result;
}

/// Separate invalid syntax from a valid numeric alpha the renderer cannot
/// represent. Only exactly opaque results (after CSS clamping) are admitted.
/// Comments are token separators, never deleted to concatenate numbers.
pub const Analysis = union(enum) { opaque_rgb: [3]u8, translucent, invalid, unsupported };
pub const max_source_bytes = 1024;

pub fn analyze(raw: []const u8) ?Analysis {
    const open = std.mem.indexOfScalar(u8, raw, '(') orelse return null;
    const name = raw[0..open];
    if (!std.ascii.eqlIgnoreCase(name, "rgb") and !std.ascii.eqlIgnoreCase(name, "rgba")) return null;
    if (raw.len > max_source_bytes) return .unsupported;
    if (raw[raw.len - 1] != ')') return .invalid;
    const args = raw[open + 1 .. raw.len - 1];
    if (std.mem.indexOf(u8, args, "/*") == null) return analyzeArgs(args);

    var normalized: [max_source_bytes]u8 = undefined;
    var i: usize = 0;
    var j: usize = 0;
    while (i < args.len) {
        if (std.mem.startsWith(u8, args[i..], "/*")) {
            const end = std.mem.indexOfPos(u8, args, i + 2, "*/") orelse return .invalid;
            normalized[j] = ' ';
            i = end + 2;
        } else {
            normalized[j] = args[i];
            i += 1;
        }
        j += 1;
    }
    return analyzeArgs(normalized[0..j]);
}

fn analyzeArgs(args: []const u8) Analysis {
    if (std.mem.indexOfAny(u8, args, "()\\") != null) return .unsupported;
    // Missing channels and relative colors are not the numeric opaque subset.
    var words = std.mem.tokenizeAny(u8, args, spaces ++ ",/");
    if (words.next()) |first| {
        if (std.ascii.eqlIgnoreCase(first, "from")) return .unsupported;
        if (std.ascii.eqlIgnoreCase(first, "none")) return .unsupported;
    }
    while (words.next()) |word| {
        if (std.ascii.eqlIgnoreCase(word, "none")) return .unsupported;
    }
    var channels: [3]Number = undefined;
    var is_opaque = true;
    if (std.mem.indexOfScalar(u8, args, ',') != null) {
        var list = std.mem.splitScalar(u8, args, ',');
        for (&channels) |*channel| channel.* = number(list.next() orelse return .invalid) orelse return .invalid;
        if (channels[0].percent != channels[1].percent or channels[1].percent != channels[2].percent) return .invalid;
        if (list.next()) |raw_alpha| {
            _ = number(raw_alpha) orelse return .invalid;
            is_opaque = isOpaque(raw_alpha);
        }
        if (list.next() != null) return .invalid;
    } else {
        var sections = std.mem.splitScalar(u8, args, '/');
        var list = std.mem.tokenizeAny(u8, sections.next() orelse return .invalid, spaces);
        for (&channels) |*channel| channel.* = number(list.next() orelse return .invalid) orelse return .invalid;
        if (list.next() != null) return .invalid;
        if (sections.next()) |raw_alpha| {
            _ = number(raw_alpha) orelse return .invalid;
            is_opaque = isOpaque(raw_alpha);
        }
        if (sections.next() != null) return .invalid;
    }
    return if (is_opaque) .{ .opaque_rgb = bytes(channels) } else .translucent;
}

/// Compatible convenience predicate for callers needing only opaque colors.
pub fn parse(raw: []const u8) ?[3]u8 {
    return switch (analyze(raw) orelse return null) {
        .opaque_rgb => |rgb| rgb,
        else => null,
    };
}

test "opaque RGB accepts both syntax forms without accepting unrenderable colors" {
    const check = std.testing.expectEqual;
    try check(@as(?[3]u8, .{ 255, 128, 0 }), parse("rgb(101%,50%,-2%)"));
    try check(@as(?[3]u8, .{ 26, 128, 0 }), parse("RGBA(10% 127.5 0e2 / 2)"));
    try check(@as(?[3]u8, .{ 128, 50, 0 }), parse("rgb(128 50 0/100%)"));
    for ([_][]const u8{ "rgb(1, 2%, 3)", "rgb(1 2 3/.9)", "rgb(0x1 2 3)", "rgb(1. 2 3)", "rgb(1 2 3 /1/1)", "rgb(NaN 13 7)", "rgb(1,2,3,1,1)" }) |value| {
        try check(@as(?[3]u8, null), parse(value));
    }
}

test "RGB classification never rounds just-sub-opaque alpha up and never concatenates commented tokens" {
    try std.testing.expectEqual(Analysis.translucent, analyze("rgba(13,110,253,.999999999999999999999999)").?);
    try std.testing.expectEqual(Analysis.translucent, analyze("rgb(1 2 3/99.99999999999999999999%)").?);
    try std.testing.expectEqual(Analysis.translucent, analyze("rgba(1,2,3,-1)").?);
    try std.testing.expectEqual(Analysis.translucent, analyze("rgba(1,2,3,+0e1000)").?);
    try std.testing.expectEqual([3]u8{ 1, 2, 3 }, analyze("rgb(1/**/2/**/3/+10e1%)").?.opaque_rgb);
    try std.testing.expectEqual([3]u8{ 1, 2, 3 }, analyze("rgba(1,/*comment*/2,3,0.1e1)").?.opaque_rgb);
    try std.testing.expectEqual(Analysis.invalid, analyze("rgb(1/**/2,3,4)").?);
    try std.testing.expectEqual(Analysis.invalid, analyze("rgba(1,2%,3,1)").?);
    try std.testing.expectEqual(Analysis.unsupported, analyze("rgb(from red r g b)").?);
    try std.testing.expectEqual(Analysis.unsupported, analyze("rgb(none 2 3)").?);
}
