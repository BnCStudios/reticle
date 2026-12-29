//! What is wrong with code that is none, in the words that Chrome has for it.

const std = @import("std");

pub const Problem = struct {
    /// Of a name in the code no more than this is shown.
    const longest_name = 128;

    buf: [longest_name + 64]u8 = undefined,
    len: u8 = 0,

    /// `format` has one place for `name`, which is text of the page.
    pub fn say(self: *Problem, comptime format: []const u8, name: []const u8) void {
        var len = @min(name.len, longest_name);
        // Never within a character.
        while (len > 0 and len < name.len and name[len] & 0xc0 == 0x80) len -= 1;
        const text_of = std.fmt.bufPrint(&self.buf, format, .{name[0..len]}) catch unreachable;
        self.len = @intCast(text_of.len);
    }

    pub fn text(self: *const Problem) []const u8 {
        return if (self.len == 0) "Invalid or unexpected token" else self.buf[0..self.len];
    }
};

comptime {
    std.debug.assert(Problem.longest_name + 64 <= std.math.maxInt(u8));
}
