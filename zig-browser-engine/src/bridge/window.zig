const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");
const style_api_mod = @import("style_api.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const jsWindowGetComputedStyle = style_api_mod.jsWindowGetComputedStyle;
const jsWindowMatchMedia = style_api_mod.jsWindowMatchMedia;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub const max_window_listeners: usize = 128;

pub const WindowListener = struct {
    event_type: []u8 = &.{},
    callback: Value = .undefined,
    once: bool = false,
    in_use: bool = false,
};

pub fn dispatchWindowEvent(self: *Bridge, event_type: []const u8, state_json: ?[]const u8) !void {
    return dispatchWindowEventInner(self, event_type, state_json, null, true);
}

pub fn dispatchHashChange(self: *Bridge, old_url: []const u8, new_url: []const u8) !void {
    return dispatchWindowEventInner(self, "hashchange", null, .{ old_url, new_url }, true);
}

fn dispatchWindowEventInner(
    self: *Bridge,
    event_type: []const u8,
    state_json: ?[]const u8,
    hash_change: ?[2][]const u8,
    is_trusted: bool,
) !void {
    const win_obj = self.window_obj orelse return;
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();

    try self.syncWrappersToDom();

    const ev_obj = try vm.heap.newObject(vm.object_proto);
    try ev_obj.set(ha, "type", .{ .string = try vm.heap.newString(event_type) });
    try ev_obj.set(ha, "target", .{ .object = win_obj });
    try ev_obj.set(ha, "currentTarget", .{ .object = win_obj });
    try ev_obj.set(ha, "bubbles", .{ .bool_val = false });
    try ev_obj.set(ha, "cancelable", .{ .bool_val = std.mem.eql(u8, event_type, "beforeunload") });
    try ev_obj.set(ha, "defaultPrevented", .{ .bool_val = false });
    try ev_obj.set(ha, "isTrusted", .{ .bool_val = is_trusted });
    if (std.mem.eql(u8, event_type, "popstate")) {
        const st_val = try self.parseJsonToJsValue(state_json);
        try ev_obj.set(ha, "state", st_val);
    }
    if (hash_change) |urls| {
        try ev_obj.set(ha, "oldURL", .{ .string = try vm.heap.newString(urls[0]) });
        try ev_obj.set(ha, "newURL", .{ .string = try vm.heap.newString(urls[1]) });
    }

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
    const held: struct { []const Value, *js_mod.value.JsObject } = .{ cbs[0..count], ev_obj };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    for (cbs[0..count]) |cb| try self.callListener(cb, .{ .object = win_obj }, ev_obj);
    try self.syncWrappersToDom();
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
    try addHostMethod(vm, win_obj, "addEventListener", self, jsWindowAddEventListener);
    try addHostMethod(vm, win_obj, "removeEventListener", self, jsWindowRemoveEventListener);
    try addHostMethod(vm, win_obj, "dispatchEvent", self, jsWindowDispatchEvent);
    try addHostMethod(vm, win_obj, "getComputedStyle", self, jsWindowGetComputedStyle);
    try addHostMethod(vm, win_obj, "matchMedia", self, jsWindowMatchMedia);
    try win_obj.set(ha, "onpopstate", .null_val);
    try win_obj.set(ha, "onload", .null_val);
    try win_obj.set(ha, "onbeforeunload", .null_val);
    try win_obj.set(ha, "onstorage", .null_val);
}

fn jsWindowAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len < 2) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const type_s = try vm.valueToString(args[0]);
    const once = args.len > 2 and args[2] == .object and (try vm.getNamed(args[2], "once")).isTruthy();
    for (&bridge.window_listeners) |*wl| {
        if (!wl.in_use) {
            wl.event_type = try bridge.allocator.dupe(u8, type_s.bytes);
            wl.callback = args[1];
            wl.once = once;
            wl.in_use = true;
            return .undefined;
        }
    }
    return error.ListenerLimitExceeded;
}

fn jsWindowRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len < 2) return .undefined;
    const type_s = try vm.valueToString(args[0]);
    for (&bridge.window_listeners) |*wl| {
        if (wl.in_use and std.mem.eql(u8, wl.event_type, type_s.bytes)) {
            const same = switch (wl.callback) {
                .function => |fa| args[1] == .function and args[1].function == fa,
                .native_fn => |na| args[1] == .native_fn and args[1].native_fn == na,
                else => false,
            };
            if (same) {
                bridge.allocator.free(wl.event_type);
                wl.* = .{};
                break;
            }
        }
    }
    return .undefined;
}

fn jsWindowDispatchEvent(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .{ .bool_val = false };
    const type_name: []const u8 = switch (args[0]) {
        .string => |s| s.bytes,
        .object => |o| if (o.get("type")) |tv| (try vm.valueToString(tv)).bytes else return .{ .bool_val = false },
        else => return .{ .bool_val = false },
    };
    try dispatchWindowEventInner(bridge, type_name, null, null, false);
    return .{ .bool_val = true };
}
