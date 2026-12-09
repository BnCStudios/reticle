//! Bounded generated-content grammar. Nonempty CSS strings are recognized but
//! downstream must refuse to paint them until they can be represented exactly.
const std = @import("std");

pub const Value = enum { suppressed, empty, unrepresented };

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
