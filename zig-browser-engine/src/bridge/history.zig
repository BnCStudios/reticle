const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn refreshHistoryObject(self: *Bridge) !void {
    const hist_obj = self.history_obj orelse return;
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const len_val: usize = if (self.host.history_length) |f| f(self.host.ctx) else 0;
    try hist_obj.set(ha, "length", .{ .number = @floatFromInt(len_val) });

    const state_json = if (self.host.history_state_json) |f| f(self.host.ctx) else null;
    const state_val = try self.parseJsonToJsValue(state_json);
    try hist_obj.set(ha, "state", state_val);
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const hist_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, hist_obj, "pushState", self, jsHistoryPushState);
    try addHostMethod(vm, hist_obj, "replaceState", self, jsHistoryReplaceState);
    try addHostMethod(vm, hist_obj, "back", self, jsHistoryBack);
    try addHostMethod(vm, hist_obj, "forward", self, jsHistoryForward);
    try addHostMethod(vm, hist_obj, "go", self, jsHistoryGo);
    self.history_obj = hist_obj;
    try self.refreshHistoryObject();
    try vm.global_object.set(vm.heap.alloc(), "history", .{ .object = hist_obj });
}

fn jsHistoryPushOrReplace(vm: *Vm, bridge: *Bridge, args: []const Value, is_replace: bool) anyerror!Value {
    const state_val: Value = if (args.len > 0) args[0] else .null_val;
    const state_json = try bridge.stringifyJsValueAlloc(state_val);
    defer bridge.allocator.free(state_json);

    var url_opt: ?[]const u8 = null;
    if (args.len >= 3 and args[2] != .undefined and args[2] != .null_val) {
        url_opt = (try vm.toUsvString(args[2])).bytes;
    }

    if (bridge.host.history_push_state) |f| {
        f(bridge.host.ctx, state_json, url_opt, is_replace) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.SecurityError => return vm.throwJsError("SecurityError", "History state URL must be same-origin"),
            else => return vm.throwJsError("Error", "History state update failed"),
        };
    }
    try bridge.refreshLocationObject();
    try bridge.refreshHistoryObject();
    return .undefined;
}

fn jsHistoryPushState(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return jsHistoryPushOrReplace(vmFromOpaque(vm_p), bridgeFromCtx(ctx), args, false);
}

fn jsHistoryReplaceState(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return jsHistoryPushOrReplace(vmFromOpaque(vm_p), bridgeFromCtx(ctx), args, true);
}

fn jsHistoryBack(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (bridge.host.history_go) |f| {
        _ = f(bridge.host.ctx, -1) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

fn jsHistoryForward(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (bridge.host.history_go) |f| {
        _ = f(bridge.host.ctx, 1) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}

fn jsHistoryGo(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    const delta_f = if (args.len > 0) args[0].toNumber() else 0.0;
    const delta: i32 = if (std.math.isFinite(delta_f))
        @intFromFloat(@max(-1000.0, @min(delta_f, 1000.0)))
    else
        0;
    if (bridge.host.history_go) |f| {
        _ = f(bridge.host.ctx, delta) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
    }
    return .undefined;
}
