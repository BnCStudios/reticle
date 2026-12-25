const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const event_object_mod = @import("event_object.zig");
const event_target_mod = @import("event_target.zig");
const host_fn_mod = @import("host_fn.zig");
const style_api_mod = @import("style_api.zig");

const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const DomEvent = dom_runtime_mod.Event;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const ListenerArguments = event_target_mod.ListenerArguments;
const jsWindowGetComputedStyle = style_api_mod.jsWindowGetComputedStyle;
const jsWindowMatchMedia = style_api_mod.jsWindowMatchMedia;

pub const max_window_listeners: usize = 128;

pub const WindowListener = struct {
    event_type: []u8 = &.{},
    callback: Value = .undefined,
    once: bool = false,
    in_use: bool = false,
};

pub fn dispatchWindowEvent(self: *Bridge, event_type: []const u8, state_json: ?[]const u8) !void {
    return dispatchWindowEventInner(self, event_type, state_json, null);
}

pub fn dispatchHashChange(self: *Bridge, old_url: []const u8, new_url: []const u8) !void {
    return dispatchWindowEventInner(self, "hashchange", null, .{ old_url, new_url });
}

fn dispatchWindowEventInner(
    self: *Bridge,
    event_type: []const u8,
    state_json: ?[]const u8,
    hash_change: ?[2][]const u8,
) !void {
    const win_obj = self.window_obj orelse return;
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    vm.resetInstructionCount();

    const ev_obj = try event_object_mod.newEventObject(self, .none);
    const cancelable = std.mem.eql(u8, event_type, "beforeunload");
    try ev_obj.set(ha, "type", .{ .string = try vm.heap.newString(event_type) });
    try ev_obj.set(ha, "target", .{ .object = win_obj });
    try ev_obj.set(ha, "bubbles", .{ .bool_val = false });
    try ev_obj.set(ha, "cancelable", .{ .bool_val = cancelable });
    try ev_obj.set(ha, "defaultPrevented", .{ .bool_val = false });
    try ev_obj.set(ha, "isTrusted", .{ .bool_val = true });
    if (std.mem.eql(u8, event_type, "popstate")) {
        const st_val = try self.parseJsonToJsValue(state_json);
        try ev_obj.set(ha, "state", st_val);
    }
    if (hash_change) |urls| {
        try ev_obj.set(ha, "oldURL", .{ .string = try vm.heap.newString(urls[0]) });
        try ev_obj.set(ha, "newURL", .{ .string = try vm.heap.newString(urls[1]) });
    }
    var event: DomEvent = .{
        .type_name = event_type,
        .bubbles = false,
        .cancelable = cancelable,
        .is_trusted = true,
        .script_object = ev_obj,
    };
    try runListeners(self, win_obj, ev_obj, &event);
}

/// Runs what listens at the window to the event behind `ev_obj`.
pub fn runListeners(self: *Bridge, win_obj: *JsObject, ev_obj: *JsObject, event: *DomEvent) !void {
    const vm = &self.js.inner;
    const event_type = event.type_name;
    event.phase = .at_target;
    const active = event_object_mod.ActiveEvent{ .obj = ev_obj, .event = event, .outer = self.active_event };
    self.active_event = &active;
    defer self.active_event = active.outer;

    // Fire inline property handler (onpopstate / onload / onbeforeunload)
    const prop_name: ?[]const u8 = if (std.mem.eql(u8, event_type, "popstate"))
        "onpopstate"
    else if (std.mem.eql(u8, event_type, "load"))
        "onload"
    else if (std.mem.eql(u8, event_type, "beforeunload"))
        "onbeforeunload"
    else if (std.mem.eql(u8, event_type, "hashchange"))
        "onhashchange"
    else
        null;
    if (prop_name) |pn| {
        if (win_obj.getOwn(pn)) |cb| {
            if (cb == .function or cb == .native_fn) {
                try self.callListener(cb, .{ .object = win_obj }, ev_obj);
                if (event.listener_failure) |err| return err;
            }
        }
    }

    // Snapshot matching listeners so handlers can mutate listeners safely.
    var cbs: [max_window_listeners]Value = undefined;
    var count: usize = 0;
    for (&self.window_listeners) |*wl| {
        if (wl.in_use and std.mem.eql(u8, wl.event_type, event_type)) {
            cbs[count] = wl.callback;
            count += 1;
            if (!wl.once) continue;
            self.allocator.free(wl.event_type);
            wl.* = .{};
        }
    }
    const held: struct { []const Value, *JsObject } = .{ cbs[0..count], ev_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    for (cbs[0..count]) |cb| {
        if (event.immediate_stopped) break;
        try self.callListener(cb, .{ .object = win_obj }, ev_obj);
        if (event.listener_failure) |err| return err;
    }
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const win_obj = vm.global_object;
    const window = Value{ .object = win_obj };
    self.window_obj = win_obj;
    // Script can neither replace nor delete these.
    for ([_]struct { []const u8, Value }{
        .{ "window", window },
        .{ "document", .{ .object = self.doc_obj.? } },
        .{ "top", window },
    }) |fixed| {
        const name, const val = fixed;
        _ = try win_obj.defineProperty(ha, name, .{ .has_value = true, .val = val, .has_enumerable = true, .enumerable = true });
    }
    for ([_][]const u8{ "self", "frames", "parent" }) |name| try win_obj.set(ha, name, window);
    try event_target_mod.addMethods(self, win_obj);
    try addHostMethod(vm, win_obj, "getComputedStyle", self, jsWindowGetComputedStyle);
    try addHostMethod(vm, win_obj, "matchMedia", self, jsWindowMatchMedia);
    try win_obj.set(ha, "onpopstate", .null_val);
    try win_obj.set(ha, "onload", .null_val);
    try win_obj.set(ha, "onbeforeunload", .null_val);
    try win_obj.set(ha, "onstorage", .null_val);
}

pub fn addListener(self: *Bridge, in: ListenerArguments) !void {
    for (&self.window_listeners) |*wl| {
        if (wl.in_use) continue;
        const event_type = try self.allocator.dupe(u8, in.type_name);
        wl.* = .{ .in_use = true, .event_type = event_type, .callback = in.callback, .once = in.options.once };
        return;
    }
    return error.ListenerLimitExceeded;
}

pub fn removeListener(self: *Bridge, in: ListenerArguments) void {
    for (&self.window_listeners) |*wl| {
        if (!wl.in_use or !std.mem.eql(u8, wl.event_type, in.type_name) or !wl.callback.strictEquals(in.callback)) continue;
        self.allocator.free(wl.event_type);
        wl.* = .{};
        return;
    }
}
