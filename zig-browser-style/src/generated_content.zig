//! Bounded generated-content grammar. Nonempty CSS strings are recognized but
//! downstream must refuse to paint them until they can be represented exactly.
const std = @import("std");

pub const Value = union(enum(u8)) {
    suppressed,
    empty,
    unrepresented,
    /// One unescaped, non-whitespace ASCII graphic. Broader literal CSS
    /// grammar remains unrepresented until its own layout/paint proof.
    ascii_graphic: u8,

    pub fn graphic(value: Value) ?u8 {
        return switch (value) {
            .ascii_graphic => |c| c,
            else => null,
        };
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
                    if (i == 1) return .empty;
                    if (i == 2 and raw[1] >= '!' and raw[1] <= '~') return .{ .ascii_graphic = raw[1] };
                    return .unrepresented;
                }
            },
        }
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

test "single CSS graphic retains typed bytes without claiming escape or multi-run support" {
    for ([_][]const u8{ "'`'", "\"[\"", "'X'" }, [_]u8{ '`', '[', 'X' }) |raw, expected|
        try std.testing.expectEqual(expected, parse(raw).?.graphic().?);
    for ([_][]const u8{ "' '", "'ab'", "'é'", "'\\60'", "''", "normal" }) |raw|
        try std.testing.expectEqual(@as(?u8, null), parse(raw).?.graphic());
    try std.testing.expectEqual(@as(?Value, null), parse("'a' 'b'"));
}
