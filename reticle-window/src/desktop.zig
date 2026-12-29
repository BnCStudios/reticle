//! Win32 calls for the window program, its input process and its proof, on top
//! of the declarations and screen capture in `win32.zig`.
const std = @import("std");
pub const win32 = @import("win32");
pub const clipboard = @import("clipboard.zig");

pub const HWND = win32.HWND;
const Message = extern struct { window: ?HWND, id: u32, wide: usize, long: isize, time: u32, at: win32.Point, private: u32 };
const LastInput = extern struct { size: u32 = @sizeOf(LastInput), tick: u32 = 0 };

extern "user32" fn PeekMessageW(*Message, ?HWND, u32, u32, u32) callconv(.winapi) c_int;
extern "user32" fn GetDoubleClickTime() callconv(.winapi) u32;
extern "user32" fn GetKeyState(c_int) callconv(.winapi) i16;
extern "user32" fn GetMessagePos() callconv(.winapi) u32;
extern "user32" fn GetWindowRect(HWND, *win32.Rect) callconv(.winapi) c_int;
extern "user32" fn GetClientRect(HWND, *win32.Rect) callconv(.winapi) c_int;
extern "user32" fn SetWindowPos(HWND, ?HWND, c_int, c_int, c_int, c_int, u32) callconv(.winapi) c_int;
extern "user32" fn ShowWindow(HWND, c_int) callconv(.winapi) c_int;
extern "user32" fn IsIconic(HWND) callconv(.winapi) c_int;
extern "user32" fn IsWindowVisible(HWND) callconv(.winapi) c_int;
extern "user32" fn SendMessageTimeoutW(HWND, u32, usize, isize, u32, u32, ?*usize) callconv(.winapi) isize;
extern "user32" fn GetLastInputInfo(*LastInput) callconv(.winapi) c_int;
extern "user32" fn SendInput(u32, [*]const win32.Input, c_int) callconv(.winapi) u32;
extern "dwmapi" fn DwmSetWindowAttribute(HWND, u32, *const anyopaque, u32) callconv(.winapi) i32;

const ZoneInfo = extern struct {
    /// Minutes from local time to UTC.
    bias: i32,
    standard_name: [32]u16,
    standard_date: [8]u16,
    standard_bias: i32,
    daylight_name: [32]u16,
    daylight_date: [8]u16,
    daylight_bias: i32,
};
extern "kernel32" fn GetTimeZoneInformation(*ZoneInfo) callconv(.winapi) u32;

const wm_char = 0x0102;
const wm_dpi_changed = 0x02e0;

/// Room for the name of a time zone.
pub const max_zone_name = 32 * 3;

/// The time zone of the system as it is now. Its rules are left out, so in the
/// other half of the year local times can be an hour off.
pub fn localZone(name_buffer: *[max_zone_name]u8) !struct { offset_minutes: i16, name: []const u8 } {
    var info: ZoneInfo = undefined;
    const kind = GetTimeZoneInformation(&info);
    if (kind > 2) return error.UnknownTimeZone;
    const is_daylight = kind == 2;
    const bias = info.bias + if (is_daylight) info.daylight_bias else info.standard_bias;
    const wide = std.mem.sliceTo(if (is_daylight) &info.daylight_name else &info.standard_name, 0);
    return .{
        .offset_minutes = std.math.cast(i16, -bias) orelse return error.UnknownTimeZone,
        .name = name_buffer[0..try std.unicode.utf16LeToUtf8(name_buffer, wide)],
    };
}

/// The UTF-16 unit that the key press being handled typed, or 0. Windows has
/// already queued it, ahead of any later input.
pub fn typedUnit(window: HWND) u16 {
    var message: Message = undefined;
    if (PeekMessageW(&message, window, wm_char, wm_char, 0) == 0) return 0;
    return @truncate(message.wide);
}

/// The modifier keys that were down for the message being handled, in the bits
/// that Burin uses for keys.
pub fn heldModifiers() u8 {
    var bits: u8 = 0;
    for ([_]struct { c_int, u8 }{ .{ win32.vk.shift, 1 }, .{ win32.vk.control, 2 }, .{ win32.vk.alt, 4 }, .{ 0x5b, 8 }, .{ 0x5c, 8 } }) |key|
        if (GetKeyState(key[0]) < 0) {
            bits |= key[1];
        };
    return bits;
}

/// How soon and how close a click must follow another one to count with it.
pub fn clickReach() struct { within_ms: u32, x: i32, y: i32 } {
    return .{ .within_ms = GetDoubleClickTime(), .x = @divTrunc(win32.GetSystemMetrics(36), 2), .y = @divTrunc(win32.GetSystemMetrics(37), 2) };
}

/// Where the pointer was for the message being handled, in screen pixels.
pub const messagePosition = GetMessagePos;

/// Windows 11 rounds the corners of a titled window, which would cut into the
/// page. Older versions ignore this.
pub fn squareCorners(window: HWND) void {
    const do_not_round: u32 = 1;
    _ = DwmSetWindowAttribute(window, 33, &do_not_round, @sizeOf(u32));
}

/// Resizes the window so that its client area has exactly this many pixels.
pub fn setClientSize(window: HWND, width: u32, height: u32) !void {
    var outer: win32.Rect = undefined;
    var client: win32.Rect = undefined;
    if (GetWindowRect(window, &outer) == 0 or GetClientRect(window, &client) == 0) return error.WindowGone;
    const wide = outer.right - outer.left - client.right + @as(i32, @intCast(width));
    const high = outer.bottom - outer.top - client.bottom + @as(i32, @intCast(height));
    // NOMOVE | NOZORDER | NOACTIVATE
    if (SetWindowPos(window, null, 0, 0, wide, high, 0x0002 | 0x0004 | 0x0010) == 0) return error.WindowGone;
}

/// Reads the desktop area under the page, which starts at the corner of the
/// client area and fills it up to `max` pixels each way.
pub fn capturePage(window: HWND, width: u32, height: u32, max: u32, out: []win32.Pixel) !void {
    if (IsWindowVisible(window) == 0) return error.WindowGone;
    var client: win32.Rect = undefined;
    if (GetClientRect(window, &client) == 0) return error.WindowGone;
    if (@min(client.right, max) != width or @min(client.bottom, max) != height) return error.CaptureSize;
    const at = try win32.clientOrigin(window);
    return win32.captureScreen(at, width, height, out);
}

pub fn minimize(window: HWND) void {
    _ = ShowWindow(window, 6);
}

pub fn restore(window: HWND) void {
    _ = ShowWindow(window, 9);
}

/// A minimized window can stay the foreground window, but nobody can see what
/// they would be typing into.
pub fn inForeground(window: HWND) bool {
    return win32.GetForegroundWindow() == window and IsIconic(window) == 0;
}

/// Time since anybody last touched this desktop's mouse or keyboard.
pub fn idleMs() u32 {
    var last: LastInput = .{};
    if (GetLastInputInfo(&last) == 0) return 0;
    return win32.GetTickCount() -% last.tick;
}

/// Types one UTF-16 unit without a key of its own, the way Windows accepts
/// characters that the keyboard layout lacks.
pub fn typeUnit(unit: u16) !void {
    const events = [_]win32.Input{ unitEvent(unit, 0), unitEvent(unit, 2) };
    if (SendInput(events.len, &events, @sizeOf(win32.Input)) != events.len) return error.InputBlocked;
}

fn unitEvent(unit: u16, up: u32) win32.Input {
    return .{ .kind = 1, .data = .{ .key = .{ .vk = 0, .scan = unit, .flags = 4 | up } } };
}

/// Posts a character with no key press behind it. This is not OS input.
pub fn postCharacter(window: HWND, unit: u16) !void {
    if (win32.PostMessageW(window, wm_char, unit, 0) == 0) return error.WindowGone;
}

/// Sends the message a window gets when it reaches a monitor of another scale,
/// suggesting the size it already has. The monitor itself keeps its scale.
pub fn sendDpi(window: HWND, dpi: u16) !void {
    var outer: win32.Rect = undefined;
    if (GetWindowRect(window, &outer) == 0) return error.WindowGone;
    // Windows copies the rectangle across processes, which it refuses to do for
    // a posted message. ABORTIFHUNG, with a deadline.
    if (SendMessageTimeoutW(window, wm_dpi_changed, @as(usize, dpi) << 16 | dpi, @bitCast(@intFromPtr(&outer)), 2, 5000, null) == 0) return error.WindowNotResponding;
}
