//! Unicode 17: which characters have a property. The data is in `unicode/`.

const std = @import("std");
const identifiers = @import("unicode/identifiers.zig");

fn inRanges(ranges: []const [2]u21, cp: u21) bool {
    var low: usize = 0;
    var high = ranges.len;
    while (low < high) {
        const middle = (low + high) / 2;
        if (cp > ranges[middle][1]) low = middle + 1 else high = middle;
    }
    return low < ranges.len and cp >= ranges[low][0];
}

pub fn isIdStart(cp: u21) bool {
    if (cp < 0x80) return std.ascii.isAlphabetic(@intCast(cp)) or cp == '$' or cp == '_';
    return inRanges(&identifiers.start, cp);
}

pub fn isIdContinue(cp: u21) bool {
    if (cp < 0x80) return std.ascii.isAlphanumeric(@intCast(cp)) or cp == '$' or cp == '_';
    return inRanges(&identifiers.start, cp) or inRanges(&identifiers.only_continue, cp) or cp == 0x200C or cp == 0x200D;
}

/// Reads a set as `unicode/properties.zig` writes it: `gap` or `gap+more`, in hexadecimal.
pub const RangeReader = struct {
    text: []const u8,
    pos: usize = 0,
    code: u32 = 0,

    pub fn next(self: *RangeReader) ?[2]u21 {
        if (self.pos >= self.text.len) return null;
        const first = self.code + self.number();
        const last = if (self.text.len > self.pos and self.text[self.pos] == '+') last: {
            self.pos += 1;
            break :last first + self.number();
        } else first;
        // Between two ranges is a space or the end of a line.
        self.pos += 1;
        self.code = last + 1;
        return .{ @intCast(first), @intCast(last) };
    }

    fn number(self: *RangeReader) u32 {
        var n: u32 = 0;
        while (self.pos < self.text.len) : (self.pos += 1) {
            const c = self.text[self.pos];
            n = switch (c) {
                '0'...'9' => n * 16 + (c - '0'),
                'a'...'f' => n * 16 + (c - 'a' + 10),
                else => return n,
            };
        }
        return n;
    }
};

test "identifiers" {
    try std.testing.expect(isIdStart('$') and isIdStart(0xE9) and isIdStart(0x20BB7) and !isIdStart('1') and !isIdStart(0x200D));
    try std.testing.expect(isIdContinue('1') and isIdContinue(0x200D) and isIdContinue(0x300) and !isIdContinue(0x2E2F));
    try std.testing.expect(!isIdStart(0x1F600) and !isIdContinue(0x10FFFF));
}

test "sets are read as ranges in order" {
    var ranges: RangeReader = .{ .text = "41+19 6+19\n2f" };
    try std.testing.expectEqual([2]u21{ 'A', 'Z' }, ranges.next().?);
    try std.testing.expectEqual([2]u21{ 'a', 'z' }, ranges.next().?);
    try std.testing.expectEqual([2]u21{ 0xAA, 0xAA }, ranges.next().?);
    try std.testing.expectEqual(null, ranges.next());
}
