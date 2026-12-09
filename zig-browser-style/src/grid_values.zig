//! Bounded specified Grid syntax. Unsupported forms never lower to another value.
const std = @import("std");
const space = " \t\n\r\x0c";
pub const Error = error{UnsupportedValue};
pub const Track = struct {
    unit: enum { px64, percent },
    minimum: u32,
    /// Millionths of one fr, or null for fixed tracks.
    flex: ?u32 = null,
};
pub const List = struct {
    tracks: [8]Track = undefined,
    len: u8 = 0,

    pub fn parse(raw: []const u8) Error!List {
        const text = std.mem.trim(u8, raw, space);
        var out: List = .{};
        if (std.ascii.eqlIgnoreCase(text, "none")) return out;
        var tail = text;
        while (tail.len != 0) {
            if (out.len == out.tracks.len) return error.UnsupportedValue;
            const start = tail;
            const next: usize = if (start.len >= 7 and std.ascii.eqlIgnoreCase(start[0..7], "minmax("))
                (std.mem.indexOfScalar(u8, start, ')') orelse return error.UnsupportedValue) + 1
            else
                std.mem.indexOfAny(u8, start, space) orelse start.len;
            out.tracks[out.len] = try track(start[0..next]);
            out.len += 1;
            if (next < start.len and std.mem.indexOfScalar(u8, space, start[next]) == null)
                return error.UnsupportedValue;
            tail = std.mem.trimStart(u8, start[next..], space);
        }
        if (out.len == 0) return error.UnsupportedValue;
        return out;
    }
};

pub const Line = union(enum) {
    auto,
    line: u8,
    span: u8,

    pub fn parse(raw: []const u8) Error!Line {
        const value = std.mem.trim(u8, raw, space);
        if (std.ascii.eqlIgnoreCase(value, "auto")) return .auto;
        if (std.mem.indexOfAny(u8, value, space)) |i| {
            if (!std.ascii.eqlIgnoreCase(value[0..i], "span")) return error.UnsupportedValue;
            return .{ .span = try positive(std.mem.trim(u8, value[i..], space)) };
        }
        return .{ .line = try positive(value) };
    }

    fn positive(text: []const u8) Error!u8 {
        if (text.len == 0) return error.UnsupportedValue;
        const digits = if (text[0] == '+') text[1..] else text;
        for (digits) |c| if (!std.ascii.isDigit(c)) return error.UnsupportedValue;
        const n = std.fmt.parseInt(u8, digits, 10) catch return error.UnsupportedValue;
        if (n == 0) return error.UnsupportedValue;
        return n;
    }
};

pub fn shorthand(raw: []const u8, cap: usize) Error![4]Line {
    var parts = std.mem.splitScalar(u8, raw, '/');
    var values: [4]Line = @splat(.auto);
    var len: usize = 0;
    while (parts.next()) |part| {
        if (len >= cap or len >= values.len) return error.UnsupportedValue;
        values[len] = try Line.parse(part);
        len += 1;
    }
    return values;
}

fn number(text: []const u8, scale: u64, cap: u32) Error!u32 {
    if (text.len == 0 or text.len > 13) return error.UnsupportedValue;
    var value: u64 = 0;
    var divisor: u64 = 1;
    var decimal = false;
    var saw_digit = false;
    for (text, 0..) |c, i| {
        if (c == '+' and i == 0) continue;
        if (c == '.' and !decimal and i + 1 < text.len) {
            decimal = true;
            continue;
        }
        if (!std.ascii.isDigit(c)) return error.UnsupportedValue;
        saw_digit = true;
        value = value * 10 + c - '0';
        if (decimal) divisor *= 10;
    }
    if (!saw_digit) return error.UnsupportedValue;
    const product = std.math.mul(u64, value, scale) catch return error.UnsupportedValue;
    if (product % divisor != 0 or product / divisor > cap) return error.UnsupportedValue;
    return @intCast(product / divisor);
}

fn fixed(value: []const u8) Error!Track {
    if (std.ascii.endsWithIgnoreCase(value, "px")) return .{
        .unit = .px64,
        .minimum = try number(value[0 .. value.len - 2], 64, 1 << 28),
    };
    if (std.mem.endsWith(u8, value, "%")) return .{
        .unit = .percent,
        .minimum = try number(value[0 .. value.len - 1], 10_000, 1 << 28),
    };
    if (try number(value, 1, 0) == 0) return .{ .unit = .px64, .minimum = 0 };
    return error.UnsupportedValue;
}

fn track(value: []const u8) Error!Track {
    if (value.len >= 8 and std.ascii.eqlIgnoreCase(value[0..7], "minmax(")) {
        if (value[value.len - 1] != ')') return error.UnsupportedValue;
        const args = value[7 .. value.len - 1];
        const comma = std.mem.indexOfScalar(u8, args, ',') orelse return error.UnsupportedValue;
        var t = try fixed(std.mem.trim(u8, args[0..comma], space));
        const flex = std.mem.trim(u8, args[comma + 1 ..], space);
        if (!std.ascii.endsWithIgnoreCase(flex, "fr")) return error.UnsupportedValue;
        t.flex = try number(flex[0 .. flex.len - 2], 1_000_000, 1_000_000_000);
        return t;
    }
    return fixed(value);
}

test "exact fixed-point Track syntax and positive authored lines" {
    const value = try List.parse("12.5PX minmax( 0, .5fr) 20%");
    try std.testing.expectEqual(@as(u8, 3), value.len);
    try std.testing.expectEqual(@as(u32, 800), value.tracks[0].minimum);
    try std.testing.expectEqual(@as(u32, 500_000), value.tracks[1].flex.?);
    try std.testing.expectEqual(@as(u32, 200_000), value.tracks[2].minimum);
    try std.testing.expectEqual(Line{ .span = 2 }, try Line.parse("SPAN 2"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("1fr"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("minmax(auto, 1fr)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("1.01px"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("-1"));
}
