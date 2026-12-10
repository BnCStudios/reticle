//! CSS Containment's independent specified feature bits.
const std = @import("std");
pub const Error = error{UnsupportedValue};
pub const Value = packed struct(u5) {
    size: bool = false,
    inline_size: bool = false,
    layout: bool = false,
    style: bool = false,
    paint: bool = false,

    pub fn active(self: Value) bool {
        return @as(u5, @bitCast(self)) != 0;
    }

    pub fn content(self: Value) bool {
        return self.layout and self.style and self.paint and !self.size and !self.inline_size;
    }

    pub fn parse(raw: []const u8) Error!Value {
        const input = std.mem.trim(u8, raw, " \t\r\n\x0c");
        const eq = std.ascii.eqlIgnoreCase;
        if (eq(input, "none")) return .{};
        if (eq(input, "content")) return .{ .layout = true, .style = true, .paint = true };
        if (eq(input, "strict")) return .{ .size = true, .layout = true, .style = true, .paint = true };
        var result: Value = .{};
        var tokens = std.mem.tokenizeAny(u8, input, " \t\r\n\x0c");
        while (tokens.next()) |token| {
            const bit: Value = if (eq(token, "size")) .{ .size = true } else if (eq(token, "inline-size")) .{ .inline_size = true } else
                if (eq(token, "layout")) .{ .layout = true } else if (eq(token, "style")) .{ .style = true } else
                if (eq(token, "paint")) .{ .paint = true } else return error.UnsupportedValue;
            const mask: u5 = @bitCast(bit);
            const seen: u5 = @bitCast(result);
            if (seen & mask != 0) return error.UnsupportedValue;
            result = @bitCast(seen | mask);
        }
        if (!result.active() or (result.size and result.inline_size)) return error.UnsupportedValue;
        return result;
    }
};

test "content is its three independent bits and not size containment" {
    const v = try Value.parse("paint style layout");
    try std.testing.expect(v.content());
    try std.testing.expectEqual(v, try Value.parse("content"));
    try std.testing.expect(!(try Value.parse("strict")).content());
    try std.testing.expect(!(try Value.parse("none")).active());
    for ([_][]const u8{ "none paint", "size inline-size", "paint paint", "block", "" }) |bad|
        try std.testing.expectError(error.UnsupportedValue, Value.parse(bad));
}
