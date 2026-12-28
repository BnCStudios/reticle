//! `Runtime.addBinding`: functions on the window of each document that tell the client what the page
//! calls them with.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const Bridge = @import("../bridge.zig").Bridge;
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const EngineState = @import("../engine/state.zig").EngineState;
const contexts = @import("contexts.zig");
const page_events = @import("page_events.zig");
const Request = @import("request.zig").Request;

const JsString = js_mod.value.JsString;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;

const max_bindings = 256;
const max_name_bytes = 1024;

const Binding = struct {
    name: []u8,
    /// The number of the only isolated world that has it. Null for all of them and for the page.
    world: ?u32,
};

pub const Bindings = struct {
    items: std.ArrayList(Binding) = .empty,

    pub fn clear(self: *Bindings, allocator: std.mem.Allocator) void {
        for (self.items.items) |binding| allocator.free(binding.name);
        self.items.clearRetainingCapacity();
    }

    pub fn deinit(self: *Bindings, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.items.deinit(allocator);
    }

    fn has(self: *const Bindings, name: []const u8, world: ?u32) bool {
        for (self.items.items) |binding| if (binding.world == world and std.mem.eql(u8, binding.name, name)) return true;
        return false;
    }
};

pub fn add(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const bindings = &devtools.bindings;
    const name = it.string("name") orelse return it.invalid("name: a string is required");
    if (it.params.?.get("executionContextId") != null) {
        try define(contexts.find(it, "executionContextId") orelse return it.refuse(contexts.not_found), name);
        return it.done();
    }
    const context = it.string("executionContextName") orelse "";
    const world = if (context.len > 0) try contexts.worldNamed(devtools, context) orelse return it.refuse("Too many isolated worlds, or too long a name") else null;
    if (!bindings.has(name, world)) {
        if (bindings.items.items.len >= max_bindings or name.len > max_name_bytes) return it.refuse("Too many bindings, or too long a name");
        try bindings.items.ensureUnusedCapacity(devtools.allocator, 1);
        bindings.items.appendAssumeCapacity(.{ .name = try devtools.allocator.dupe(u8, name), .world = world });
    }
    var worlds = it.engine.state.page.bridge.shared.everyWorld();
    while (worlds.next()) |bridge| if (!bridge.dom.is_closed and (world == null or bridge.world == world.?)) try define(bridge, name);
    return it.done();
}

/// As in Chrome, the documents that have the function keep it.
pub fn remove(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    const name = it.string("name") orelse return it.invalid("name: a string is required");
    const list = &devtools.bindings.items;
    var i = list.items.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, list.items[i].name, name)) devtools.allocator.free(list.orderedRemove(i).name);
    }
    return it.done();
}

/// Gives a new window or isolated world the functions, before any script runs in it.
pub fn install(bridge: *Bridge) !void {
    for (bridge.devtools.bindings.items.items) |binding| if (binding.world == null or binding.world.? == bridge.world) try define(bridge, binding.name);
}

fn define(bridge: *Bridge, name: []const u8) !void {
    const heap = &bridge.js.inner.heap;
    const window = bridge.window_obj orelse return;
    const before = bridge.enter();
    defer bridge.leave(before);
    // No script runs, and so no collection.
    const function = try heap.newClosure(name, called, try heap.newString(name), 1);
    _ = try window.defineProperty(heap.alloc(), name, .{
        .has_value = true,
        .val = .{ .native_fn = function },
        .has_writable = true,
        .writable = true,
        .has_enumerable = true,
        .enumerable = true,
        .has_configurable = true,
        .configurable = true,
    });
}

fn called(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm: *Vm = @ptrCast(@alignCast(vm_p));
    const name: *JsString = @ptrCast(@alignCast(ctx.?));
    if (args.len != 1 or args[0] != .string) return vm.throwJsError("TypeError", "Invalid arguments: should be exactly one string.");
    const bridge: *Bridge = @ptrCast(@alignCast(vm.realm.host.?.ctx));
    var engine: BrowserEngine = .{ .state = EngineState.of(bridge) };
    const devtools = engine.state.devtools;
    if (!devtools.runtime_enabled) return .undefined;
    var w = devtools_mod.json_rpc.JsonWriter.init(bridge.allocator);
    defer w.deinit();
    try w.raw("{\"name\":");
    try w.string(name.bytes);
    try w.raw(",\"payload\":");
    try w.string(args[0].string.bytes);
    try w.buf.print(w.allocator, ",\"executionContextId\":{d}}}", .{contexts.numberOf(bridge)});
    try page_events.push(&engine, "Runtime.bindingCalled", &w);
    return .undefined;
}
