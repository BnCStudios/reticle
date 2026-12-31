//! The one window of this program, on Burin's desktop hosts. Each system has a file with the same
//! functions: `platform_linux.zig`, `platform_macos.zig`, `platform_windows.zig`.
//!
//! `open`, then `run` on the main thread until the window is gone. `Handler` is called on that thread.
//! Everything else may be called from another thread between the two.
const std = @import("std");
const builtin = @import("builtin");
const session = @import("session");
const keys = session.keys;

pub const Pixel = session.gate.Pixel;

pub const Config = struct {
    io: std.Io,
    title: [:0]const u8,
    /// Of the inside of the window, in units of the screen.
    width: u32,
    height: u32,
    /// The size is in pixels, whatever the scale of the screen is.
    is_exact: bool = false,
};

pub const Input = struct {
    /// Positions are pixels of the frame.
    event: keys.Event,
    made_ms: u32,
    /// Made by this package's own input process.
    injected: bool = false,
};

pub const Frame = struct {
    pixels: []Pixel,
    width: u32,
    height: u32,
    /// Pixels per unit of the screen.
    scale: f32,
    is_focused: bool,
};

pub const Handler = struct {
    ctx: *anyopaque,
    /// Paints the window.
    frame: *const fn (ctx: *anyopaque, frame: Frame) void,
    input: *const fn (ctx: *anyopaque, input: Input) void,
    fail: *const fn (ctx: *anyopaque, err: anyerror) void,
};

pub const Control = session.shell.Control;
pub const Cursor = session.shell.Cursor;

pub const Zone = struct { offset_minutes: i16, name: []const u8 };
/// Room for the name of a time zone.
pub const max_zone_name = 96;

const native = switch (builtin.os.tag) {
    .windows => @import("platform_windows.zig"),
    .macos => @import("platform_macos.zig"),
    .linux => @import("platform_linux.zig"),
    else => @compileError("Burin has no desktop host for this system"),
};

/// Whether `capture` reads back what the screen shows.
pub const has_capture = native.has_capture;
/// How a frame gets to the screen, for the output.
pub const presentation: []const u8 = native.presentation;
/// The first line of the output about the window.
pub const describe = native.describe;

/// fn (config: Config) !void
pub const open = native.open;
/// fn (handler: *const Handler) !void
pub const run = native.run;
/// Asks for the window to be painted again soon.
pub const wake = native.wake;
pub const close = native.close;
/// The clock of `Input.made_ms`.
pub const nowMs = native.nowMs;
/// fn (title: []const u8) void
pub const setTitle = native.setTitle;
/// fn (cursor: Cursor) void
pub const setCursor = native.setCursor;
/// fn (control: Control) void
pub const control = native.control;
/// Whether the system gives the window no title bar, so that the program has to.
pub const needsControls = native.needsControls;
/// fn (allocator) !?[]u8
pub const readClipboard = native.readClipboard;
/// Fails with `ClipboardUnavailable` when the text did not get there.
/// fn (allocator, text: []const u8) !void
pub const writeClipboard = native.writeClipboard;
/// Whether keys go to this window and somebody can see it.
/// fn (is_focused: bool) bool
pub const inForeground = native.inForeground;
/// The time zone of the computer as it is now. Its rules are left out.
/// fn (name: *[max_zone_name]u8) !Zone
pub const localZone = native.localZone;
/// Whether another program is at the other end of the standard input.
/// fn (io: std.Io) bool
pub const hasPipedInput = native.hasPipedInput;
/// fn (width, height, max, out: []Pixel) !void. Only with `has_capture`.
pub const capture = native.capture;
/// Lets go of a console that was opened only for this program.
pub const leaveConsole = native.leaveConsole;
