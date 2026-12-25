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

/// Keeps a text as the memory that Windows would give back.
const Large = struct {
    memory: std.ArrayList(u16) = .empty,

    pub fn open(_: *Large) bool {
        return true;
    }

    pub fn close(_: *Large) void {}

    pub fn replace(self: *Large, units: [:0]const u16) bool {
        self.memory.clearRetainingCapacity();
        self.memory.appendSlice(testing.allocator, units[0 .. units.len + 1]) catch return false;
        return true;
    }
};

test "a text that Windows would cut off at a zero is refused" {
    var shelf: Shelf = .{};
    try clipboard_text.write(&shelf, testing.allocator, "kept");
    for ([_][]const u8{ "a\x00b", "\x00", "a\x00" }) |text| {
        try testing.expectError(error.ClipboardUnavailable, clipboard_text.write(&shelf, testing.allocator, text));
        try shelf.expect("kept");
    }
}

test "every text that is written can be read back, and one that is too long is refused" {
    const max = clipboard_text.max_units;
    var large: Large = .{};
    defer large.memory.deinit(testing.allocator);
    const text = try testing.allocator.alloc(u8, max + 1);
    defer testing.allocator.free(text);
    @memset(text, 'a');

    try clipboard_text.write(&large, testing.allocator, text[0..max]);
    try testing.expectEqual(max, clipboard_text.textLength(large.memory.items));
    try testing.expectError(error.ClipboardUnavailable, clipboard_text.write(&large, testing.allocator, text));

    // The line end is two units there.
    text[0] = '\n';
    try testing.expectError(error.ClipboardUnavailable, clipboard_text.write(&large, testing.allocator, text[0..max]));
    try clipboard_text.write(&large, testing.allocator, text[0 .. max - 1]);
    try testing.expectEqual(max, clipboard_text.textLength(large.memory.items));
}

test "the length of a text from another program" {
    const max = clipboard_text.max_units;
    const memory = try testing.allocator.alloc(u16, max + 2);
    defer testing.allocator.free(memory);
    @memset(memory, 'a');
    try testing.expectEqual(null, clipboard_text.textLength(memory));
    try testing.expectEqual(null, clipboard_text.textLength(memory[0 .. max + 1]));
    try testing.expectEqual(max, clipboard_text.textLength(memory[0..max]));
    memory[max + 1] = 0;
    try testing.expectEqual(null, clipboard_text.textLength(memory));
    memory[max] = 0;
    try testing.expectEqual(max, clipboard_text.textLength(memory));
    memory[2] = 0;
    try testing.expectEqual(2, clipboard_text.textLength(memory));
    try testing.expectEqual(0, clipboard_text.textLength(memory[0..0]));
}
