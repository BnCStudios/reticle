//! What goes to the Windows clipboard, and whether it got there.
const std = @import("std");

/// More than anybody types into a page, in units with the line ends of Windows. What is longer is
/// neither written nor read, so whatever was cut can be pasted.
pub const max_units = 1 << 20;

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

/// The length of the text in `memory`, which ends at its first zero. Null when it is too long.
pub fn textLength(memory: []align(1) const u16) ?usize {
    for (memory[0..@min(memory.len, max_units + 1)], 0..) |unit, i| if (unit == 0) return i;
    return if (memory.len > max_units) null else memory.len;
}

/// Puts `text` on a clipboard, which has `open`, `close` and `replace`. Unless it says that it took
/// the text, the text is not there. Windows would end a text at its first zero, so none goes there.
pub fn write(clipboard: anytype, allocator: std.mem.Allocator, text: []const u8) error{ OutOfMemory, ClipboardUnavailable }!void {
    const lines = try withWindowsLines(allocator, text);
    defer allocator.free(lines);
    const units = std.unicode.utf8ToUtf16LeAllocZ(allocator, lines) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf8 => return error.ClipboardUnavailable,
    };
    defer allocator.free(units);
    if (units.len > max_units or std.mem.indexOfScalar(u16, units, 0) != null) return error.ClipboardUnavailable;
    if (!clipboard.open()) return error.ClipboardUnavailable;
    defer clipboard.close();
    if (!clipboard.replace(units)) return error.ClipboardUnavailable;
}
