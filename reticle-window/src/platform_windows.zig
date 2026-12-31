//! The window on Burin's Win32 host, which paints with GDI.
const std = @import("std");
const desktop = @import("desktop");
const platform = @import("platform.zig");
const session = @import("session");
const win32 = desktop.win32;
const keys = session.keys;

const Config = extern struct {
    title: [*:0]const u8,
    width: u32,
    height: u32,
    backdrop: c_int = 0,
    dark_mode: c_int = 0,
    light_dismiss: c_int = 0,
    solid_tint: u32 = 0xffffffff,
    acrylic_tint: u32 = 0xffffffff,
    timer_ms: u32,
    user_data: ?*anyopaque = null,
};
const Callbacks = extern struct {
    on_frame: *const fn (?*anyopaque, u32, [*]platform.Pixel, u32, u32, f32, c_int, c_int) callconv(.c) void,
    on_input: *const fn (?*anyopaque, u32, u8, u8, f32, f32, f32, f32, u32, ?[*]const u8, u8) callconv(.c) void,
    on_tray: ?*const anyopaque = null,
    on_hotkey: ?*const anyopaque = null,
    on_backdrop: ?*const anyopaque = null,
};
extern fn burin_win32_create_surface_window(u32, *const Config) c_int;
extern fn burin_win32_get_surface_hwnd(u32) ?win32.HWND;
extern fn burin_win32_run(*const Config, *const Callbacks) c_int;

extern "user32" fn SetWindowTextW(win32.HWND, [*:0]const u16) callconv(.winapi) c_int;
extern "user32" fn InvalidateRect(win32.HWND, ?*const win32.Rect, c_int) callconv(.winapi) c_int;
extern "kernel32" fn GetStdHandle(u32) callconv(.winapi) ?win32.Handle;
extern "kernel32" fn GetFileType(win32.Handle) callconv(.winapi) u32;
extern "kernel32" fn GetConsoleProcessList([*]u32, u32) callconv(.winapi) u32;
extern "kernel32" fn FreeConsole() callconv(.winapi) c_int;

const surface = 1;

pub const has_capture = true;
pub const presentation = "GDI paint, screen capture compared byte for byte";

var window: win32.HWND = undefined;
var config: Config = undefined;
var handler: *const platform.Handler = undefined;
// Only the thread of the window uses these.
var press: keys.KeyPress = .{};
var clicks: keys.Clicks = .{};
var typed: [256]keys.Character = @splat(.{});

pub fn describe() struct { kind: []const u8, hwnd: usize, dpi: u32, presentation: []const u8 } {
    return .{ .kind = "window", .hwnd = @intFromPtr(window), .dpi = win32.GetDpiForWindow(window), .presentation = presentation };
}

pub fn open(options: platform.Config) !void {
    // Client pixels are then physical pixels at every scale.
    win32.usePhysicalPixels();
    // An exact window repaints all the time, as its pixels are compared with those of the screen.
    config = .{ .title = options.title, .width = options.width, .height = options.height, .timer_ms = if (options.is_exact) 16 else 500 };
    if (burin_win32_create_surface_window(surface, &config) != 1) return error.WindowNotCreated;
    window = burin_win32_get_surface_hwnd(surface) orelse return error.WindowNotCreated;
    if (options.is_exact) {
        desktop.squareCorners(window);
        return desktop.setClientSize(window, options.width, options.height);
    }
    const dpi = win32.GetDpiForWindow(window);
    try desktop.setClientSize(window, options.width * dpi / 96, options.height * dpi / 96);
}

pub fn run(wanted: *const platform.Handler) !void {
    handler = wanted;
    if (burin_win32_run(&config, &.{ .on_frame = onFrame, .on_input = onInput }) != 0) return error.WindowHostFailed;
}

fn onFrame(_: ?*anyopaque, id: u32, out: [*]platform.Pixel, width: u32, height: u32, scale: f32, is_focused: c_int, _: c_int) callconv(.c) void {
    if (id != surface) return;
    handler.frame(handler.ctx, .{
        .pixels = out[0 .. @as(usize, width) * height],
        .width = width,
        .height = height,
        .scale = scale,
        .is_focused = is_focused != 0,
    });
}

fn onInput(_: ?*anyopaque, id: u32, kind: u8, detail: u8, _: f32, _: f32, across: f32, notches: f32, key: u32, text: ?[*]const u8, text_len: u8) callconv(.c) void {
    if (id != surface) return;
    const origin = press.origin(kind, .{
        .injected = win32.GetMessageExtraInfo() == win32.input_tag,
        .made_ms = @bitCast(win32.GetMessageTime()),
    });
    if (kind == keys.kind.key_down and key < typed.len) typed[key] = .fromUtf16(desktop.typedUnit(window));
    const corner = win32.clientOrigin(window) catch |err| return handler.fail(handler.ctx, err);
    var event = keys.translate(.{
        .kind = kind,
        .button_or_mods = detail,
        .held = desktop.heldModifiers(),
        .at = .fromScreen(desktop.messagePosition(), corner.x, corner.y),
        .notches = notches,
        .across = across,
        .vk = key,
        .character = if (key < typed.len) typed[key] else .{},
        .text = if (text) |bytes| bytes[0..text_len] else "",
    }) orelse return;
    switch (event) {
        .pointer_down => |*down| {
            const reach = desktop.clickReach();
            down.clicks = clicks.down(down.*, origin.made_ms, reach.within_ms, reach.x, reach.y);
        },
        .pointer_up => |*up| up.clicks = clicks.up(up.button),
        else => {},
    }
    handler.input(handler.ctx, .{ .event = event, .made_ms = origin.made_ms, .injected = origin.injected });
}

pub fn wake() void {
    _ = InvalidateRect(window, null, 0);
}

pub fn close() void {
    _ = win32.PostMessageW(window, win32.wm_close, 0, 0);
}

pub fn nowMs() u32 {
    return win32.GetTickCount();
}

pub fn setTitle(title: []const u8) void {
    var wide: [1024:0]u16 = undefined;
    var len = @min(title.len, wide.len);
    while (len > 0 and len < title.len and title[len] & 0xc0 == 0x80) len -= 1;
    const units = std.unicode.utf8ToUtf16Le(&wide, title[0..len]) catch return;
    wide[units] = 0;
    _ = SetWindowTextW(window, wide[0..units :0]);
}

/// Burin sets the arrow whenever the pointer moves.
pub fn setCursor(_: platform.Cursor) void {}

pub fn control(_: platform.Control) void {}

pub fn needsControls() bool {
    return false;
}

pub fn readClipboard(allocator: std.mem.Allocator) !?[]u8 {
    return desktop.clipboard.read(window, allocator);
}

pub fn writeClipboard(allocator: std.mem.Allocator, text: []const u8) !void {
    return desktop.clipboard.write(window, allocator, text);
}

pub fn inForeground(_: bool) bool {
    return desktop.inForeground(window);
}

pub fn localZone(name: *[platform.max_zone_name]u8) !platform.Zone {
    comptime std.debug.assert(platform.max_zone_name == desktop.max_zone_name);
    const zone = try desktop.localZone(name);
    return .{ .offset_minutes = zone.offset_minutes, .name = zone.name };
}

pub fn hasPipedInput(_: std.Io) bool {
    const standard_input: u32 = @bitCast(@as(i32, -10));
    const input = GetStdHandle(standard_input) orelse return false;
    if (@intFromPtr(input) == std.math.maxInt(usize)) return false;
    // FILE_TYPE_DISK, FILE_TYPE_PIPE. Consoles and NUL are characters.
    return switch (GetFileType(input)) {
        1, 3 => true,
        else => false,
    };
}

pub fn capture(width: u32, height: u32, max: u32, out: []platform.Pixel) !void {
    return desktop.capturePage(window, width, height, max, out);
}

pub fn leaveConsole() void {
    var programs: [2]u32 = undefined;
    if (GetConsoleProcessList(&programs, programs.len) == 1) _ = FreeConsole();
}
