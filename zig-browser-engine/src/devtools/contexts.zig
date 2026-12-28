//! Execution contexts: where a client can run scripts. Each window of the page has one for the scripts of
//! its document, and one for each isolated world: `Page.createIsolatedWorld` and scripts with a
//! `worldName` make those. The number of a context is never used again.

const std = @import("std");
const js_mod = @import("js");
const Bridge = @import("../bridge.zig").Bridge;
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const EngineState = @import("../engine/state.zig").EngineState;
const windows = @import("../engine/windows.zig");
const DevToolsBridge = @import("../devtools.zig").DevToolsBridge;
const bindings = @import("bindings.zig");
const frames = @import("frames.zig");
const Request = @import("request.zig").Request;

/// Chrome's words. The libraries look for them after a navigation and try again.
pub const not_found = "Cannot find context with specified id";

const max_names = 256;
const max_name_bytes = 1024;

pub const Context = struct {
    /// 0 until somebody asks for it.
    number: u64 = 0,
    /// Whether the clients have heard of it.
    is_told: bool = false,
};

pub fn enable(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const was_enabled = devtools.runtime_enabled;
    devtools.runtime_enabled = true;
    if (!was_enabled) {
        var worlds = it.engine.state.page.bridge.shared.everyWorld();
        while (worlds.next()) |bridge| if (!bridge.dom.is_closed) try announce(bridge);
    }
    return it.done();
}

pub fn disable(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    devtools.runtime_enabled = false;
    var worlds = it.engine.state.page.bridge.shared.everyWorld();
    while (worlds.next()) |bridge| bridge.context.is_told = false;
    devtools.bindings.clear(devtools.allocator);
    return it.done();
}

/// The document of the page that had the old ones is gone, and with it all frames.
pub fn replace(engine: *BrowserEngine) !void {
    const st = engine.state;
    const devtools = st.devtools;
    _ = numberOf(&st.bridge);
    st.bridge.context = .{};
    _ = numberOf(&st.bridge);
    if (devtools.runtime_enabled) try devtools.events.pushValue("Runtime.executionContextsCleared", struct {}{});
}

pub fn numberOf(bridge: *Bridge) u64 {
    const context = &bridge.context;
    if (context.number == 0) {
        bridge.devtools.last_context += 1;
        context.number = bridge.devtools.last_context;
    }
    return context.number;
}

fn uniqueName(buffer: *[48]u8, st: *const EngineState, number: u64) []const u8 {
    return std.fmt.bufPrint(buffer, "{d}.{d}", .{ st.page.context_id, number }) catch unreachable;
}

/// Tells the clients of the context once.
pub fn announce(bridge: *Bridge) !void {
    const st: *EngineState = .of(bridge);
    const devtools = st.devtools;
    // A world that memory did not last for has a number without a name.
    if (!devtools.runtime_enabled or bridge.context.is_told or bridge.world > devtools.world_names.items.len) return;
    const origin = try originOf(&.{ .state = st });
    defer st.allocator.free(origin);
    const number = numberOf(bridge);
    var unique: [48]u8 = undefined;
    try devtools.events.pushValue("Runtime.executionContextCreated", .{ .context = .{
        .id = number,
        .origin = origin,
        .name = if (bridge.world == 0) "" else devtools.world_names.items[bridge.world - 1],
        .uniqueId = uniqueName(&unique, st, number),
        .auxData = .{
            .isDefault = bridge.world == 0,
            .type = if (bridge.world == 0) "default" else "isolated",
            .frameId = frames.nameOf(devtools, st.place.frame),
        },
    } });
    bridge.context.is_told = true;
}

/// The window is about to close, with all frames in it.
pub fn end(window: *Bridge) !void {
    for (window.frames.items) |frame| if (frame.window) |inner| try end(inner);
    try endOne(window);
    for (window.worlds.items) |world| try endOne(world);
}

fn endOne(bridge: *Bridge) !void {
    if (!bridge.context.is_told) return;
    bridge.context.is_told = false;
    var unique: [48]u8 = undefined;
    const number = bridge.context.number;
    try bridge.devtools.events.pushValue("Runtime.executionContextDestroyed", .{
        .executionContextId = number,
        .executionContextUniqueId = uniqueName(&unique, .of(bridge), number),
    });
}

/// The context that a message names with `key`. Without one, that of the page is meant. Null when it is
/// not there.
pub fn find(it: Request, key: []const u8) ?*Bridge {
    const page = &it.engine.state.page.bridge;
    const params = it.params orelse return page;
    if (params.get(key) == null) return page;
    const id = it.int(key) orelse return null;
    var worlds = page.shared.everyWorld();
    while (worlds.next()) |bridge| if (!bridge.dom.is_closed and numberOf(bridge) == id) return bridge;
    return null;
}

/// The one that a value belongs to.
pub fn ofValue(vm: *js_mod.vm.Vm, val: js_mod.Value) ?*Bridge {
    if (!val.isObjectLike()) return null;
    const host = vm.realmOf(val).host orelse return null;
    return @ptrCast(@alignCast(host.ctx));
}

/// The number of the isolated world of this name, the same in all windows. Null when there are too many.
pub fn worldNamed(devtools: *DevToolsBridge, name: []const u8) !?u32 {
    const names = &devtools.world_names;
    for (names.items, 1..) |known, number| if (std.mem.eql(u8, known, name)) return @intCast(number);
    if (names.items.len >= max_names or name.len > max_name_bytes) return null;
    try names.ensureUnusedCapacity(devtools.allocator, 1);
    names.appendAssumeCapacity(try devtools.allocator.dupe(u8, name));
    return @intCast(names.items.len);
}

/// The isolated world `number` of the window, which the clients hear of when it is new.
pub fn enterWorld(st: *EngineState, number: u32) !*Bridge {
    const world = try windows.worldOf(st, number);
    if (world.context.number > 0) return world;
    _ = numberOf(world);
    try bindings.install(world);
    try announce(world);
    return world;
}

/// `Page.createIsolatedWorld`.
pub fn createWorld(it: Request) ![]u8 {
    const st = it.engine.state;
    const frame = it.string("frameId") orelse return it.invalid("frameId: a string is required");
    const window = frames.windowNamed(st, frame) orelse return it.refuse("No frame for given id found");
    const number = try worldNamed(st.devtools, it.string("worldName") orelse "") orelse return it.refuse("Too many isolated worlds, or too long a name");
    const world = enterWorld(window, number) catch |err| return if (err == error.OutOfMemory) err else it.refuse(@errorName(err));
    return it.answer(.{ .executionContextId = numberOf(world) });
}

/// The caller frees it. Chrome writes an opaque origin like this.
pub fn originOf(engine: *const BrowserEngine) ![]u8 {
    const st = engine.state;
    return if (st.current_origin.is_opaque) st.allocator.dupe(u8, "://") else st.current_origin.serialize(st.allocator);
}
