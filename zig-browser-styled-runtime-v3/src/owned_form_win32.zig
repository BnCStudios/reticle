//! Win32 declarations for the opt-in window pilot, its input process and its
//! proof. The capture reads composed desktop pixels, never a window's buffer.
const std = @import("std");

pub const HWND = std.os.windows.HWND;
pub const Handle = *anyopaque;
pub const Pixel = [4]u8;

pub const Point = extern struct { x: i32, y: i32 };
pub const Rect = extern struct { left: i32, top: i32, right: i32, bottom: i32 };

const BitmapInfo = extern struct {
    size: u32 = 40,
    width: i32,
    height: i32,
    planes: u16 = 1,
    bit_count: u16 = 32,
    compression: u32 = 0,
    size_image: u32 = 0,
    x_per_meter: i32 = 0,
    y_per_meter: i32 = 0,
    used: u32 = 0,
    important: u32 = 0,
    colors: [4]u8 = @splat(0),
};

const MouseInput = extern struct { dx: i32 = 0, dy: i32 = 0, data: u32 = 0, flags: u32, time: u32 = 0, extra: usize = input_tag };
const KeyInput = extern struct { vk: u16, scan: u16, flags: u32, time: u32 = 0, extra: usize = input_tag };
pub const Input = extern struct {
    kind: u32,
    data: extern union { mouse: MouseInput, key: KeyInput },
};

/// SendInput carries this value with every event. The window reads it back,
/// so stray desktop input is never reported as injected input.
pub const input_tag: usize = 0x6f77_6631;

pub const vk = struct {
    pub const backspace: u16 = 0x08;
    pub const tab: u16 = 0x09;
    pub const enter: u16 = 0x0d;
    pub const shift: u16 = 0x10;
    pub const control: u16 = 0x11;
    pub const alt: u16 = 0x12;
    pub const left: u16 = 0x25;
    pub const right: u16 = 0x27;
};

pub const wm_close: u32 = 0x0010;

pub extern "user32" fn GetMessageExtraInfo() callconv(.winapi) isize;
pub extern "user32" fn GetMessageTime() callconv(.winapi) i32;
pub extern "kernel32" fn GetTickCount() callconv(.winapi) u32;
pub extern "user32" fn PostMessageW(?HWND, u32, usize, isize) callconv(.winapi) c_int;
pub extern "user32" fn GetForegroundWindow() callconv(.winapi) ?HWND;
pub extern "user32" fn SetForegroundWindow(HWND) callconv(.winapi) c_int;
pub extern "user32" fn GetDpiForWindow(HWND) callconv(.winapi) u32;
pub extern "user32" fn GetSystemMetrics(c_int) callconv(.winapi) c_int;
extern "user32" fn SetProcessDpiAwarenessContext(isize) callconv(.winapi) c_int;
extern "user32" fn IsWindow(HWND) callconv(.winapi) c_int;
extern "user32" fn IsWindowVisible(HWND) callconv(.winapi) c_int;
extern "user32" fn IsIconic(HWND) callconv(.winapi) c_int;
extern "user32" fn GetClientRect(HWND, *Rect) callconv(.winapi) c_int;
extern "user32" fn ClientToScreen(HWND, *Point) callconv(.winapi) c_int;
extern "user32" fn WindowFromPoint(Point) callconv(.winapi) ?HWND;
extern "user32" fn GetCursorPos(*Point) callconv(.winapi) c_int;
extern "user32" fn GetAsyncKeyState(c_int) callconv(.winapi) i16;
extern "user32" fn VkKeyScanW(u16) callconv(.winapi) i16;
extern "user32" fn MapVirtualKeyW(u32, u32) callconv(.winapi) u32;
extern "user32" fn SendInput(u32, [*]const Input, c_int) callconv(.winapi) u32;
extern "user32" fn GetDC(?HWND) callconv(.winapi) ?Handle;
extern "user32" fn ReleaseDC(?HWND, Handle) callconv(.winapi) c_int;
extern "gdi32" fn CreateCompatibleDC(?Handle) callconv(.winapi) ?Handle;
extern "gdi32" fn DeleteDC(Handle) callconv(.winapi) c_int;
extern "gdi32" fn CreateDIBSection(?Handle, *const BitmapInfo, u32, *?[*]Pixel, ?Handle, u32) callconv(.winapi) ?Handle;
extern "gdi32" fn SelectObject(Handle, Handle) callconv(.winapi) ?Handle;
extern "gdi32" fn DeleteObject(Handle) callconv(.winapi) c_int;
extern "gdi32" fn BitBlt(Handle, c_int, c_int, c_int, c_int, Handle, c_int, c_int, u32) callconv(.winapi) c_int;
extern "gdi32" fn GdiFlush() callconv(.winapi) c_int;
extern "dwmapi" fn DwmFlush() callconv(.winapi) i32;

/// Without this Windows would hand every process scaled, resampled pixels.
pub fn usePhysicalPixels() void {
    _ = SetProcessDpiAwarenessContext(-4);
}

pub fn clientOrigin(window: HWND) !Point {
    var at: Point = .{ .x = 0, .y = 0 };
    if (ClientToScreen(window, &at) == 0) return error.WindowGone;
    return at;
}

/// A window that still exists but is hidden or minimized.
fn hidden(window: HWND) bool {
    return IsWindow(window) != 0 and (IsWindowVisible(window) == 0 or IsIconic(window) != 0);
}

/// Reads the desktop area under the window's client rectangle. Whatever covers
/// the window is what this returns. Desktop pixels carry no alpha, so it is
/// reported opaque. `WindowHidden` means that the window shows nothing now but
/// may again; every other error is a failed read.
pub fn captureClient(window: HWND, width: u32, height: u32, out: []Pixel) !void {
    if (out.len != @as(usize, width) * height) return error.CaptureSize;
    if (hidden(window)) return error.WindowHidden;
    var client: Rect = undefined;
    if (GetClientRect(window, &client) == 0) return error.WindowGone;
    // It may have been minimized since the first check.
    if (client.right != width or client.bottom != height) return if (hidden(window)) error.WindowHidden else error.CaptureSize;
    const at = try clientOrigin(window);
    return captureScreen(at, width, height, out);
}

pub fn captureScreen(at: Point, width: u32, height: u32, out: []Pixel) !void {
    if (out.len != @as(usize, width) * height) return error.CaptureSize;
    _ = DwmFlush();
    const screen = GetDC(null) orelse return error.CaptureFailed;
    defer _ = ReleaseDC(null, screen);
    const memory = CreateCompatibleDC(screen) orelse return error.CaptureFailed;
    defer _ = DeleteDC(memory);
    var bits: ?[*]Pixel = null;
    const info: BitmapInfo = .{ .width = @intCast(width), .height = -@as(i32, @intCast(height)) };
    const bitmap = CreateDIBSection(screen, &info, 0, &bits, null, 0) orelse return error.CaptureFailed;
    defer _ = DeleteObject(bitmap);
    const previous = SelectObject(memory, bitmap) orelse return error.CaptureFailed;
    defer _ = SelectObject(memory, previous);
    // SRCCOPY | CAPTUREBLT. Without CAPTUREBLT, Windows may leave layered
    // windows out, and a frame under one would look visible.
    if (BitBlt(memory, 0, 0, @intCast(width), @intCast(height), screen, at.x, at.y, 0x40cc0020) == 0)
        return error.CaptureFailed;
    _ = GdiFlush();
    @memcpy(out, (bits orelse return error.CaptureFailed)[0..out.len]);
    for (out) |*pixel| pixel[3] = 255;
}

fn send(events: []const Input) !void {
    if (SendInput(@intCast(events.len), events.ptr, @sizeOf(Input)) != events.len) return error.InputBlocked;
}

/// Moves the real cursor and returns that move when the exact point belongs to
/// the window at this moment, or null when it does not.
pub fn aimPointer(window: HWND, x: i32, y: i32) !?Input {
    const origin = try clientOrigin(window);
    const left = GetSystemMetrics(76);
    const top = GetSystemMetrics(77);
    const wide = GetSystemMetrics(78);
    const high = GetSystemMetrics(79);
    if (wide <= 0 or high <= 0) return error.InputBlocked;
    const at: Point = .{ .x = origin.x + x, .y = origin.y + y };
    // MOVE | VIRTUALDESK | ABSOLUTE
    const move: Input = .{ .kind = 0, .data = .{ .mouse = .{
        .dx = normalized(at.x - left, wide),
        .dy = normalized(at.y - top, high),
        .flags = 0x0001 | 0x4000 | 0x8000,
    } } };
    try send(&.{move});
    var now: Point = undefined;
    if (GetCursorPos(&now) == 0) return error.InputBlocked;
    return if (now.x == at.x and now.y == at.y and WindowFromPoint(now) == window) move else null;
}

/// Aim at the middle of the pixel so the 0..65535 grid lands on it exactly.
fn normalized(offset: i32, extent: i32) i32 {
    return @intCast(@divFloor((@as(i64, offset) * 2 + 1) * 65536, @as(i64, extent) * 2));
}

fn button(down: bool) Input {
    return .{ .kind = 0, .data = .{ .mouse = .{ .flags = if (down) 0x0002 else 0x0004 } } };
}

/// Repeats the checked move in the same SendInput call, which Windows does not
/// interleave with other input, so a mouse moved since the check cannot carry
/// the button elsewhere. A window raised over that point since then still can.
pub fn pressAt(aimed: Input, down: bool) !void {
    try send(&.{ aimed, button(down) });
}

/// Releases the button wherever the pointer is, so it is never left held.
pub fn releaseButton() !void {
    try send(&.{button(false)});
}

/// A held modifier would turn typed text into shortcuts.
pub fn modifiersReleased() bool {
    for ([_]u16{ vk.shift, vk.control, vk.alt, 0x5b, 0x5c }) |key|
        if (GetAsyncKeyState(key) < 0) return false;
    return true;
}

fn keyEvent(key: u16, up: bool) Input {
    const extended: u32 = if (key == vk.left or key == vk.right) 1 else 0;
    return .{ .kind = 1, .data = .{ .key = .{
        .vk = key,
        .scan = @truncate(MapVirtualKeyW(key, 0)),
        .flags = extended | @as(u32, if (up) 2 else 0),
    } } };
}

pub fn tapKey(key: u16, modifier: ?u16) !void {
    if (modifier) |held|
        return send(&.{ keyEvent(held, false), keyEvent(key, false), keyEvent(key, true), keyEvent(held, true) });
    return send(&.{ keyEvent(key, false), keyEvent(key, true) });
}

/// Types one character with the keys the active layout needs for it.
pub fn tapCharacter(character: u8) !void {
    const found = VkKeyScanW(character);
    const shifts: u8 = @truncate(@as(u16, @bitCast(found)) >> 8);
    if (found == -1 or shifts > 1) return error.CharacterNotOnLayout;
    try tapKey(@as(u16, @bitCast(found)) & 0xff, if (shifts == 1) vk.shift else null);
}

test "absolute pointer grid returns every pixel it was given" {
    try std.testing.expectEqual(@as(usize, 40), @sizeOf(Input));
    for ([_]i32{ 1280, 1920, 3200, 5120 }) |extent| {
        var pixel: i32 = 0;
        while (pixel < extent) : (pixel += 1)
            try std.testing.expectEqual(pixel, @as(i32, @intCast((@as(i64, normalized(pixel, extent)) * extent) >> 16)));
    }
}
