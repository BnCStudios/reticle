const std = @import("std");
const ColorCSSOM = @import("color_cssom.zig");
const font = @import("font_length.zig");

pub const Error = error{UnsupportedValue};

pub const RingShadow = struct {
    inset: bool,
    spread_px: u32,
    color: [4]u8,
};

fn isExplicitZeroAlpha(raw: []const u8) bool {
    if (std.ascii.eqlIgnoreCase(raw, "transparent")) return true;
    if (raw.len == 5 and raw[0] == '#' and raw[4] == '0') {
        for (raw[1..]) |c| if (!std.ascii.isHex(c)) return false;
        return true;
    }
    if (raw.len == 9 and raw[0] == '#' and std.mem.eql(u8, raw[7..], "00")) {
        for (raw[1..]) |c| if (!std.ascii.isHex(c)) return false;
        return true;
    }
    return false;
}

fn containsCurrentColor(raw: []const u8) bool {
    const word = "currentcolor";
    if (raw.len < word.len) return false;
    for (0..raw.len - word.len + 1) |start| {
        if (std.ascii.eqlIgnoreCase(raw[start..][0..word.len], word)) return true;
    }
    return false;
}

fn nextToken(raw: []const u8, pos: *usize) Error!?[]const u8 {
    while (pos.* < raw.len and std.ascii.isWhitespace(raw[pos.*])) : (pos.* += 1) {}
    if (pos.* >= raw.len) return null;
    const start = pos.*;
    var depth: usize = 0;
    while (pos.* < raw.len) : (pos.* += 1) {
        const ch = raw[pos.*];
        if (ch == '(') {
            depth += 1;
            if (depth > 8) return error.UnsupportedValue;
        } else if (ch == ')') {
            if (depth == 0) return error.UnsupportedValue;
            depth -= 1;
        } else if (depth == 0 and std.ascii.isWhitespace(ch)) {
            break;
        }
    }
    if (depth != 0) return error.UnsupportedValue;
    return raw[start..pos.*];
}

fn parseZeroPx(token: []const u8) bool {
    return std.mem.eql(u8, token, "0") or std.ascii.eqlIgnoreCase(token, "0px");
}

fn parseSpreadPx(token: []const u8) Error!u32 {
    if (parseZeroPx(token)) return 0;
    if (font.parse(token)) |len| {
        if (len.unit != .px) return error.UnsupportedValue;
        const mag = len.magnitude;
        if (mag < 0 or mag > 16 or @floor(mag) != mag) return error.UnsupportedValue;
        return @intFromFloat(mag);
    }
    if (token.len > 6 and std.ascii.startsWithIgnoreCase(token, "calc(") and token[token.len - 1] == ')') {
        const inner = std.mem.trim(u8, token[5 .. token.len - 1], " \t\r\n\x0c");
        if (std.mem.indexOfScalar(u8, inner, '+')) |plus| {
            const left = std.mem.trim(u8, inner[0..plus], " \t\r\n\x0c");
            const right = std.mem.trim(u8, inner[plus + 1 ..], " \t\r\n\x0c");
            if (std.mem.indexOfAny(u8, right, "+-*/") != null) return error.UnsupportedValue;
            const a = try parseSpreadPx(left);
            const b = try parseSpreadPx(right);
            if (a + b > 16) return error.UnsupportedValue;
            return a + b;
        }
    }
    return error.UnsupportedValue;
}

pub fn compactSingleRing(raw: []const u8) Error!?RingShadow {
    if (std.mem.indexOfScalar(u8, raw, ',') == null or
        std.mem.indexOfAny(u8, raw, "\\\"'") != null or
        std.mem.indexOf(u8, raw, "/*") != null) return error.UnsupportedValue;
    var begin: usize = 0;
    var depth: usize = 0;
    var count: u8 = 0;
    var winner: ?RingShadow = null;
    for (0..raw.len + 1) |i| {
        if (i == raw.len or (raw[i] == ',' and depth == 0)) {
            if (depth != 0 or count == 8) return error.UnsupportedValue;
            count += 1;
            const layer = std.mem.trim(u8, raw[begin..i], " \t\r\n\x0c");
            begin = i + 1;
            var pos: usize = 0;
            const first = (try nextToken(layer, &pos)) orelse return error.UnsupportedValue;
            const is_inset = std.ascii.eqlIgnoreCase(first, "inset");
            const x_tok = if (is_inset) (try nextToken(layer, &pos)) orelse return error.UnsupportedValue else first;
            const y_tok = (try nextToken(layer, &pos)) orelse return error.UnsupportedValue;
            if (!parseZeroPx(x_tok) or !parseZeroPx(y_tok)) return error.UnsupportedValue;
            const t3 = (try nextToken(layer, &pos)) orelse return error.UnsupportedValue;
            const t4 = try nextToken(layer, &pos);
            if (t4 == null) {
                if (is_inset or !isExplicitZeroAlpha(t3)) return error.UnsupportedValue;
                continue;
            }
            if (!parseZeroPx(t3)) return error.UnsupportedValue;
            const t5 = (try nextToken(layer, &pos)) orelse return error.UnsupportedValue;
            if ((try nextToken(layer, &pos)) != null) return error.UnsupportedValue;
            const spread = try parseSpreadPx(t4.?);
            if (spread == 0) return error.UnsupportedValue;
            if (containsCurrentColor(t5) or std.ascii.startsWithIgnoreCase(t5, "light-dark("))
                return error.UnsupportedValue;
            if (isExplicitZeroAlpha(t5)) continue;
            const rgba = ColorCSSOM.paintSolidBackground(t5, .{}) orelse return error.UnsupportedValue;
            if (rgba[3] == 0 or winner != null) return error.UnsupportedValue;
            winner = .{ .inset = is_inset, .spread_px = spread, .color = rgba };
            continue;
        }
        switch (raw[i]) {
            '(' => {
                depth += 1;
                if (depth > 8) return error.UnsupportedValue;
            },
            ')' => {
                if (depth == 0) return error.UnsupportedValue;
                depth -= 1;
            },
            else => {},
        }
    }
    if (count < 2) return error.UnsupportedValue;
    return winner;
}

test "compactSingleRing extracts Tailwind exterior ring-1 with calc spread and oklab color-mix" {
    const raw = "0 0 #0000, 0 0 #0000, 0 0 #0000, 0 0 0 calc(1px + 0px) color-mix(in oklab, #030712 10%, transparent), 0 0 #0000";
    const ring = (try compactSingleRing(raw)).?;
    try std.testing.expect(!ring.inset);
    try std.testing.expectEqual(@as(u32, 1), ring.spread_px);
    try std.testing.expect(ring.color[3] > 0);
}

test "compactSingleRing extracts inset ring and refuses multiple active rings or blur" {
    const inset_raw = "0 0 #0000, inset 0 0 0 1px rgba(255, 255, 255, 0.1), 0 0 #0000";
    const ring = (try compactSingleRing(inset_raw)).?;
    try std.testing.expect(ring.inset);
    try std.testing.expectEqual(@as(u32, 1), ring.spread_px);

    const two_rings = "inset 0 0 0 1px #ffffff1a, 0 0 0 1px #0307121a";
    try std.testing.expectError(error.UnsupportedValue, compactSingleRing(two_rings));

    const blurred = "0 0 #0000, 0 0 4px 1px #0307121a";
    try std.testing.expectError(error.UnsupportedValue, compactSingleRing(blurred));

    const current = "0 0 #0000, 0 0 0 1px currentcolor";
    try std.testing.expectError(error.UnsupportedValue, compactSingleRing(current));
}
