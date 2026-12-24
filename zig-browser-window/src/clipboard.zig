//! The Windows clipboard, as text.
const std = @import("std");
const win32 = @import("win32");
const clipboard_text = @import("clipboard_text.zig");

const HWND = win32.HWND;
const Handle = win32.Handle;

extern "user32" fn OpenClipboard(?HWND) callconv(.winapi) c_int;
extern "user32" fn CloseClipboard() callconv(.winapi) c_int;
extern "user32" fn EmptyClipboard() callconv(.winapi) c_int;
extern "user32" fn GetClipboardData(u32) callconv(.winapi) ?Handle;
extern "user32" fn SetClipboardData(u32, ?Handle) callconv(.winapi) ?Handle;
extern "kernel32" fn GlobalAlloc(u32, usize) callconv(.winapi) ?Handle;
extern "kernel32" fn GlobalFree(Handle) callconv(.winapi) ?Handle;
extern "kernel32" fn GlobalLock(Handle) callconv(.winapi) ?[*]align(1) u16;
extern "kernel32" fn GlobalUnlock(Handle) callconv(.winapi) c_int;
extern "kernel32" fn GlobalSize(Handle) callconv(.winapi) usize;
extern "kernel32" fn Sleep(u32) callconv(.winapi) void;

const unicode_text = 13;
const movable = 0x0002;
/// More than anybody types into a page.
const max_units = 1 << 20;

/// Another program may have it open for a moment.
fn openFor(window: HWND) bool {
    for (0..10) |_| {
        if (OpenClipboard(window) != 0) return true;
        Sleep(5);
    }
    return false;
}

/// Null when it has no text, too much of it, or another program does not let go of it.
pub fn read(window: HWND, allocator: std.mem.Allocator) std.mem.Allocator.Error!?[]u8 {
    if (!openFor(window)) return null;
    defer _ = CloseClipboard();
    const data = GetClipboardData(unicode_text) orelse return null;
    const room = GlobalSize(data) / 2;
    const units = GlobalLock(data) orelse return null;
    defer _ = GlobalUnlock(data);
    const len = for (0..@min(room, max_units + 1)) |i| {
        if (units[i] == 0) break i;
    } else room;
    if (len > max_units) return null;
    const copy = try allocator.alloc(u16, len);
    defer allocator.free(copy);
    for (copy, units[0..len]) |*to, from| to.* = from;
    return try std.fmt.allocPrint(allocator, "{f}", .{std.unicode.fmtUtf16Le(copy)});
}

const System = struct {
    window: HWND,

    pub fn open(self: System) bool {
        return openFor(self.window);
    }

    pub fn close(_: System) void {
        _ = CloseClipboard();
    }

    pub fn replace(_: System, units: [:0]const u16) bool {
        const memory = GlobalAlloc(movable, (units.len + 1) * 2) orelse return false;
        const to = GlobalLock(memory) orelse {
            _ = GlobalFree(memory);
            return false;
        };
        for (units[0 .. units.len + 1], 0..) |unit, i| to[i] = unit;
        _ = GlobalUnlock(memory);
        // Windows owns the memory once it has taken it.
        if (EmptyClipboard() != 0 and SetClipboardData(unicode_text, memory) != null) return true;
        _ = GlobalFree(memory);
        return false;
    }
};

/// Leaves the clipboard as it is when another program does not let go of it.
pub fn write(window: HWND, allocator: std.mem.Allocator, text: []const u8) !void {
    try clipboard_text.write(System{ .window = window }, allocator, text);
}
