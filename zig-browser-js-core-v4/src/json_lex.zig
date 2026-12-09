//! Lexical JSON data grammar (ECMA-404). No JavaScript evaluation or I/O.
const std = @import("std");

pub const Cursor = struct {
    raw: []const u8,
    at: usize = 0,

    pub fn space(self: *Cursor) void {
        while (switch (self.peek() orelse 0) {
            ' ', '\t', '\r', '\n' => true,
            else => false,
        }) self.at += 1;
    }

    pub fn peek(self: Cursor) ?u8 {
        if (self.at == self.raw.len) return null;
        return self.raw[self.at];
    }

    pub fn take(self: *Cursor, want: u8) bool {
        if (self.peek() != want) return false;
        self.at += 1;
        return true;
    }

    pub fn literal(self: *Cursor, want: []const u8) bool {
        if (!std.mem.startsWith(u8, self.raw[self.at..], want)) return false;
        self.at += want.len;
        return true;
    }

    pub fn quoted(self: *Cursor) ?[]const u8 {
        const start = self.at;
        if (!self.take('"')) return null;
        while (self.peek()) |c| {
            self.at += 1;
            if (c == '"') return self.raw[start..self.at];
            if (c < 0x20) return null;
            if (c != '\\') continue;
            const escaped = self.peek() orelse return null;
            self.at += 1;
            switch (escaped) {
                '"', '\\', '/', 'b', 'f', 'n', 'r', 't' => {},
                'u' => {
                    if (self.raw.len - self.at < 4) return null;
                    for (self.raw[self.at..][0..4]) |digit| {
                        if (!std.ascii.isHex(digit)) return null;
                    }
                    self.at += 4;
                },
                else => return null,
            }
        }
        return null;
    }

    fn digits(self: *Cursor) bool {
        const start = self.at;
        while (self.peek()) |c| {
            if (!std.ascii.isDigit(c)) break;
            self.at += 1;
        }
        return self.at != start;
    }

    pub fn number(self: *Cursor) ?[]const u8 {
        const start = self.at;
        _ = self.take('-');
        if (!self.take('0') and !self.digits()) return null;
        if (self.take('.') and !self.digits()) return null;
        if (self.take('e') or self.take('E')) {
            if (!self.take('+')) _ = self.take('-');
            if (!self.digits()) return null;
        }
        return self.raw[start..self.at];
    }
};

test "JSON grammar does not consume non-JSON escapes, digits, and whitespace" {
    var valid: Cursor = .{ .raw = "\"a\\u0000\\/\"" };
    try std.testing.expectEqualStrings(valid.raw, valid.quoted().?);
    var wrong: Cursor = .{ .raw = "\"\\x41\"" };
    try std.testing.expect(wrong.quoted() == null);
    var nums: Cursor = .{ .raw = "05 +1" };
    try std.testing.expectEqualStrings("0", nums.number().?);
    try std.testing.expectEqual(@as(?u8, '5'), nums.peek());
    nums = .{ .raw = "1e+" };
    try std.testing.expect(nums.number() == null);
}
