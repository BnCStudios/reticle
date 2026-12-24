//! What goes to the Windows clipboard, and whether it got there.
const std = @import("std");

/// Ends lines as Windows does. Those that end so already stay.
fn withWindowsLines(allocator: std.mem.Allocator, text: []const u8) std.mem.Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (text, 0..) |c, i| {
        if (c == '\n' and (i == 0 or text[i - 1] != '\r')) try out.append(allocator, '\r');
        try out.append(allocator, c);
    }
    return out.toOwnedSlice(allocator);
}

/// Puts `text` on a clipboard, which has `open`, `close` and `replace`. Unless it says that it took
/// the text, the text is not there.
pub fn write(clipboard: anytype, allocator: std.mem.Allocator, text: []const u8) error{ OutOfMemory, ClipboardUnavailable }!void {
    const lines = try withWindowsLines(allocator, text);
    defer allocator.free(lines);
    const units = std.unicode.utf8ToUtf16LeAllocZ(allocator, lines) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf8 => return error.ClipboardUnavailable,
    };
    defer allocator.free(units);
    if (!clipboard.open()) return error.ClipboardUnavailable;
    defer clipboard.close();
    if (!clipboard.replace(units)) return error.ClipboardUnavailable;
}
