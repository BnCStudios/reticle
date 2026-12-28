//! What a client hears of the frames of a page, and what it calls them.

const std = @import("std");
const NodeId = @import("dom_runtime").NodeId;
const devtools_mod = @import("../devtools.zig");
const EngineState = @import("../engine/state.zig").EngineState;
const contexts = @import("contexts.zig");
const lifecycle = @import("lifecycle.zig");
const page = @import("page.zig");

/// What telling clients of a frame costs the script that makes it, in elements of a budget.
const event_cost = 1000;

/// The page itself has the number 0.
pub const Name = struct {
    page: []const u8,
    number: u64,

    pub fn jsonStringify(name: Name, json: anytype) !void {
        try json.beginWriteRaw();
        try json.writer.writeByte('"');
        try std.json.Stringify.encodeJsonStringChars(name.page, json.options, json.writer);
        if (name.number != 0) try json.writer.print("-{d}", .{name.number});
        try json.writer.writeByte('"');
        json.endWriteRaw();
    }
};

pub fn nameOf(devtools: *const devtools_mod.DevToolsBridge, number: u64) Name {
    return .{ .page = devtools.frame_id, .number = number };
}

/// The document of `parent` has one more frame.
pub fn noteAttached(parent: *EngineState, number: u64) !void {
    try tell(parent, "Page.frameAttached", .{
        .frameId = nameOf(parent.devtools, number),
        .parentFrameId = nameOf(parent.devtools, parent.place.frame),
    });
}

pub fn noteDetached(parent: *EngineState, number: u64) !void {
    try tell(parent, "Page.frameDetached", .{ .frameId = nameOf(parent.devtools, number), .reason = "remove" });
}

/// Clients know a request by the name of its frame, and let it pass unseen when they missed that frame.
/// So these events stay, and script pays for them.
fn tell(parent: *EngineState, method: []const u8, params: anytype) !void {
    const devtools = parent.devtools;
    if (!devtools.page_enabled) return;
    if (parent.js.inner.isRunning()) parent.js.inner.noteElements(event_cost);
    const text = try std.json.Stringify.valueAlloc(devtools.allocator, params, .{});
    defer devtools.allocator.free(text);
    try devtools.events.pushKept(method, text);
}

/// The frame shows the document of `window`, whose scripts have yet to run. An `initial` one is there
/// because nothing else is: Chrome does not call it a navigation.
pub fn noteCommitted(window: *EngineState, how: enum { initial, navigated }) !void {
    const devtools = window.devtools;
    if (devtools.page_enabled and how == .navigated) {
        const origin = try contexts.originOf(&.{ .state = window });
        defer window.allocator.free(origin);
        try devtools.events.pushValue("Page.frameNavigated", .{ .frame = page.frameOf(window, origin), .type = "Navigation" });
    }
    try contexts.announce(&window.bridge);
    try lifecycle.reach(&.{ .state = window }, .init);
}

pub fn numberIn(st: *const EngineState, name: []const u8) ?u64 {
    const page_name = st.devtools.frame_id;
    if (!std.mem.startsWith(u8, name, page_name)) return null;
    const rest = name[page_name.len..];
    if (rest.len == 0) return 0;
    if (rest[0] != '-') return null;
    return std.fmt.parseInt(u64, rest[1..], 10) catch null;
}

const Holder = struct { parent: *EngineState, element: NodeId, window: ?*EngineState };

/// The element of the frame of this name, whatever the frame shows.
pub fn holderOf(st: *EngineState, name: []const u8) ?Holder {
    const number = numberIn(st, name) orelse return null;
    for (st.page.bridge.shared.bridges.items) |bridge| {
        if (bridge.dom.is_closed) continue;
        for (bridge.frames.items) |*frame| if (frame.number == number) return .{
            .parent = .of(bridge),
            .element = frame.element,
            .window = if (frame.window) |window| .of(window) else null,
        };
    }
    return null;
}

/// The window that shows the document of the frame of this name. Null also when script may not see that.
pub fn windowNamed(st: *EngineState, name: []const u8) ?*EngineState {
    const number = numberIn(st, name) orelse return null;
    if (number == 0) return st.page;
    for (st.page.bridge.shared.bridges.items) |bridge| {
        const window: *EngineState = .of(bridge);
        if (!bridge.dom.is_closed and !window.isPage() and window.place.frame == number) return window;
    }
    return null;
}
