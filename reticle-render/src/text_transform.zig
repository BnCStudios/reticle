const std = @import("std");

pub const Transform = enum {
    none,
    uppercase,
    lowercase,
    capitalize,
    full_width,

    pub fn parse(value: []const u8) Transform {
        if (std.ascii.eqlIgnoreCase(value, "full-width")) return .full_width;
        inline for (.{ Transform.uppercase, Transform.lowercase, Transform.capitalize }) |kind| {
            if (std.ascii.eqlIgnoreCase(value, @tagName(kind))) return kind;
        }
        return .none;
    }

    /// The layout tree borrows these bytes for both line breaking and glyph runs.
    pub fn apply(self: Transform, arena: std.mem.Allocator, text: []const u8) ![]const u8 {
        if (self == .none or text.len == 0) return text;
        const out = try arena.alloc(u8, text.len * @as(usize, if (self == .full_width) 3 else 1));
        var at: usize = 0;
        var start = true;
        for (text) |ch| {
            if (self == .full_width and ch >= 32 and ch <= 126) {
                const cp: u21 = if (ch == 32) 0x3000 else 0xfee0 + @as(u21, ch);
                at += std.unicode.utf8Encode(cp, out[at..]) catch unreachable;
                continue;
            }
            out[at] = switch (self) {
                .uppercase => std.ascii.toUpper(ch),
                .lowercase => std.ascii.toLower(ch),
                .capitalize => if (start) std.ascii.toUpper(ch) else ch,
                else => ch,
            };
            if (std.ascii.isWhitespace(ch) or ch == '-') start = true else if (std.ascii.isAlphanumeric(ch) or ch >= 128) start = false;
            at += 1;
        }
        return out[0..at];
    }
};

test "none borrows the original bytes without allocation" {
    const source: []const u8 = "As written";
    const shown = try Transform.none.apply(std.testing.failing_allocator, source);
    try std.testing.expect(source.ptr == shown.ptr);
}
