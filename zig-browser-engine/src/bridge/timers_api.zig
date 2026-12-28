const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const defineHostFn = host_fn_mod.defineHostFn;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    try defineHostFn(vm, "setTimeout", self, jsSetTimeout);
    try defineHostFn(vm, "clearTimeout", self, jsClearTimeout);
    try defineHostFn(vm, "setInterval", self, jsSetInterval);
    try defineHostFn(vm, "clearInterval", self, jsClearInterval);
    try defineHostFn(vm, "queueMicrotask", self, jsQueueMicrotask);
    try defineHostFn(vm, "requestAnimationFrame", self, jsRequestAnimationFrame);
    try defineHostFn(vm, "cancelAnimationFrame", self, jsCancelAnimationFrame);
}

fn jsSetTimeout(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .{ .number = 0 };
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .{ .number = 0 };
    const delay_f = if (args.len >= 2) args[1].toNumber() else 0.0;
    const delay_ms: u64 = if (std.math.isFinite(delay_f) and delay_f > 0)
        @intFromFloat(@min(delay_f, 86_400_000.0))
    else
        0;
    const id = try bridge.timers.schedule(bridge.dom.window_id, cb, delay_ms);
    try giveArguments(bridge, args);
    return .{ .number = @floatFromInt(id) };
}

/// What comes after the callback and the delay goes to the callback.
fn giveArguments(bridge: *Bridge, args: []const Value) !void {
    if (args.len <= 2) return;
    const heap = &bridge.js.inner.heap;
    const list = try heap.newArray();
    try list.items.appendSlice(heap.alloc(), args[2..]);
    bridge.timers.giveArguments(.{ .array = list });
}

fn jsClearTimeout(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const n = args[0].toNumber();
    if (std.math.isFinite(n) and n >= 1 and n <= @as(f64, @floatFromInt(std.math.maxInt(u32)))) {
        _ = bridge.timers.cancel(bridge.dom.window_id, @intFromFloat(n));
    }
    return .undefined;
}

fn jsSetInterval(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .{ .number = 0 };
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .{ .number = 0 };
    const delay_f = if (args.len >= 2) args[1].toNumber() else 1;
    const delay_ms: u64 = if (std.math.isFinite(delay_f) and delay_f > 0)
        @intFromFloat(@min(delay_f, 86_400_000.0))
    else
        1;
    const id = try bridge.timers.scheduleInterval(bridge.dom.window_id, cb, delay_ms);
    try giveArguments(bridge, args);
    return .{ .number = @floatFromInt(id) };
}

fn jsClearInterval(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return jsClearTimeout(vm_p, ctx, this_val, args);
}

fn jsQueueMicrotask(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "queueMicrotask requires a callback function");
    const cb = args[0];
    if (cb != .function and cb != .native_fn) {
        return vm.throwJsError("TypeError", "queueMicrotask argument must be a function");
    }
    const p = try vm.heap.newPromise();
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = cb,
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .undefined,
    });
    return .undefined;
}

fn jsRequestAnimationFrame(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "requestAnimationFrame requires a callback");
    const cb = args[0];
    if (cb != .function and cb != .native_fn) {
        return vm.throwJsError("TypeError", "requestAnimationFrame callback must be a function");
    }
    const id = try bridge.timers.scheduleAnimationFrame(bridge.dom.window_id, cb);
    return .{ .number = @floatFromInt(id) };
}

fn jsCancelAnimationFrame(_: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const n = args[0].toNumber();
    if (std.math.isFinite(n) and n >= 1 and n <= @as(f64, @floatFromInt(std.math.maxInt(u32)))) {
        _ = bridge.timers.cancelAnimationFrame(bridge.dom.window_id, @intFromFloat(n));
    }
    return .undefined;
}
