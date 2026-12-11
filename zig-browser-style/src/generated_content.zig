const std = @import("std");

pub const Value = enum { suppressed, empty, unrepresented };

pub const AsciiLiteral = struct {
    bytes: [16]u8 = @splat(0),
    len: u8 = 0,

    pub fn slice(self: *const AsciiLiteral) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub fn parse(raw: []const u8) ?Value {
    if (std.ascii.eqlIgnoreCase(raw, "none") or std.ascii.eqlIgnoreCase(raw, "normal")) return .suppressed;
    if (raw.len < 2 or (raw[0] != 0x27 and raw[0] != '"')) return null;
    var i: usize = 1;
    while (i < raw.len) : (i += 1) {
        switch (raw[i]) {
            '\\' => {
                i += 1;
                if (i == raw.len) return null;
                if (raw[i] == '\r' and i + 1 < raw.len and raw[i + 1] == '\n') i += 1;
            },
            '\r', '\n', '\x0c' => return null,
            else => |byte| {
                if (byte == raw[0]) {
                    if (i + 1 != raw.len) return null;
                    return if (i == 1) .empty else .unrepresented;
                }
            },
        }
    }
    return null;
}

pub fn parseAsciiLiteral(raw: []const u8) ?AsciiLiteral {
    if (raw.len < 2 or (raw[0] != 0x27 and raw[0] != '"')) return null;
    var out: AsciiLiteral = .{};
    var i: usize = 1;
    while (i < raw.len) : (i += 1) {
        const ch = raw[i];
        if (ch == '\\') {
            i += 1;
            if (i == raw.len) return null;
            const escaped = raw[i];
            if (std.ascii.isHex(escaped) or escaped < 0x20 or escaped > 0x7e) return null;
            if (out.len == out.bytes.len) return null;
            out.bytes[out.len] = escaped;
            out.len += 1;
            continue;
        }
        if (ch == raw[0]) {
            if (i + 1 != raw.len or out.len == 0) return null;
            return out;
        }
        if (ch < 0x20 or ch > 0x7e) return null;
        if (out.len == out.bytes.len) return null;
        out.bytes[out.len] = ch;
        out.len += 1;
    }
    return null;
}

test "recognizes suppression, empty CSS string, and unsupported standalone content" {
    try std.testing.expectEqual(Value.suppressed, parse("NORMAL").?);
    try std.testing.expectEqual(Value.suppressed, parse("none").?);
    try std.testing.expectEqual(Value.empty, parse("''").?);
    try std.testing.expectEqual(Value.empty, parse("\"\"").?);
    try std.testing.expectEqual(Value.unrepresented, parse("'nonempty'").?);
    try std.testing.expectEqual(Value.unrepresented, parse("'it\\'s'").?);
    try std.testing.expectEqual(null, parse("'bad"));
    try std.testing.expectEqual(null, parse("'bad\n'"));
    try std.testing.expectEqual(null, parse("'a' 'b'"));
    try std.testing.expectEqual(null, parse("attr(data-label)"));
}

test "parseAsciiLiteral decodes bounded printable ASCII generated strings and refuses hex, empty, or overlong strings" {
    const tick = parseAsciiLiteral("\"`\"").?;
    try std.testing.expectEqualStrings("`", tick.slice());
    const quote = parseAsciiLiteral("'it\\'s'").?;
    try std.testing.expectEqualStrings("it's", quote.slice());
    try std.testing.expectEqual(@as(?AsciiLiteral, null), parseAsciiLiteral("\"\""));
    try std.testing.expectEqual(@as(?AsciiLiteral, null), parseAsciiLiteral("\"\\60\""));
    try std.testing.expectEqual(@as(?AsciiLiteral, null), parseAsciiLiteral("\"0123456789abcdefg\""));
    try std.testing.expectEqual(@as(?AsciiLiteral, null), parseAsciiLiteral("none"));
}
