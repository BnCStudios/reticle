//! Bounded specified Grid syntax. Unsupported forms never lower to another value.
const std = @import("std");
const space = " \t\n\r\x0c";
pub const Error = error{UnsupportedValue};
pub const Flow = enum {
    row,
    column,
    row_dense,
    column_dense,

    pub fn parse(raw: []const u8) Error!Flow {
        var tokens = std.mem.tokenizeAny(u8, raw, space);
        var axis: ?bool = null;
        var dense = false;
        while (tokens.next()) |token| {
            if (std.ascii.eqlIgnoreCase(token, "dense")) {
                if (dense) return error.UnsupportedValue;
                dense = true;
            } else {
                if (axis != null) return error.UnsupportedValue;
                axis = if (std.ascii.eqlIgnoreCase(token, "column")) true else if (std.ascii.eqlIgnoreCase(token, "row")) false else return error.UnsupportedValue;
            }
        }
        if (axis == null and !dense) return error.UnsupportedValue;
        return if (axis orelse false) (if (dense) .column_dense else .column) else (if (dense) .row_dense else .row);
    }
};
pub const AutoRepeat = struct { start: u8, len: u8, collapse: bool = false };
pub const Track = struct {
    unit: enum { px64, percent },
    minimum: u32,
    /// Millionths of one fr, or null for fixed tracks.
    flex: ?u32 = null,
    minimum_is_auto: bool = false,
    auto_track: bool = false,
    maximum: ?u32 = null,
};
pub const List = struct {
    tracks: [8]Track = undefined,
    len: u8 = 0,
    auto_repeat: ?AutoRepeat = null,

    pub fn parse(raw: []const u8) Error!List {
        const text = std.mem.trim(u8, raw, space);
        if (std.ascii.eqlIgnoreCase(text, "none")) return .{};
        return parseTracks(text, true);
    }

    pub fn autoTracks(raw: []const u8) Error!List {
        // The auto-track pattern doesn't accept repeat() or 'none'.
        return parseTracks(std.mem.trim(u8, raw, space), false);
    }

    fn functionEnd(text: []const u8) Error!usize {
        var depth: usize = 0;
        for (text, 0..) |byte, i| switch (byte) {
            '(' => {
                depth += 1;
                // Only the minmax() inside a fixed-count repeat() is supported.
                if (depth > 2) return error.UnsupportedValue;
            },
            ')' => {
                if (depth == 0) return error.UnsupportedValue;
                depth -= 1;
                if (depth == 0) return i + 1;
            },
            else => {},
        };
        return error.UnsupportedValue;
    }

    fn parseTracks(text: []const u8, allow_repeat: bool) Error!List {
        var out: List = .{};
        var tail = text;
        while (tail.len != 0) {
            if (out.len == out.tracks.len) return error.UnsupportedValue;
            const start = tail;
            const repeat = start.len >= 7 and std.ascii.eqlIgnoreCase(start[0..7], "repeat(");
            const minmax = start.len >= 7 and std.ascii.eqlIgnoreCase(start[0..7], "minmax(");
            const next = if (repeat or minmax)
                try functionEnd(start)
            else
                std.mem.indexOfAny(u8, start, space) orelse start.len;
            if (next < start.len and std.mem.indexOfScalar(u8, space, start[next]) == null)
                return error.UnsupportedValue;
            if (repeat) {
                if (!allow_repeat) return error.UnsupportedValue;
                // repeat(count, list); commas inside a minmax() belong to
                // its body, not the count, which must be the first argument.
                const args = start[7 .. next - 1];
                const comma = std.mem.indexOfScalar(u8, args, ',') orelse return error.UnsupportedValue;
                const first = std.mem.trim(u8, args[0..comma], space);
                const list = try parseTracks(std.mem.trim(u8, args[comma + 1 ..], space), false);
                const auto_fit = std.ascii.eqlIgnoreCase(first, "auto-fit");
                const auto_fill = std.ascii.eqlIgnoreCase(first, "auto-fill");
                const count = if (auto_fill or auto_fit) concrete: {
                    if (out.auto_repeat != null) return error.UnsupportedValue;
                    for (list.tracks[0..list.len]) |item| {
                        // Resolve only a definite pattern in this profile.
                        if (item.unit != .px64 or item.minimum_is_auto or item.minimum < 64)
                            return error.UnsupportedValue;
                    }
                    out.auto_repeat = .{ .start = out.len, .len = list.len, .collapse = auto_fit };
                    break :concrete 1;
                } else try Line.positive(first);
                if (@as(usize, count) * list.len > out.tracks.len - out.len)
                    return error.UnsupportedValue;
                for (0..count) |_| {
                    @memcpy(out.tracks[out.len..][0..list.len], list.tracks[0..list.len]);
                    out.len += list.len;
                }
            } else {
                out.tracks[out.len] = try track(start[0..next]);
                out.len += 1;
            }
            tail = std.mem.trimStart(u8, start[next..], space);
        }
        if (out.len == 0) return error.UnsupportedValue;
        return out;
    }
};

pub const Line = union(enum) {
    auto,
    line: u8,
    from_end: u8,
    span: u8,

    pub fn parse(raw: []const u8) Error!Line {
        const value = std.mem.trim(u8, raw, space);
        if (std.ascii.eqlIgnoreCase(value, "auto")) return .auto;
        if (std.mem.indexOfAny(u8, value, space)) |i| {
            if (!std.ascii.eqlIgnoreCase(value[0..i], "span")) return error.UnsupportedValue;
            return .{ .span = try positive(std.mem.trim(u8, value[i..], space)) };
        }
        if (value.len > 1 and value[0] == '-' and std.ascii.isDigit(value[1]))
            return .{ .from_end = try positive(value[1..]) };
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
    if (std.ascii.eqlIgnoreCase(value, "auto")) return .{ .unit = .px64, .minimum = 0, .auto_track = true };
    if (value.len >= 8 and std.ascii.eqlIgnoreCase(value[0..7], "minmax(")) {
        if (value[value.len - 1] != ')') return error.UnsupportedValue;
        const args = value[7 .. value.len - 1];
        const comma = std.mem.indexOfScalar(u8, args, ',') orelse return error.UnsupportedValue;
        const minimum = std.mem.trim(u8, args[0..comma], space);
        var t: Track = if (std.ascii.eqlIgnoreCase(minimum, "auto"))
            .{ .unit = .px64, .minimum = 0, .minimum_is_auto = true }
        else
            try fixed(minimum);
        const flex = std.mem.trim(u8, args[comma + 1 ..], space);
        if (std.ascii.eqlIgnoreCase(flex, "auto") and !t.minimum_is_auto and t.unit == .px64) {
            t.auto_track = true;
            return t;
        }
        if (!std.ascii.endsWithIgnoreCase(flex, "fr")) {
            const maximum = try fixed(flex);
            if (t.minimum_is_auto or maximum.unit != t.unit) return error.UnsupportedValue;
            // Equal or inverted bounds collapse to the minimum. A
            // genuine higher cap survives to the maximize-tracks phase.
            t.maximum = if (maximum.minimum > t.minimum) maximum.minimum else null;
            return t;
        }
        t.flex = try number(flex[0 .. flex.len - 2], 1_000_000, 1_000_000_000);
        return t;
    }
    if (std.ascii.endsWithIgnoreCase(value, "fr")) return .{
        .unit = .px64,
        .minimum = 0,
        .flex = try number(value[0 .. value.len - 2], 1_000_000, 1_000_000_000),
        .minimum_is_auto = true,
    };
    return fixed(value);
}

test "exact fixed-point Track syntax and positive authored lines" {
    const value = try List.parse("12.5PX minmax( 0, .5fr) 20%");
    try std.testing.expectEqual(@as(u8, 3), value.len);
    try std.testing.expectEqual(@as(u32, 800), value.tracks[0].minimum);
    try std.testing.expectEqual(@as(u32, 500_000), value.tracks[1].flex.?);
    try std.testing.expectEqual(@as(u32, 200_000), value.tracks[2].minimum);
    try std.testing.expectEqual(Line{ .span = 2 }, try Line.parse("SPAN 2"));
    const auto_min = try List.parse("1fr minmax(auto, 2fr) minmax(0, 1fr)");
    try std.testing.expect(auto_min.tracks[0].minimum_is_auto);
    try std.testing.expect(auto_min.tracks[1].minimum_is_auto);
    try std.testing.expect(!auto_min.tracks[2].minimum_is_auto);
    try std.testing.expectEqual(@as(u32, 2_000_000), auto_min.tracks[1].flex.?);
    try std.testing.expectError(error.UnsupportedValue, List.parse("-1fr"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("minmax(auto, 1px)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("1.01px"));
    try std.testing.expectEqual(Line{ .from_end = 1 }, try Line.parse("-1"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("span -1"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("-0"));
    try std.testing.expectError(error.UnsupportedValue, Line.parse("-+1"));
}

test "fixed repeats expand bounded lists without conflating automatic repeat or track minima" {
    const list = try List.parse("5px repeat(2, 10px minmax(auto,1fr)) 25%");
    try std.testing.expectEqual(@as(u8, 6), list.len);
    try std.testing.expectEqual(@as(u32, 640), list.tracks[1].minimum);
    try std.testing.expectEqual(list.tracks[1], list.tracks[3]);
    try std.testing.expectEqual(list.tracks[2], list.tracks[4]);
    try std.testing.expect(list.tracks[4].minimum_is_auto);
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(auto-fill, 1fr)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, repeat(2, 10px))"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(5, 10px 20px)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(0, 10px)"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, )"));
    try std.testing.expectError(error.UnsupportedValue, List.parse("repeat(2, 10px)20px"));
}
