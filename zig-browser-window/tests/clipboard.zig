//! The Windows clipboard, with one that only keeps units in its place.
const std = @import("std");
const clipboard_text = @import("clipboard_text");

const testing = std.testing;

const Shelf = struct {
    units: [32]u16 = undefined,
    len: usize = 0,
    opens: bool = true,
    takes: bool = true,
    is_open: bool = false,

    pub fn open(self: *Shelf) bool {
        self.is_open = self.opens;
        return self.opens;
    }

    pub fn close(self: *Shelf) void {
        self.is_open = false;
    }

    pub fn replace(self: *Shelf, units: [:0]const u16) bool {
        if (!self.is_open or !self.takes) return false;
        @memcpy(self.units[0..units.len], units);
        self.len = units.len;
        return true;
    }

    fn expect(self: *const Shelf, text: []const u8) !void {
        const held = try std.unicode.utf16LeToUtf8Alloc(testing.allocator, self.units[0..self.len]);
        defer testing.allocator.free(held);
        try testing.expectEqualStrings(text, held);
        try testing.expect(!self.is_open);
    }
};

test "a text that the clipboard did not take is not reported as copied" {
    var shelf: Shelf = .{};
    try clipboard_text.write(&shelf, testing.allocator, "kept");
    shelf.opens = false;
    try testing.expectError(error.ClipboardUnavailable, clipboard_text.write(&shelf, testing.allocator, "lost"));
    shelf.opens = true;
    shelf.takes = false;
    try testing.expectError(error.ClipboardUnavailable, clipboard_text.write(&shelf, testing.allocator, "lost"));
    shelf.takes = true;
    try testing.expectError(error.ClipboardUnavailable, clipboard_text.write(&shelf, testing.allocator, "\xff"));
    try shelf.expect("kept");
}

test "lines on the clipboard end as in Windows, once" {
    var shelf: Shelf = .{};
    for ([_][2][]const u8{
        .{ "a\nb", "a\r\nb" },
        .{ "a\r\nb\n\n", "a\r\nb\r\n\r\n" },
        .{ "\n\u{1f600}\r", "\r\n\u{1f600}\r" },
        .{ "", "" },
    }) |case| {
        try clipboard_text.write(&shelf, testing.allocator, case[0]);
        try shelf.expect(case[1]);
    }
}
