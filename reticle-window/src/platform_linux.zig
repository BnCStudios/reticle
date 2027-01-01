//! The window on Burin's Wayland host.
//!
//! Burin loads `libwayland-client` with `dlsym`. The build gives its host `findSymbol` instead, which
//! hands out the real functions, except for a few that this file has to know of. So it can do what the
//! host leaves out, all of it on the thread of the window:
//! - end a wait when another thread has something to show, and repeat a key that is held
//! - wait on when nothing needs a new frame: the host paints one each time that a wait ends
//! - make the frame as sharp as the screen: the host always thinks in units of the screen
//! - change the title, name the program, ask for a title bar, and move and resize without one
//! - set the pointer's shape, tell a wheel from a touch pad, and take side buttons
const std = @import("std");
const platform = @import("platform.zig");
const session = @import("session");
const unix = @import("platform_unix.zig");
const wayland = @import("wayland.zig");
const keys = session.keys;
const Proxy = wayland.Proxy;

extern fn burin_linux_host_run(*const unix.SurfaceConfig, *const unix.Callbacks) c_int;
extern fn burin_linux_destroy_surface_window(u32) c_int;
extern fn burin_linux_set_clipboard_utf8(?[*]const u8, usize) c_int;
extern fn burin_linux_get_clipboard_utf8([*]u8, usize) usize;
extern "c" fn eventfd(c_uint, c_int) c_int;

pub const has_capture = false;
pub const presentation = "Wayland shared memory, not read back from the screen";
pub const describe = unix.describe;
pub const nowMs = unix.nowMs;
pub const inForeground = unix.inForeground;
pub const localZone = unix.localZone;
pub const hasPipedInput = unix.hasPipedInput;
pub const capture = unix.capture;
pub const leaveConsole = unix.leaveConsole;

/// What Burin's host keeps of a text on the clipboard. It would cut a longer one short.
const max_clipboard = 4096;
/// How near the edge of a window without a title bar the pointer resizes it, in units of the screen.
const edge = 5;
const max_scale = 4;

const Pressed = struct { key: keys.Key, text: [16]u8 = undefined, text_len: usize = 0 };

/// Of the thread of the window, unless something else is said.
const State = struct {
    config: platform.Config,
    handler: *const platform.Handler,
    /// Shared with other threads through its lock.
    errands: unix.Errands,
    wake_fd: c_int,
    /// Another thread has made a picture that the window does not show yet.
    has_picture: std.atomic.Value(bool) = .init(false),
    /// The host is in the middle of something, such as a clipboard or a frame that it has put off, and waits
    /// for this only so long.
    is_host_busy: bool = false,
    /// Something has happened for which the host has to go on.
    is_due: bool = false,
    /// The host listens to nothing but what `addListener` knows, so `is_due` misses nothing.
    is_host_known: bool = true,
    needs_controls: std.atomic.Value(bool) = .init(false),

    display: ?*Proxy = null,
    top_level: ?*Proxy = null,
    screen_surface: ?*Proxy = null,
    seat: ?*Proxy = null,
    /// What Burin does with the size that it gets.
    host_configure: ?struct { call: *const wayland.Configure, data: ?*anyopaque } = null,
    host_surface_configure: *const @TypeOf(onSurfaceConfigure) = undefined,
    host_close: *const @TypeOf(onClose) = undefined,
    host_selection: *const @TypeOf(onSelection) = undefined,
    host_release: ?*const @TypeOf(onRelease) = null,
    host_frame_done: ?*const @TypeOf(onFrameDone) = null,
    /// In units of the screen.
    size: [2]i32,
    scale: i32 = 1,
    outputs: [16]Output = @splat(.{}),
    is_maximized: bool = false,
    decoration_manager: ?*Proxy = null,
    decoration: ?*Proxy = null,

    pointer: Pointer = .{},
    keyboard: Keyboard = .{},
    clicking: unix.Clicking = .{},

    fn emit(self: *State, made: keys.Event) void {
        var event = made;
        const now = nowMs();
        self.clicking.count(&event, now, @floatFromInt(self.scale));
        self.handler.input(self.handler.ctx, .{ .event = event, .made_ms = now });
    }

    /// Wayland counts positions in units of the screen.
    fn pixel(self: *const State, x: f32, y: f32) keys.Point {
        const by: f32 = @floatFromInt(self.scale);
        return .{ .x = @intFromFloat(@floor(x * by)), .y = @intFromFloat(@floor(y * by)) };
    }

    fn here(self: *const State) keys.Point {
        return self.pixel(self.pointer.x, self.pointer.y);
    }
};

const Output = struct {
    proxy: ?*Proxy = null,
    scale: i32 = 1,
    has_window: bool = false,
};

const Pointer = struct {
    x: f32 = 0,
    y: f32 = 0,
    listener: [*]const wayland.Listener = undefined,
    proxy: ?*Proxy = null,
    enter_serial: u32 = 0,
    press_serial: u32 = 0,
    /// What has turned since the last frame of events.
    distance: [2]f32 = .{ 0, 0 },
    steps: [2]i32 = .{ 0, 0 },
    is_resizing: bool = false,
    wanted: platform.Cursor = .arrow,
    shape: ?[:0]const u8 = null,
    images: wayland.Cursors = .{},
};

const Keyboard = struct {
    listener: [*]const wayland.Listener = undefined,
    modifiers: u8 = 0,
    /// The key that the host is telling of, until it has told what it types.
    pressed: ?Pressed = null,
    code: u32 = 0,
    /// What each key that is down was when it went down. Shift can change what it is.
    down: [256]u8 = @splat(0),
    /// Per second, and how long to wait before the first time.
    rate: i32 = 25,
    delay_ms: i32 = 500,
    held: ?struct { code: u32, what: Pressed, due_ms: u32 } = null,
};

var state: State = undefined;
var host_config: unix.SurfaceConfig = undefined;

pub fn open(config: platform.Config) !void {
    // CLOEXEC | NONBLOCK
    const wake_fd = eventfd(0, 0o2000000 | 0o4000);
    if (wake_fd < 0) return error.SystemResources;
    state = .{
        .config = config,
        .handler = undefined,
        .errands = .{ .io = config.io },
        .wake_fd = wake_fd,
        .size = .{ @intCast(config.width), @intCast(config.height) },
    };
    // Burin fills the frame that is on the screen with white before it asks for the new one, unless the
    // window has a material. This one only prevents that; the host does nothing else with it.
    const xdg_blur = 3;
    host_config = .{ .title = config.title, .width = config.width, .height = config.height, .backdrop = xdg_blur };
}

/// Fails with `NoWaylandSession` when there is no compositor to show the window.
pub fn run(handler: *const platform.Handler) !void {
    state.handler = handler;
    const status = burin_linux_host_run(&host_config, &.{ .on_frame = onFrame, .on_input = onInput });
    // Without a compositor the host makes one picture for nobody and calls that a success.
    if (state.display == null) return error.NoWaylandSession;
    if (status != 0) return error.WindowHostFailed;
}

pub fn wake() void {
    state.has_picture.store(true, .release);
    interrupt();
}

/// Has the thread of the window look at its errands.
fn interrupt() void {
    const one: u64 = 1;
    _ = std.c.write(state.wake_fd, @ptrCast(&one), 8);
}

pub fn close() void {
    state.errands.set("is_closing", true);
    interrupt();
}

pub fn setTitle(title: []const u8) void {
    state.errands.setTitle(title);
    interrupt();
}

pub fn setCursor(cursor: platform.Cursor) void {
    state.errands.set("cursor", cursor);
    interrupt();
}

pub fn control(wanted: platform.Control) void {
    state.errands.set("control", wanted);
    interrupt();
}

pub fn needsControls() bool {
    return state.needs_controls.load(.acquire);
}

/// Null when it has no text, or too much of it for the host.
pub fn readClipboard(allocator: std.mem.Allocator) !?[]u8 {
    var buffer: [max_clipboard]u8 = undefined;
    const len = state.errands.ask(.{ .read = &buffer }, interrupt) catch return null;
    // The host cuts between characters, so this one was longer or fits exactly.
    if (len == 0 or len > max_clipboard - 4) return null;
    return try allocator.dupe(u8, buffer[0..len]);
}

pub fn writeClipboard(_: std.mem.Allocator, text: []const u8) !void {
    // So that whatever was cut can be pasted.
    if (text.len > max_clipboard - 4) return error.ClipboardUnavailable;
    if (try state.errands.ask(.{ .write = text }, interrupt) == 0) return error.ClipboardUnavailable;
}

fn runErrands() void {
    const errands = &state.errands;
    errands.lock.lockUncancelable(errands.io);
    defer errands.lock.unlock(errands.io);
    if (errands.request) |request| errands.finish(switch (request) {
        .read => |out| burin_linux_get_clipboard_utf8(out.ptr, out.len),
        .write => |text| @intFromBool(burin_linux_set_clipboard_utf8(text.ptr, text.len) == 0),
    });
    if (state.top_level) |top| {
        if (errands.has_title) wayland.setTitle(top, &errands.title);
        errands.has_title = false;
        if (errands.control) |wanted| switch (wanted) {
            .move => if (state.seat) |seat| wayland.move(top, seat, state.pointer.press_serial),
            .minimize => wayland.minimize(top),
            .maximize => wayland.maximize(top, !state.is_maximized),
        };
        errands.control = null;
    }
    if (errands.cursor != state.pointer.wanted) {
        state.pointer.wanted = errands.cursor;
        showCursor();
    }
    if (errands.is_closing) {
        _ = burin_linux_destroy_surface_window(unix.surface);
        state.is_due = true;
    }
}

fn onFrame(_: ?*anyopaque, id: u32, out: [*]platform.Pixel, width: u32, height: u32, _: f32, is_focused: c_int, _: c_int) callconv(.c) void {
    if (id != unix.surface or state.display == null) return;
    if (is_focused == 0) state.keyboard.held = null;
    // What the host put off ends here, also when its time ran out without a call of `dispatch`. It asks for
    // the display again before it waits for anything else.
    state.is_host_busy = false;
    // Before the picture is read, so that one that comes meanwhile is painted next.
    state.has_picture.store(false, .release);
    state.handler.frame(state.handler.ctx, .{
        .pixels = out[0 .. @as(usize, width) * height],
        .width = width,
        .height = height,
        .scale = @floatFromInt(state.scale),
        .is_focused = is_focused != 0,
    });
}

fn onInput(_: ?*anyopaque, id: u32, kind: u8, detail: u8, x: f32, y: f32, _: f32, _: f32, keysym: u32, text: ?[*]const u8, text_len: u8) callconv(.c) void {
    if (id != unix.surface) return;
    const modifiers = keys.modifiersFrom(state.keyboard.modifiers);
    switch (kind) {
        keys.kind.move => {
            state.pointer.x = x;
            state.pointer.y = y;
            state.emit(.{ .move = .{ .at = state.here(), .modifiers = modifiers } });
        },
        keys.kind.down, keys.kind.up => {
            const press: keys.Press = .{ .at = state.here(), .button = unix.buttonOf(detail), .modifiers = modifiers };
            state.emit(if (kind == keys.kind.down) .{ .pointer_down = press } else .{ .pointer_up = press });
        },
        keys.kind.key_down => {
            const code = state.keyboard.code;
            const vk = session.keymap.fromLinux(keysym, code) orelse return;
            if (code < state.keyboard.down.len) state.keyboard.down[code] = vk;
            state.keyboard.pressed = .{ .key = .{ .vk = vk, .modifiers = modifiers } };
        },
        keys.kind.text => if (state.keyboard.pressed) |*pressed| {
            const bytes = (text orelse return)[0..text_len];
            if (bytes.len > pressed.text.len) return;
            @memcpy(pressed.text[0..bytes.len], bytes);
            pressed.text_len = bytes.len;
            pressed.key.character = keys.Character.from(bytes) orelse .{};
        },
        keys.kind.key_up => {
            const code = state.keyboard.code;
            const known = if (code < state.keyboard.down.len) state.keyboard.down[code] else 0;
            if (known != 0) state.keyboard.down[code] = 0;
            const vk = if (known != 0) known else session.keymap.fromLinux(keysym, code) orelse return;
            state.emit(.{ .key_up = .{ .vk = vk, .modifiers = modifiers } });
        },
        else => {},
    }
}

fn emitPressed(pressed: *const Pressed) void {
    state.emit(.{ .key_down = pressed.key });
    unix.emitText(pressed.text[0..pressed.text_len], &state, State.emit);
}

// ---- What Burin gets instead of dlsym.

var real_connect: *const fn (?[*:0]const u8) callconv(.c) ?*Proxy = undefined;
var real_dispatch: *const fn (*Proxy) callconv(.c) c_int = undefined;
var real_add_listener: *const wayland.AddListener = undefined;
var real_get_version: *const wayland.GetVersion = undefined;

export fn reticle_window_find_symbol(library: ?*anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque {
    const found = std.c.dlsym(library, name) orelse return null;
    const wanted = std.mem.span(name);
    if (std.mem.eql(u8, wanted, "wl_display_connect")) {
        real_connect = @ptrCast(@alignCast(found));
        // Then there is no window.
        if (!wayland.load(library)) return null;
        return @ptrCast(@constCast(&connect));
    }
    if (std.mem.eql(u8, wanted, "wl_display_dispatch")) {
        real_dispatch = @ptrCast(@alignCast(found));
        return @ptrCast(@constCast(&dispatch));
    }
    if (std.mem.eql(u8, wanted, "wl_display_get_fd")) {
        // `wayland.load` has the real one.
        return @ptrCast(@constCast(&getFd));
    }
    if (std.mem.eql(u8, wanted, "wl_proxy_add_listener")) {
        real_add_listener = @ptrCast(@alignCast(found));
        return @ptrCast(@constCast(&addListener));
    }
    if (std.mem.eql(u8, wanted, "wl_proxy_get_version")) {
        real_get_version = @ptrCast(@alignCast(found));
        return @ptrCast(@constCast(&getVersion));
    }
    return found;
}

var top_level_events: [2]wayland.Listener = undefined;

fn connect(name: ?[*:0]const u8) callconv(.c) ?*Proxy {
    state.display = real_connect(name);
    return state.display;
}

/// The host only asks when it is going to wait by itself, for the display and something else.
fn getFd(display: *Proxy) callconv(.c) c_int {
    state.is_host_busy = true;
    return wayland.api.get_fd(display);
}

/// Waits as the real one does, but also for other threads and for a held key. The host paints the whole
/// window after each wait, so this one goes on until something needs that. Moves of the pointer do not: when
/// they lead to a new picture, that one ends the wait.
fn dispatch(display: *Proxy) callconv(.c) c_int {
    const can_go_on = state.is_host_known and !state.is_host_busy;
    state.is_host_busy = false;
    while (true) {
        const count = waitOnce(display);
        if (count >= 0 and can_go_on and state.is_host_known and !state.is_due) continue;
        state.is_due = false;
        return count;
    }
}

fn waitOnce(display: *Proxy) c_int {
    const waiting = wayland.api.dispatch_pending(display);
    if (waiting != 0) return waiting;
    var ready = [2]std.c.pollfd{
        .{ .fd = wayland.api.get_fd(display), .events = std.c.POLL.IN, .revents = 0 },
        .{ .fd = state.wake_fd, .events = std.c.POLL.IN, .revents = 0 },
    };
    if (wayland.api.flush(display) < 0) ready[0].events |= std.c.POLL.OUT;
    const timeout_ms: c_int = if (state.keyboard.held) |held| @max(0, @as(i32, @bitCast(held.due_ms -% nowMs()))) else -1;
    // Interrupted by a signal: the next round waits again.
    if (std.c.poll(&ready, ready.len, timeout_ms) < 0) return 0;
    if (ready[1].revents != 0) {
        var count: u64 = undefined;
        _ = std.c.read(state.wake_fd, @ptrCast(&count), 8);
        runErrands();
        if (state.has_picture.load(.acquire)) state.is_due = true;
    }
    // A key that was let go of in time does not repeat.
    if (ready[0].revents & ~@as(@TypeOf(ready[0].revents), std.c.POLL.OUT) != 0) return real_dispatch(display);
    repeatKey();
    return 0;
}

fn repeatKey() void {
    const held = if (state.keyboard.held) |*held| held else return;
    const now = nowMs();
    if (@as(i32, @bitCast(held.due_ms -% now)) > 0) return;
    held.due_ms = now +% @as(u32, @intCast(@divTrunc(1000, @max(state.keyboard.rate, 1))));
    emitPressed(&held.what);
}

/// The host asks for the version of its surface before it first uses it.
fn getVersion(proxy: *Proxy) callconv(.c) u32 {
    if (state.screen_surface == null and wayland.isA(proxy, "wl_surface")) {
        state.screen_surface = proxy;
        _ = real_add_listener(proxy, &surface_events, null);
    }
    return real_get_version(proxy);
}

fn addListener(proxy: *Proxy, listener: [*]const wayland.Listener, data: ?*anyopaque) callconv(.c) c_int {
    if (wayland.isA(proxy, "wl_registry")) {
        const status = real_add_listener(proxy, listener, data);
        if (status == 0) if (wayland.registryOf(state.display.?)) |own| {
            _ = real_add_listener(own, &registry_events, null);
        };
        return status;
    }
    if (wayland.isA(proxy, "wl_seat")) state.seat = proxy;
    if (wayland.isA(proxy, "wl_pointer")) {
        state.pointer.listener = listener;
        state.pointer.proxy = proxy;
        return real_add_listener(proxy, &pointer_events, data);
    }
    if (wayland.isA(proxy, "wl_keyboard")) {
        state.keyboard.listener = listener;
        return real_add_listener(proxy, &keyboard_events, data);
    }
    if (wayland.isA(proxy, "xdg_toplevel")) {
        state.top_level = proxy;
        state.host_configure = .{ .call = @ptrCast(listener[0]), .data = data };
        // The library keeps the address.
        state.host_close = @ptrCast(listener[1]);
        top_level_events = .{ wayland.listener(&onConfigure), wayland.listener(&onClose) };
        const status = real_add_listener(proxy, &top_level_events, data);
        wayland.completeTopLevel(proxy);
        wayland.setAppId(proxy, "reticle");
        askForTitleBar();
        return status;
    }
    if (wayland.isA(proxy, "xdg_surface")) {
        state.host_surface_configure = @ptrCast(listener[0]);
        return real_add_listener(proxy, &window_events, data);
    }
    if (wayland.isA(proxy, "wl_data_device")) {
        @memcpy(&data_device_events, listener[0..data_device_events.len]);
        state.host_selection = @ptrCast(listener[5]);
        data_device_events[5] = wayland.listener(&onSelection);
        return real_add_listener(proxy, &data_device_events, data);
    }
    if (wayland.isA(proxy, "wl_buffer")) return addShared(&state.host_release, &buffer_events, proxy, listener, data);
    if (wayland.isA(proxy, "wl_callback")) return addShared(&state.host_frame_done, &frame_events, proxy, listener, data);
    // The host is done with these as soon as it has heard them.
    const is_known = for ([_][]const u8{ "wl_seat", "xdg_wm_base", "wl_data_offer", "wl_data_source" }) |name| {
        if (wayland.isA(proxy, name)) break true;
    } else false;
    if (!is_known) state.is_host_known = false;
    return real_add_listener(proxy, listener, data);
}

/// The host has one function for all of its buffers, and one for all of its frames. `slot` keeps it, and `own`
/// calls it. Another one goes to the library as it is, since objects that are still there need the first.
fn addShared(slot: anytype, own: [*]const wayland.Listener, proxy: *Proxy, listener: [*]const wayland.Listener, data: ?*anyopaque) c_int {
    const call: @TypeOf(slot.*.?) = @ptrCast(listener[0]);
    if (slot.*) |first| if (first != call) {
        state.is_host_known = false;
        return real_add_listener(proxy, listener, data);
    };
    const status = real_add_listener(proxy, own, data);
    if (status == 0) slot.* = call;
    return status;
}

// ---- What the host has to go on for, besides `onKeyboardEnter` and `onKeyboardLeave`.

const window_events = [_]wayland.Listener{wayland.listener(&onSurfaceConfigure)};
/// data_offer, enter, leave, motion, drop, selection
var data_device_events: [6]wayland.Listener = undefined;
const buffer_events = [_]wayland.Listener{wayland.listener(&onRelease)};
const frame_events = [_]wayland.Listener{wayland.listener(&onFrameDone)};

/// The compositor takes no frame of a new size before this.
fn onSurfaceConfigure(data: ?*anyopaque, proxy: *Proxy, serial: u32) callconv(.c) void {
    state.is_due = true;
    state.host_surface_configure(data, proxy, serial);
}

fn onClose(data: ?*anyopaque, proxy: *Proxy) callconv(.c) void {
    state.is_due = true;
    state.host_close(data, proxy);
}

/// The host reads the new clipboard a little at a time, between its waits.
fn onSelection(data: ?*anyopaque, proxy: *Proxy, offer: ?*Proxy) callconv(.c) void {
    state.is_due = true;
    state.host_selection(data, proxy, offer);
}

/// The host puts a frame off while the compositor has all of its buffers. It may free this one here.
fn onRelease(data: ?*anyopaque, proxy: *Proxy) callconv(.c) void {
    state.is_due = true;
    state.host_release.?(data, proxy);
}

/// The host puts a frame off until the screen has shown the last one. It destroys the callback here.
fn onFrameDone(data: ?*anyopaque, proxy: *Proxy, time: u32) callconv(.c) void {
    state.is_due = true;
    state.host_frame_done.?(data, proxy, time);
}

// ---- Outputs, their scale, and who draws the title bar.

const registry_events = [_]wayland.Listener{ wayland.listener(&onGlobal), wayland.listener(&onGlobalGone) };
const output_events = [_]wayland.Listener{
    wayland.listener(&onOutputGeometry),
    wayland.listener(&onOutputMode),
    wayland.listener(&onOutputDone),
    wayland.listener(&onOutputScale),
};
const surface_events = [_]wayland.Listener{ wayland.listener(&onSurfaceEnter), wayland.listener(&onSurfaceLeave) };
const decoration_events = [_]wayland.Listener{wayland.listener(&onDecoration)};

fn onGlobal(_: ?*anyopaque, registry: *Proxy, name: u32, interface: [*:0]const u8, version: u32) callconv(.c) void {
    const kind = std.mem.span(interface);
    if (std.mem.eql(u8, kind, "wl_output") and version >= 2) {
        const free = for (&state.outputs) |*output| {
            if (output.proxy == null) break output;
        } else return;
        free.* = .{ .proxy = wayland.bind(registry, name, wayland.api.output, 2) };
        if (free.proxy) |proxy| _ = real_add_listener(proxy, &output_events, null);
    } else if (std.mem.eql(u8, kind, "zxdg_decoration_manager_v1")) {
        state.decoration_manager = wayland.bind(registry, name, &wayland.decoration_manager, 1);
    } else if (std.mem.eql(u8, kind, "wl_shm")) {
        state.pointer.images.memory = wayland.bind(registry, name, wayland.api.shm, 1);
    } else if (std.mem.eql(u8, kind, "wl_compositor") and version >= 3) {
        state.pointer.images.compositor = wayland.bind(registry, name, wayland.api.compositor, 3);
    }
}

fn onGlobalGone(_: ?*anyopaque, _: *Proxy, _: u32) callconv(.c) void {}

fn onOutputGeometry(_: ?*anyopaque, _: *Proxy, _: i32, _: i32, _: i32, _: i32, _: i32, _: ?[*:0]const u8, _: ?[*:0]const u8, _: i32) callconv(.c) void {}
fn onOutputMode(_: ?*anyopaque, _: *Proxy, _: u32, _: i32, _: i32, _: i32) callconv(.c) void {}

fn onOutputDone(_: ?*anyopaque, _: *Proxy) callconv(.c) void {
    updateScale();
}

fn onOutputScale(_: ?*anyopaque, proxy: *Proxy, scale: i32) callconv(.c) void {
    for (&state.outputs) |*output| if (output.proxy == proxy) {
        output.scale = std.math.clamp(scale, 1, max_scale);
    };
}

fn onSurfaceEnter(_: ?*anyopaque, _: *Proxy, entered: ?*Proxy) callconv(.c) void {
    noteOutput(entered, true);
}

fn onSurfaceLeave(_: ?*anyopaque, _: *Proxy, left: ?*Proxy) callconv(.c) void {
    noteOutput(left, false);
}

fn noteOutput(proxy: ?*Proxy, has_window: bool) void {
    for (&state.outputs) |*output| if (proxy != null and output.proxy == proxy) {
        output.has_window = has_window;
    };
    updateScale();
}

/// The largest of the outputs that show the window. Before one does, of all.
fn updateScale() void {
    var best: i32 = 0;
    for (state.outputs) |output| if (output.has_window) {
        best = @max(best, output.scale);
    };
    if (best == 0) for (state.outputs) |output| if (output.proxy != null) {
        best = @max(best, output.scale);
    };
    // An exact window has the pixels that it asked for.
    if (best == 0 or best == state.scale or state.config.is_exact) return;
    const target = state.screen_surface orelse return;
    if (real_get_version(target) < 3) return;
    state.scale = best;
    // Both take effect with the next picture, which has the new size.
    state.is_due = true;
    wayland.setBufferScale(target, best);
    resizeHost();
}

/// Burin's host makes pictures of the size that it gets here, so it gets pixels.
fn resizeHost() void {
    const host = state.host_configure orelse return;
    var none: wayland.Array = .{ .size = 0, .allocated = 0, .data = null };
    host.call(host.data, state.top_level.?, state.size[0] * state.scale, state.size[1] * state.scale, &none);
}

fn onConfigure(_: ?*anyopaque, _: *Proxy, width: i32, height: i32, states: *wayland.Array) callconv(.c) void {
    // Zero leaves the size to the window.
    if (width > 0 and height > 0) state.size = .{ width, height };
    state.is_maximized = false;
    // xdg_toplevel.state: maximized, fullscreen
    for (states.words()) |word| if (word == 1 or word == 2) {
        state.is_maximized = true;
    };
    updateScale();
    resizeHost();
}

fn askForTitleBar() void {
    state.needs_controls.store(true, .release);
    const manager = state.decoration_manager orelse return;
    state.decoration = wayland.decorationOf(manager, state.top_level.?) orelse return;
    _ = real_add_listener(state.decoration.?, &decoration_events, null);
    wayland.preferServerDecoration(state.decoration.?);
}

fn onDecoration(_: ?*anyopaque, _: *Proxy, mode: u32) callconv(.c) void {
    // server_side
    state.needs_controls.store(mode != 2, .release);
}

// ---- The pointer.

const pointer_events = [_]wayland.Listener{
    wayland.listener(&onPointerEnter),
    wayland.listener(&onPointerLeave),
    wayland.listener(&onPointerMotion),
    wayland.listener(&onPointerButton),
    wayland.listener(&onPointerAxis),
    wayland.listener(&onPointerFrame),
    wayland.listener(&onPointerAxisSource),
    wayland.listener(&onPointerAxisStop),
    wayland.listener(&onPointerAxisDiscrete),
};

fn onPointerEnter(data: ?*anyopaque, proxy: *Proxy, serial: u32, on: ?*Proxy, x: i32, y: i32) callconv(.c) void {
    state.pointer.enter_serial = serial;
    state.pointer.is_resizing = false;
    // The compositor leaves the shape to whoever the pointer enters.
    state.pointer.shape = null;
    const call: *const @TypeOf(onPointerEnter) = @ptrCast(state.pointer.listener[0]);
    call(data, proxy, serial, on, x, y);
    showCursor();
}

fn onPointerLeave(data: ?*anyopaque, proxy: *Proxy, serial: u32, on: ?*Proxy) callconv(.c) void {
    const call: *const @TypeOf(onPointerLeave) = @ptrCast(state.pointer.listener[1]);
    call(data, proxy, serial, on);
}

fn onPointerMotion(data: ?*anyopaque, proxy: *Proxy, time: u32, x: i32, y: i32) callconv(.c) void {
    const call: *const @TypeOf(onPointerMotion) = @ptrCast(state.pointer.listener[2]);
    call(data, proxy, time, x, y);
    showCursor();
}

fn onPointerButton(data: ?*anyopaque, proxy: *Proxy, serial: u32, time: u32, button: u32, is_down: u32) callconv(.c) void {
    const pointer = &state.pointer;
    if (is_down == 1) pointer.press_serial = serial;
    // BTN_SIDE and BTN_EXTRA, BTN_FORWARD and BTN_BACK. The host would call them the left button.
    const side: ?u8 = switch (button) {
        0x113, 0x116 => keys.vk.browser_back,
        0x114, 0x115 => keys.vk.browser_forward,
        else => null,
    };
    if (side) |vk| {
        const key: keys.Key = .{ .vk = vk };
        return state.emit(if (is_down == 1) .{ .key_down = key } else .{ .key_up = key });
    }
    if (button == 0x110) {
        if (is_down == 0 and pointer.is_resizing) {
            pointer.is_resizing = false;
            return;
        }
        const edges = resizeEdges();
        if (is_down == 1 and edges != 0) if (state.seat) |seat| {
            pointer.is_resizing = wayland.resize(state.top_level.?, seat, serial, edges);
            if (pointer.is_resizing) return;
        };
    }
    const call: *const @TypeOf(onPointerButton) = @ptrCast(pointer.listener[3]);
    call(data, proxy, serial, time, button, is_down);
}

/// xdg_toplevel.resize_edge: top 1, bottom 2, left 4, right 8, and their sums for corners.
fn resizeEdges() u32 {
    if (!needsControls() or state.is_maximized or state.top_level == null) return 0;
    const x, const y = .{ state.pointer.x, state.pointer.y };
    const right: f32 = @floatFromInt(state.size[0] - edge);
    const bottom: f32 = @floatFromInt(state.size[1] - edge);
    const across: u32 = if (x < edge) 4 else if (x >= right) 8 else 0;
    const down: u32 = if (y < edge) 1 else if (y >= bottom) 2 else 0;
    return across + down;
}

/// The host would lose what kind of device it is, so this one is not told.
fn onPointerAxis(_: ?*anyopaque, proxy: *Proxy, _: u32, axis: u32, value: i32) callconv(.c) void {
    if (axis > 1) return;
    state.pointer.distance[axis] += @as(f32, @floatFromInt(value)) / 256;
    // Older ones do not say where a frame ends.
    if (real_get_version(proxy) < 5) scroll();
}

fn onPointerFrame(_: ?*anyopaque, _: *Proxy) callconv(.c) void {
    scroll();
}

fn onPointerAxisSource(_: ?*anyopaque, _: *Proxy, _: u32) callconv(.c) void {}
fn onPointerAxisStop(_: ?*anyopaque, _: *Proxy, _: u32, _: u32) callconv(.c) void {}

fn onPointerAxisDiscrete(_: ?*anyopaque, _: *Proxy, axis: u32, steps: i32) callconv(.c) void {
    if (axis <= 1) state.pointer.steps[axis] += steps;
}

fn scroll() void {
    const pointer = &state.pointer;
    const down, const across = pointer.distance;
    const steps = pointer.steps;
    if (down == 0 and across == 0 and steps[0] == 0 and steps[1] == 0) return;
    pointer.distance = .{ 0, 0 };
    pointer.steps = .{ 0, 0 };
    var turn: keys.Turn = .{ .at = state.here(), .modifiers = keys.modifiersFrom(state.keyboard.modifiers) };
    if (steps[0] != 0 or steps[1] != 0) {
        turn.notches = @floatFromInt(-steps[0]);
        turn.across = @floatFromInt(steps[1]);
    } else {
        const by: f32 = @floatFromInt(state.scale);
        turn.exact = .{ across * by, down * by };
    }
    state.emit(.{ .wheel = turn });
}

fn showCursor() void {
    const pointer = &state.pointer;
    const proxy = pointer.proxy orelse return;
    const shape: [:0]const u8 = switch (resizeEdges()) {
        1 => "top_side",
        2 => "bottom_side",
        4 => "left_side",
        8 => "right_side",
        5 => "top_left_corner",
        6 => "bottom_left_corner",
        9 => "top_right_corner",
        10 => "bottom_right_corner",
        else => switch (pointer.wanted) {
            .arrow => "left_ptr",
            .hand => "hand2",
            .text => "xterm",
        },
    };
    if (pointer.shape) |shown| if (std.mem.eql(u8, shown, shape)) return;
    pointer.images.show(proxy, pointer.enter_serial, shape, state.scale);
    pointer.shape = shape;
}

// ---- The keyboard.

const keyboard_events = [_]wayland.Listener{
    wayland.listener(&onKeymap),
    wayland.listener(&onKeyboardEnter),
    wayland.listener(&onKeyboardLeave),
    wayland.listener(&onKey),
    wayland.listener(&onModifiers),
    wayland.listener(&onRepeatInfo),
};

fn onKeymap(data: ?*anyopaque, proxy: *Proxy, format: u32, file: c_int, size: u32) callconv(.c) void {
    const call: *const @TypeOf(onKeymap) = @ptrCast(state.keyboard.listener[0]);
    call(data, proxy, format, file, size);
}

fn onKeyboardEnter(data: ?*anyopaque, proxy: *Proxy, serial: u32, on: ?*Proxy, held: *wayland.Array) callconv(.c) void {
    state.is_due = true;
    const call: *const @TypeOf(onKeyboardEnter) = @ptrCast(state.keyboard.listener[1]);
    call(data, proxy, serial, on, held);
}

fn onKeyboardLeave(data: ?*anyopaque, proxy: *Proxy, serial: u32, on: ?*Proxy) callconv(.c) void {
    state.is_due = true;
    state.keyboard.held = null;
    state.keyboard.down = @splat(0);
    const call: *const @TypeOf(onKeyboardLeave) = @ptrCast(state.keyboard.listener[2]);
    call(data, proxy, serial, on);
}

fn onKey(data: ?*anyopaque, proxy: *Proxy, serial: u32, time: u32, code: u32, is_down: u32) callconv(.c) void {
    const keyboard = &state.keyboard;
    keyboard.code = code;
    keyboard.pressed = null;
    const call: *const @TypeOf(onKey) = @ptrCast(keyboard.listener[3]);
    // This calls onInput for the key and for what it types.
    call(data, proxy, serial, time, code, is_down);
    if (is_down != 1) {
        if (keyboard.held) |held| if (held.code == code) {
            keyboard.held = null;
        };
        return;
    }
    const pressed = keyboard.pressed orelse return;
    keyboard.pressed = null;
    if (!keys.isModifier(pressed.key.vk)) keyboard.held = if (keyboard.rate > 0)
        .{ .code = code, .what = pressed, .due_ms = nowMs() +% @as(u32, @intCast(@max(keyboard.delay_ms, 0))) }
    else
        null;
    emitPressed(&pressed);
}

fn onModifiers(data: ?*anyopaque, proxy: *Proxy, serial: u32, down: u32, latched: u32, locked: u32, group: u32) callconv(.c) void {
    const now = down | latched;
    // Shift, Control, Mod1 and Mod4 of every XKB layout, in Burin's bits.
    state.keyboard.modifiers = @intCast((now & 1) | (now >> 2 & 1) << 1 | (now >> 3 & 1) << 2 | (now >> 6 & 1) << 3);
    // With other modifiers it would be another key.
    if (state.keyboard.held) |held| if (!std.meta.eql(held.what.key.modifiers, keys.modifiersFrom(state.keyboard.modifiers))) {
        state.keyboard.held = null;
    };
    const call: *const @TypeOf(onModifiers) = @ptrCast(state.keyboard.listener[4]);
    call(data, proxy, serial, down, latched, locked, group);
}

fn onRepeatInfo(data: ?*anyopaque, proxy: *Proxy, rate: i32, delay_ms: i32) callconv(.c) void {
    state.keyboard.rate = rate;
    state.keyboard.delay_ms = delay_ms;
    const call: *const @TypeOf(onRepeatInfo) = @ptrCast(state.keyboard.listener[5]);
    call(data, proxy, rate, delay_ms);
}

// ---- Checks of the waits, with a library and a host that are made up.

const testing = std.testing;

const fake = struct {
    const Object = struct {
        class: [*:0]const u8,
        listener: [*]const wayland.Listener = undefined,
        data: ?*anyopaque = null,
        is_alive: bool = true,

        fn proxy(self: *Object) *Proxy {
            return @ptrCast(self);
        }

        fn of(made: *Proxy) *Object {
            return @ptrCast(@alignCast(made));
        }
    };
    const Event = union(enum) { move: *Object, release: *Object, done: *Object };
    /// What the host keeps of a buffer or a frame.
    const Kept = struct { object: *Object, calls: u32 = 0, other_calls: u32 = 0, time: u32 = 0 };

    var display: Object = .{ .class = "wl_display" };
    var events: []const Event = &.{};
    var moves: u32 = 0;
    /// What the library says to a new listener.
    var add_status: c_int = 0;

    fn start() void {
        state = .{ .config = undefined, .handler = &handler, .errands = undefined, .wake_fd = -1, .size = .{ 800, 600 } };
        state.display = display.proxy();
        real_add_listener = &keepListener;
        wayland.api.get_class = &classOf;
        wayland.api.get_fd = &noFile;
        wayland.api.dispatch_pending = &next;
        moves = 0;
        add_status = 0;
    }

    /// How many of these events one wait of the host takes.
    fn wait(script: []const Event) usize {
        events = script;
        _ = dispatch(display.proxy());
        return script.len - events.len;
    }

    fn keepListener(made: *Proxy, listener: [*]const wayland.Listener, data: ?*anyopaque) callconv(.c) c_int {
        if (add_status != 0) return add_status;
        const object: *Object = .of(made);
        object.listener = listener;
        object.data = data;
        return 0;
    }

    fn classOf(made: *Proxy) callconv(.c) [*:0]const u8 {
        return Object.of(made).class;
    }

    fn noFile(_: *Proxy) callconv(.c) c_int {
        return -1;
    }

    fn next(_: *Proxy) callconv(.c) c_int {
        // Less than none ends any wait.
        if (events.len == 0) return -1;
        const event = events[0];
        events = events[1..];
        switch (event) {
            .move => |object| {
                const call: *const @TypeOf(onPointerMotion) = @ptrCast(object.listener[2]);
                call(object.data, object.proxy(), 0, 0, 0);
            },
            .release => |object| {
                const call: *const @TypeOf(onRelease) = @ptrCast(object.listener[0]);
                call(object.data, object.proxy());
            },
            .done => |object| {
                const call: *const @TypeOf(onFrameDone) = @ptrCast(object.listener[0]);
                call(object.data, object.proxy(), 42);
            },
        }
        return 1;
    }

    fn hostMotion(_: ?*anyopaque, _: *Proxy, _: u32, _: i32, _: i32) callconv(.c) void {
        moves += 1;
    }

    /// As the real one does with a buffer of an old size: neither it nor what the host kept is there afterwards.
    fn hostRelease(data: ?*anyopaque, made: *Proxy) callconv(.c) void {
        end(data, made, 0);
    }

    fn hostFrameDone(data: ?*anyopaque, made: *Proxy, time: u32) callconv(.c) void {
        end(data, made, time);
    }

    fn end(data: ?*anyopaque, made: *Proxy, time: u32) void {
        const kept: *Kept = @ptrCast(@alignCast(data.?));
        std.debug.assert(kept.object == Object.of(made) and kept.object.is_alive);
        kept.calls += 1;
        kept.time = time;
        kept.object.* = .{ .class = "destroyed", .is_alive = false };
    }

    fn otherRelease(data: ?*anyopaque, _: *Proxy) callconv(.c) void {
        const kept: *Kept = @ptrCast(@alignCast(data.?));
        kept.other_calls += 1;
    }

    fn otherFrameDone(data: ?*anyopaque, _: *Proxy, time: u32) callconv(.c) void {
        const kept: *Kept = @ptrCast(@alignCast(data.?));
        kept.other_calls += 1;
        kept.time = time;
    }

    const pointer_listener: [9]wayland.Listener = .{ null, null, wayland.listener(&hostMotion) } ++ @as([6]wayland.Listener, @splat(null));
    const release_listener = [_]wayland.Listener{wayland.listener(&hostRelease)};
    const done_listener = [_]wayland.Listener{wayland.listener(&hostFrameDone)};
    const other_release_listener = [_]wayland.Listener{wayland.listener(&otherRelease)};
    const other_done_listener = [_]wayland.Listener{wayland.listener(&otherFrameDone)};

    const handler: platform.Handler = .{ .ctx = @ptrCast(@constCast(&release_listener)), .frame = &paint, .input = &ignoreInput, .fail = &ignoreFailure };
    fn paint(_: *anyopaque, _: platform.Frame) void {}
    fn ignoreInput(_: *anyopaque, _: platform.Input) void {}
    fn ignoreFailure(_: *anyopaque, _: anyerror) void {}

    // Burin's host is not in the checks. These are what `runErrands` needs of it.
    fn destroyWindow(_: u32) callconv(.c) c_int {
        return 0;
    }
    fn setClipboard(_: ?[*]const u8, _: usize) callconv(.c) c_int {
        return 0;
    }
    fn getClipboard(_: [*]u8, _: usize) callconv(.c) usize {
        return 0;
    }
};

comptime {
    if (@import("builtin").is_test) {
        @export(&fake.destroyWindow, .{ .name = "burin_linux_destroy_surface_window" });
        @export(&fake.setClipboard, .{ .name = "burin_linux_set_clipboard_utf8" });
        @export(&fake.getClipboard, .{ .name = "burin_linux_get_clipboard_utf8" });
    }
}

test "a buffer that is free and a frame that was shown end the wait, and moves of the pointer do not" {
    fake.start();
    var pointer: fake.Object = .{ .class = "wl_pointer" };
    var buffers: [2]fake.Object = @splat(.{ .class = "wl_buffer" });
    var frame: fake.Object = .{ .class = "wl_callback" };
    var kept = [_]fake.Kept{ .{ .object = &buffers[0] }, .{ .object = &buffers[1] }, .{ .object = &frame } };
    try testing.expectEqual(0, addListener(pointer.proxy(), &fake.pointer_listener, null));
    for (&buffers, kept[0..2]) |*buffer, *of| try testing.expectEqual(0, addListener(buffer.proxy(), &fake.release_listener, of));
    try testing.expectEqual(0, addListener(frame.proxy(), &fake.done_listener, &kept[2]));
    try testing.expect(state.is_host_known);

    const move: fake.Event = .{ .move = &pointer };
    try testing.expectEqual(3, fake.wait(&.{ move, move, .{ .release = &buffers[1] }, move }));
    try testing.expectEqual(1, kept[1].calls);
    try testing.expectEqual(0, kept[0].calls);
    try testing.expectEqual(2, fake.moves);

    try testing.expectEqual(2, fake.wait(&.{ move, .{ .done = &frame }, move }));
    try testing.expectEqual(1, kept[2].calls);
    try testing.expectEqual(42, kept[2].time);
    try testing.expect(!frame.is_alive);

    // Neither leaves anything behind that would end the next one.
    try testing.expectEqual(3, fake.wait(&.{ move, move, move }));
    try testing.expect(state.is_host_known);

    // A second function for buffers gets its own, and the first keeps the buffer that it had.
    var other: fake.Object = .{ .class = "wl_buffer" };
    var kept_other: fake.Kept = .{ .object = &other };
    try testing.expectEqual(0, addListener(other.proxy(), &fake.other_release_listener, &kept_other));
    try testing.expect(!state.is_host_known);
    try testing.expectEqual(1, fake.wait(&.{ .{ .release = &buffers[0] }, move }));
    try testing.expectEqual(1, kept[0].calls);
    try testing.expectEqual(0, kept[0].other_calls);
    try testing.expectEqual(0, kept_other.other_calls);
    try testing.expectEqual(1, fake.wait(&.{ .{ .release = &other }, move }));
    try testing.expectEqual(0, kept_other.calls);
    try testing.expectEqual(1, kept_other.other_calls);
}

test "a second function for frames leaves the first its frame" {
    fake.start();
    var frames: [2]fake.Object = @splat(.{ .class = "wl_callback" });
    var kept = [_]fake.Kept{ .{ .object = &frames[0] }, .{ .object = &frames[1] } };
    try testing.expectEqual(0, addListener(frames[0].proxy(), &fake.done_listener, &kept[0]));
    try testing.expect(state.is_host_known);
    try testing.expectEqual(0, addListener(frames[1].proxy(), &fake.other_done_listener, &kept[1]));
    try testing.expect(!state.is_host_known);

    try testing.expectEqual(1, fake.wait(&.{ .{ .done = &frames[0] }, .{ .done = &frames[1] } }));
    try testing.expectEqual(1, kept[0].calls);
    try testing.expectEqual(0, kept[1].other_calls);
    try testing.expectEqual(1, fake.wait(&.{.{ .done = &frames[1] }}));
    try testing.expectEqual(0, kept[1].calls);
    try testing.expectEqual(1, kept[1].other_calls);
    try testing.expectEqual(0, kept[0].other_calls);
}

test "a listener that the library refuses is not kept" {
    fake.start();
    var buffer: fake.Object = .{ .class = "wl_buffer" };
    var kept: fake.Kept = .{ .object = &buffer };
    fake.add_status = -1;
    try testing.expectEqual(-1, addListener(buffer.proxy(), &fake.other_release_listener, &kept));
    try testing.expectEqual(null, state.host_release);

    fake.add_status = 0;
    try testing.expectEqual(0, addListener(buffer.proxy(), &fake.release_listener, &kept));
    try testing.expect(state.is_host_known);
    try testing.expectEqual(1, fake.wait(&.{.{ .release = &buffer }}));
    try testing.expectEqual(1, kept.calls);
}

test "a frame that the host put off does not shorten the waits after it" {
    fake.start();
    var pointer: fake.Object = .{ .class = "wl_pointer" };
    try testing.expectEqual(0, addListener(pointer.proxy(), &fake.pointer_listener, null));
    const move: fake.Event = .{ .move = &pointer };

    // Until its time has come, the host looks at the clock after each event.
    _ = getFd(fake.display.proxy());
    try testing.expectEqual(1, fake.wait(&.{ move, move, move }));
    // Then it paints, without another event.
    _ = getFd(fake.display.proxy());
    var pixels: [1]platform.Pixel = undefined;
    onFrame(null, unix.surface, &pixels, 1, 1, 1, 1, 0);
    try testing.expectEqual(3, fake.wait(&.{ move, move, move }));
}

test "an object that is not known here ends every wait" {
    fake.start();
    var pointer: fake.Object = .{ .class = "wl_pointer" };
    var other: fake.Object = .{ .class = "wl_touch" };
    try testing.expectEqual(0, addListener(pointer.proxy(), &fake.pointer_listener, null));
    try testing.expectEqual(0, addListener(other.proxy(), &fake.done_listener, null));
    try testing.expect(!state.is_host_known);
    try testing.expectEqual(1, fake.wait(&.{ .{ .move = &pointer }, .{ .move = &pointer } }));
}
