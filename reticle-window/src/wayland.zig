//! The part of `libwayland-client`, `libwayland-cursor` and two protocols that `platform_linux.zig` needs
//! beside Burin's host. Both libraries are loaded when the program runs.
const std = @import("std");

/// Any object of the protocol, also the display.
pub const Proxy = opaque {};
pub const Listener = ?*const anyopaque;
pub const Array = extern struct {
    size: usize,
    allocated: usize,
    data: ?*anyopaque,

    pub fn words(self: *const Array) []const u32 {
        const first: [*]const u32 = @ptrCast(@alignCast(self.data orelse return &.{}));
        return first[0 .. self.size / 4];
    }
};

const Message = extern struct { name: [*:0]const u8, signature: [*:0]const u8, types: [*]const ?*const Interface };
pub const Interface = extern struct {
    name: [*:0]const u8,
    version: c_int,
    method_count: c_int,
    methods: ?[*]const Message,
    event_count: c_int,
    events: ?[*]const Message,
};

pub const AddListener = fn (*Proxy, [*]const Listener, ?*anyopaque) callconv(.c) c_int;
pub const GetVersion = fn (*Proxy) callconv(.c) u32;
pub const Configure = fn (?*anyopaque, *Proxy, i32, i32, *Array) callconv(.c) void;
const Marshal = fn (*Proxy, u32, ?*const Interface, u32, u32, ...) callconv(.c) ?*Proxy;

const Api = struct {
    marshal: *const Marshal,
    get_class: *const fn (*Proxy) callconv(.c) [*:0]const u8,
    get_version: *const GetVersion,
    dispatch_pending: *const fn (*Proxy) callconv(.c) c_int,
    get_fd: *const fn (*Proxy) callconv(.c) c_int,
    flush: *const fn (*Proxy) callconv(.c) c_int,
    registry: *const Interface,
    compositor: *const Interface,
    surface: *const Interface,
    shm: *const Interface,
    output: *const Interface,
};

/// Set by `load`.
pub var api: Api = undefined;

/// False when the library lacks something.
pub fn load(library: ?*anyopaque) bool {
    inline for (.{
        .{ "marshal", "wl_proxy_marshal_flags" },
        .{ "get_class", "wl_proxy_get_class" },
        .{ "get_version", "wl_proxy_get_version" },
        .{ "dispatch_pending", "wl_display_dispatch_pending" },
        .{ "get_fd", "wl_display_get_fd" },
        .{ "flush", "wl_display_flush" },
        .{ "registry", "wl_registry_interface" },
        .{ "compositor", "wl_compositor_interface" },
        .{ "surface", "wl_surface_interface" },
        .{ "shm", "wl_shm_interface" },
        .{ "output", "wl_output_interface" },
    }) |entry| {
        const found = std.c.dlsym(library, entry[1]) orelse return false;
        @field(api, entry[0]) = @ptrCast(@alignCast(found));
    }
    return true;
}

pub fn listener(function: anytype) Listener {
    return @ptrCast(function);
}

pub fn isA(proxy: *Proxy, name: []const u8) bool {
    return std.mem.eql(u8, std.mem.span(api.get_class(proxy)), name);
}

pub fn registryOf(display: *Proxy) ?*Proxy {
    const registry = api.marshal(display, 1, api.registry, api.get_version(display), 0, @as(?*Proxy, null)) orelse return null;
    // libwayland keeps the interface of an object at its start, behind no function. That is so if it is
    // where a known one was put.
    const start: *const *const Interface = @ptrCast(@alignCast(registry));
    is_layout_known = start.* == api.registry;
    return registry;
}

pub fn bind(registry: *Proxy, name: u32, interface: *const Interface, version: u32) ?*Proxy {
    return api.marshal(registry, 0, interface, version, 0, name, interface.name, version, @as(?*Proxy, null));
}

pub fn setBufferScale(surface: *Proxy, scale: i32) void {
    _ = api.marshal(surface, 8, null, api.get_version(surface), 0, scale);
}

// ---- xdg-shell. Burin's host describes a window without the requests to move, resize, maximize and
// minimize it, and an object can only be sent what its interface has.

const no_types: [8]?*const Interface = @splat(null);

fn message(name: [*:0]const u8, signature: [*:0]const u8) Message {
    return .{ .name = name, .signature = signature, .types = &no_types };
}

const top_level_requests = [_]Message{
    message("destroy", ""),
    message("set_parent", "?o"),
    message("set_title", "s"),
    message("set_app_id", "s"),
    message("show_window_menu", "ouii"),
    message("move", "ou"),
    message("resize", "ouu"),
    message("set_max_size", "ii"),
    message("set_min_size", "ii"),
    message("set_maximized", ""),
    message("unset_maximized", ""),
    message("set_fullscreen", "?o"),
    message("unset_fullscreen", ""),
    message("set_minimized", ""),
};
const top_level_events = [_]Message{ message("configure", "iia"), message("close", "") };
/// Version 1, which is the one that the host asks for.
const top_level: Interface = .{
    .name = "xdg_toplevel",
    .version = 1,
    .method_count = top_level_requests.len,
    .methods = &top_level_requests,
    .event_count = top_level_events.len,
    .events = &top_level_events,
};

var is_layout_known = false;
var is_complete = false;

/// Gives the window the whole interface. Without that it cannot be moved, resized and so on from here.
pub fn completeTopLevel(window: *Proxy) void {
    is_complete = is_layout_known;
    if (!is_complete) return;
    const start: **const Interface = @ptrCast(@alignCast(window));
    start.* = &top_level;
    // So small that the window can always be found, and large enough for its controls.
    send(window, 8, .{ @as(i32, 360), @as(i32, 240) });
}

fn send(window: *Proxy, request: u32, arguments: anytype) void {
    _ = @call(.auto, api.marshal, .{ window, request, @as(?*const Interface, null), api.get_version(window), @as(u32, 0) } ++ arguments);
}

pub fn setTitle(window: *Proxy, title: [*:0]const u8) void {
    send(window, 2, .{title});
}

pub fn setAppId(window: *Proxy, name: [*:0]const u8) void {
    send(window, 3, .{name});
}

pub fn move(window: *Proxy, seat: *Proxy, serial: u32) void {
    if (is_complete) send(window, 5, .{ seat, serial });
}

/// Whether the window can be resized.
pub fn resize(window: *Proxy, seat: *Proxy, serial: u32, edges: u32) bool {
    if (is_complete) send(window, 6, .{ seat, serial, edges });
    return is_complete;
}

pub fn maximize(window: *Proxy, is_maximized: bool) void {
    if (is_complete) send(window, if (is_maximized) 9 else 10, .{});
}

pub fn minimize(window: *Proxy) void {
    if (is_complete) send(window, 13, .{});
}

// ---- xdg-decoration: a title bar from the compositor.

const decoration_requests = [_]Message{ message("destroy", ""), message("set_mode", "u"), message("unset_mode", "") };
const decoration_events = [_]Message{message("configure", "u")};
const decoration: Interface = .{
    .name = "zxdg_toplevel_decoration_v1",
    .version = 1,
    .method_count = decoration_requests.len,
    .methods = &decoration_requests,
    .event_count = decoration_events.len,
    .events = &decoration_events,
};
const decoration_types = [_]?*const Interface{ &decoration, null };
const manager_requests = [_]Message{
    message("destroy", ""),
    .{ .name = "get_toplevel_decoration", .signature = "no", .types = &decoration_types },
};
pub const decoration_manager: Interface = .{
    .name = "zxdg_decoration_manager_v1",
    .version = 1,
    .method_count = manager_requests.len,
    .methods = &manager_requests,
    .event_count = 0,
    .events = null,
};

pub fn decorationOf(manager: *Proxy, window: *Proxy) ?*Proxy {
    return api.marshal(manager, 1, &decoration, 1, 0, @as(?*Proxy, null), window);
}

pub fn preferServerDecoration(of: *Proxy) void {
    _ = api.marshal(of, 1, null, 1, 0, @as(u32, 2));
}

// ---- The pointer's shape.

const Image = extern struct { width: u32, height: u32, hot_x: u32, hot_y: u32, delay_ms: u32 };
const Shape = extern struct { count: c_uint, images: [*]const *Image, name: [*:0]const u8 };
const CursorApi = struct {
    load: *const fn (?[*:0]const u8, c_int, *Proxy) callconv(.c) ?*anyopaque,
    get: *const fn (*anyopaque, [*:0]const u8) callconv(.c) ?*const Shape,
    buffer: *const fn (*Image) callconv(.c) ?*Proxy,
};

/// The shapes of the theme that the desktop uses.
pub const Cursors = struct {
    memory: ?*Proxy = null,
    compositor: ?*Proxy = null,
    surface: ?*Proxy = null,
    functions: ?CursorApi = null,
    is_missing: bool = false,
    /// One theme per scale.
    themes: [5]?*anyopaque = @splat(null),

    /// Leaves the pointer as it is when the system has no such shape.
    pub fn show(self: *Cursors, pointer: *Proxy, serial: u32, name: [:0]const u8, scale: i32) void {
        const surface = self.surface orelse blk: {
            const compositor = self.compositor orelse return;
            self.surface = api.marshal(compositor, 0, api.surface, api.get_version(compositor), 0, @as(?*Proxy, null)) orelse return;
            break :blk self.surface.?;
        };
        const functions = self.functions orelse self.find() orelse return;
        const theme = self.themes[@intCast(scale)] orelse blk: {
            const loaded = functions.load(std.c.getenv("XCURSOR_THEME"), size() * scale, self.memory orelse return) orelse return;
            self.themes[@intCast(scale)] = loaded;
            break :blk loaded;
        };
        const shape = functions.get(theme, name) orelse functions.get(theme, "left_ptr") orelse functions.get(theme, "default") orelse return;
        if (shape.count == 0) return;
        const image = shape.images[0];
        const buffer = functions.buffer(image) orelse return;
        // A theme may have no image of just this size, and a surface has to be a multiple of its scale.
        const fits = image.width % @as(u32, @intCast(scale)) == 0 and image.height % @as(u32, @intCast(scale)) == 0;
        const by: u32 = if (fits) @intCast(scale) else 1;
        // wl_pointer.set_cursor
        _ = api.marshal(pointer, 0, null, api.get_version(pointer), 0, serial, surface, @as(i32, @intCast(image.hot_x / by)), @as(i32, @intCast(image.hot_y / by)));
        setBufferScale(surface, @intCast(by));
        // attach, damage, commit
        _ = api.marshal(surface, 1, null, api.get_version(surface), 0, buffer, @as(i32, 0), @as(i32, 0));
        _ = api.marshal(surface, 2, null, api.get_version(surface), 0, @as(i32, 0), @as(i32, 0), @as(i32, @intCast(image.width)), @as(i32, @intCast(image.height)));
        _ = api.marshal(surface, 6, null, api.get_version(surface), 0);
    }

    fn size() i32 {
        const wanted = std.c.getenv("XCURSOR_SIZE") orelse return 24;
        return std.math.clamp(std.fmt.parseInt(i32, std.mem.span(wanted), 10) catch 24, 8, 128);
    }

    fn find(self: *Cursors) ?CursorApi {
        if (self.is_missing) return null;
        self.is_missing = true;
        const library = std.c.dlopen("libwayland-cursor.so.0", .{ .LAZY = true }) orelse return null;
        self.functions = .{
            .load = @ptrCast(@alignCast(std.c.dlsym(library, "wl_cursor_theme_load") orelse return null)),
            .get = @ptrCast(@alignCast(std.c.dlsym(library, "wl_cursor_theme_get_cursor") orelse return null)),
            .buffer = @ptrCast(@alignCast(std.c.dlsym(library, "wl_cursor_image_get_buffer") orelse return null)),
        };
        return self.functions;
    }
};
