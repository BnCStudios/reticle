//! Text as the matcher and the pattern parser see it. Positions count UTF-16 units.

const std = @import("std");
const string = @import("../value/string.zig");

pub const Char = struct {
    code: u21,
    /// The position after it, or before it when it was read backwards.
    pos: usize,
};

/// Text whose units are `Unit`, which is `u8` for ASCII. With `pairs` both halves of
/// a pair are read as one character.
pub fn Reader(comptime Unit: type, comptime pairs: bool) type {
    return struct {
        units: []const Unit,

        const Self = @This();

        pub fn len(self: Self) usize {
            return self.units.len;
        }

        /// The character at `pos`, which is before the end.
        pub inline fn next(self: Self, pos: usize) Char {
            const first = self.units[pos];
            if (pairs and string.isHigh(first) and pos + 1 < self.units.len) {
                const second = self.units[pos + 1];
                if (string.isLow(second)) return .{ .code = string.joined(first, second), .pos = pos + 2 };
            }
            return .{ .code = first, .pos = pos + 1 };
        }

        /// The character that ends at `pos` and does not start before `from`, which is before `pos`.
        pub inline fn prev(self: Self, pos: usize, from: usize) Char {
            const last = self.units[pos - 1];
            if (pairs and string.isLow(last) and pos - from >= 2) {
                const first = self.units[pos - 2];
                if (string.isHigh(first)) return .{ .code = string.joined(first, last), .pos = pos - 2 };
            }
            return .{ .code = last, .pos = pos - 1 };
        }

        /// The first position from `pos` on where a character is not ASCII or is in `ascii`.
        pub fn skipTo(self: Self, pos: usize, ascii: AsciiSet) usize {
            for (self.units[pos..], pos..) |unit, i| {
                if (unit >= 0x80 or ascii.has(@intCast(unit))) return i;
            }
            return self.units.len;
        }
    };
}

pub const AsciiSet = struct {
    bits: [2]u64 = .{ 0, 0 },

    pub inline fn has(self: AsciiSet, c: u7) bool {
        return self.bits[c >> 6] & (@as(u64, 1) << @truncate(c)) != 0;
    }

    pub fn add(self: *AsciiSet, c: u7) void {
        self.bits[c >> 6] |= @as(u64, 1) << @truncate(c);
    }
};

test "characters are read alike in both directions" {
    const units = [_]u16{ 'a', 0xDE00, 0xD83D, 0xDE00, 0x20AC, 0xD83D };
    const text: Reader(u16, true) = .{ .units = &units };
    var pos: usize = 0;
    for ([_]u21{ 'a', 0xDE00, 0x1F600, 0x20AC, 0xD83D }) |code| {
        const char = text.next(pos);
        try std.testing.expectEqual(code, char.code);
        try std.testing.expectEqual(Char{ .code = code, .pos = pos }, text.prev(char.pos, 0));
        pos = char.pos;
    }
    try std.testing.expectEqual(units.len, pos);
    // What is before the bound does not count.
    try std.testing.expectEqual(Char{ .code = 0xDE00, .pos = 3 }, text.prev(4, 3));
    const halves: Reader(u16, false) = .{ .units = &units };
    try std.testing.expectEqual(Char{ .code = 0xD83D, .pos = 3 }, halves.next(2));
}
