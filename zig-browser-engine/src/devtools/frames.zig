//! What a client hears of the frames of a page, and what it calls them. Their documents have no
//! execution contexts for clients yet.

const std = @import("std");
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

/// The frame shows the document of `window`, whose scripts have yet to run.
pub fn noteCommitted(window: *EngineState) !void {
    const devtools = window.devtools;
    if (devtools.page_enabled) {
        const origin = try contexts.originOf(&.{ .state = window });
        defer window.allocator.free(origin);
        try devtools.events.pushValue("Page.frameNavigated", .{ .frame = page.frameOf(window, origin), .type = "Navigation" });
    }
    try lifecycle.reach(&.{ .state = window }, .init);
}
