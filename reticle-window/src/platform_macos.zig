//! The window on Burin's AppKit host, which paints with Metal.
//!
//! The host gives a frame in points, not in the pixels of a Retina screen, so the scale here is always 1
//! and the system enlarges what is painted.
//!
//! The host reads its shader from the directory that it was started in, with the only call of
//! `stringWithContentsOfFile:` that it has. The build gives that call another name, and `run` adds the
//! method to `NSString`. So the shader comes out of the program.
const std = @import("std");
const platform = @import("platform.zig");
const session = @import("session");
const unix = @import("platform_unix.zig");
const keys = session.keys;

extern fn burin_macos_host_run(*const unix.SurfaceConfig, *const unix.Callbacks) c_int;
extern fn burin_macos_get_surface_nswindow(u32) ?*anyopaque;
extern fn burin_macos_set_clipboard_utf8(?[*]const u8, usize) c_int;
extern fn burin_macos_get_clipboard_utf8([*]u8, usize) usize;

const Selector = opaque {};
extern "c" fn sel_registerName([*:0]const u8) *Selector;
extern "c" fn objc_getClass([*:0]const u8) ?*anyopaque;
extern "c" fn objc_msgSend() void;
extern "c" fn object_getClass(?*anyopaque) ?*anyopaque;
extern "c" fn class_addMethod(?*anyopaque, *Selector, *const anyopaque, [*:0]const u8) i8;
/// From `macos_shader.zig`, with a zero at the end.
extern const reticle_window_shader: u8;
extern "c" var _dispatch_main_q: u8;
extern "c" fn dispatch_async_f(*anyopaque, ?*anyopaque, *const fn (?*anyopaque) callconv(.c) void) void;

pub const has_capture = false;
pub const presentation = "Metal, not read back from the screen";
pub const describe = unix.describe;
pub const nowMs = unix.nowMs;
pub const inForeground = unix.inForeground;
pub const localZone = unix.localZone;
pub const hasPipedInput = unix.hasPipedInput;
pub const capture = unix.capture;
pub const leaveConsole = unix.leaveConsole;

/// More than anybody types into a page.
const max_clipboard = 1 << 20;

var handler: *const platform.Handler = undefined;
var host_config: unix.SurfaceConfig = undefined;
var errands: unix.Errands = undefined;
// Of the main thread.
var clicking: unix.Clicking = .{};
/// A key that waits for the text that it types, which the host tells right after it.
var pressed: ?keys.Key = null;
/// The host does not say which modifiers a button is pressed with.
var modifiers: u8 = 0;

pub fn open(config: platform.Config) !void {
    errands = .{ .io = config.io };
    host_config = .{ .title = config.title, .width = config.width, .height = config.height };
}

pub fn run(wanted: *const platform.Handler) !void {
    handler = wanted;
    // An object, the selector, and what `shaderOfFile` takes: an object, NSUInteger and a pointer to one.
    _ = class_addMethod(object_getClass(objc_getClass("NSString")), sel_registerName("reticleShaderOfFile:encoding:error:"), &shaderOfFile, "@@:@Q^@");
    if (burin_macos_host_run(&host_config, &.{ .on_frame = onFrame, .on_input = onInput }) != 0) return error.WindowHostFailed;
}

/// The host paints all the time. The errands cannot wait for that, because it stops for a hidden window.
pub fn wake() void {
    dispatch_async_f(@ptrCast(&_dispatch_main_q), null, runErrands);
}

pub fn close() void {
    errands.set("is_closing", true);
    wake();
}

pub fn setTitle(title: []const u8) void {
    errands.setTitle(title);
    wake();
}

pub fn setCursor(_: platform.Cursor) void {}

pub fn control(_: platform.Control) void {}

pub fn needsControls() bool {
    return false;
}

pub fn readClipboard(allocator: std.mem.Allocator) !?[]u8 {
    const buffer = try allocator.alloc(u8, max_clipboard);
    defer allocator.free(buffer);
    const len = errands.ask(.{ .read = buffer }, wake) catch return null;
    if (len == 0 or len > max_clipboard - 4) return null;
    return try allocator.dupe(u8, buffer[0..len]);
}

pub fn writeClipboard(_: std.mem.Allocator, text: []const u8) !void {
    if (text.len > max_clipboard - 4) return error.ClipboardUnavailable;
    if (try errands.ask(.{ .write = text }, wake) == 0) return error.ClipboardUnavailable;
}

fn runErrands(_: ?*anyopaque) callconv(.c) void {
    errands.lock.lockUncancelable(errands.io);
    if (errands.request) |request| errands.finish(switch (request) {
        .read => |out| burin_macos_get_clipboard_utf8(out.ptr, out.len),
        .write => |text| @intFromBool(burin_macos_set_clipboard_utf8(text.ptr, text.len) == 0),
    });
    const window = burin_macos_get_surface_nswindow(unix.surface);
    if (window != null and errands.has_title) {
        errands.has_title = false;
        const text = send(objc_getClass("NSString"), "stringWithUTF8String:", ?*anyopaque, .{@as([*:0]const u8, &errands.title)});
        if (text != null) send(window, "setTitle:", void, .{text});
    }
    const is_closing = errands.is_closing;
    // Closing calls back into the program.
    errands.lock.unlock(errands.io);
    if (is_closing and window != null) send(window, "close", void, .{});
}

fn shaderOfFile(_: ?*anyopaque, _: *Selector, _: ?*anyopaque, _: c_ulong, _: ?*?*anyopaque) callconv(.c) ?*anyopaque {
    return send(objc_getClass("NSString"), "stringWithUTF8String:", ?*anyopaque, .{@as([*:0]const u8, @ptrCast(&reticle_window_shader))});
}

/// Calls a method of Objective-C.
fn send(object: ?*anyopaque, name: [*:0]const u8, comptime Result: type, arguments: anytype) Result {
    const selector = sel_registerName(name);
    if (arguments.len == 0) {
        const call: *const fn (?*anyopaque, *Selector) callconv(.c) Result = @ptrCast(&objc_msgSend);
        return call(object, selector);
    }
    const call: *const fn (?*anyopaque, *Selector, @TypeOf(arguments[0])) callconv(.c) Result = @ptrCast(&objc_msgSend);
    return call(object, selector, arguments[0]);
}

fn onFrame(_: ?*anyopaque, id: u32, out: [*]platform.Pixel, width: u32, height: u32, _: f32, is_focused: c_int, _: c_int) callconv(.c) void {
    if (id != unix.surface) return;
    release();
    handler.frame(handler.ctx, .{
        .pixels = out[0 .. @as(usize, width) * height],
        .width = width,
        .height = height,
        .scale = 1,
        .is_focused = is_focused != 0,
    });
}

fn emit(made: keys.Event) void {
    var event = made;
    const now = nowMs();
    clicking.count(&event, now, 1);
    handler.input(handler.ctx, .{ .event = event, .made_ms = now });
}

fn emitFor(_: void, event: keys.Event) void {
    emit(event);
}

/// The key typed nothing, or what it typed is known by now.
fn release() void {
    const key = pressed orelse return;
    pressed = null;
    emit(.{ .key_down = key });
}

fn onInput(_: ?*anyopaque, id: u32, kind: u8, detail: u8, x: f32, y: f32, dx: f32, dy: f32, code: u32, text: ?[*]const u8, text_len: u8) callconv(.c) void {
    if (id != unix.surface) return;
    const at: keys.Point = .{ .x = @intFromFloat(@floor(x)), .y = @intFromFloat(@floor(y)) };
    switch (kind) {
        keys.kind.move, keys.kind.wheel, keys.kind.key_down, keys.kind.key_up => modifiers = detail,
        else => {},
    }
    const held = keys.modifiersFrom(modifiers);
    if (kind != keys.kind.text) release();
    switch (kind) {
        keys.kind.move => emit(.{ .move = .{ .at = at, .modifiers = held } }),
        keys.kind.down => emit(.{ .pointer_down = .{ .at = at, .button = unix.buttonOf(detail), .modifiers = held } }),
        keys.kind.up => emit(.{ .pointer_up = .{ .at = at, .button = unix.buttonOf(detail), .modifiers = held } }),
        // Positive deltas move the page along with the fingers.
        keys.kind.wheel => emit(.{ .wheel = .{ .at = at, .exact = .{ -dx, -dy }, .modifiers = held } }),
        keys.kind.key_down => pressed = .{ .vk = session.keymap.fromMac(code) orelse return, .modifiers = held },
        keys.kind.key_up => emit(.{ .key_up = .{ .vk = session.keymap.fromMac(code) orelse return, .modifiers = held } }),
        keys.kind.text => {
            const bytes = (text orelse return)[0..text_len];
            if (pressed) |*key| key.character = keys.Character.from(bytes) orelse .{};
            release();
            unix.emitText(bytes, {}, emitFor);
        },
        else => {},
    }
}
