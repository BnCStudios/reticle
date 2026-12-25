const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");

const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;

/// `func`, but the host hears of what it changed in the document, and an engine failure that it
/// returns also fails the dispatch in progress, because the VM lets script catch most errors of the
/// host.
fn guarded(comptime func: js_mod.NativeFnPtr) js_mod.NativeFnPtr {
    return struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const result = func(vm_p, ctx, this_val, args);
            try bridge.documentChanged();
            return result catch |err| bridge.noteFailure(err);
        }
    }.call;
}

pub fn defineHostFn(vm: *Vm, name: []const u8, bridge: *Bridge, comptime func: js_mod.NativeFnPtr) !void {
    try vm.defineHostFn(name, bridge, guarded(func));
}

pub fn addHostMethod(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    comptime func: js_mod.NativeFnPtr,
) !void {
    const nf = try vm.heap.newNativeFn(name, guarded(func), bridge);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

pub fn addHostAccessor(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    comptime get: js_mod.NativeFnPtr,
    comptime set: ?js_mod.NativeFnPtr,
) !void {
    _ = try obj.defineProperty(vm.heap.alloc(), name, .{
        .has_get = true,
        .getter = .{ .native_fn = try vm.heap.newNativeFn(name, guarded(get), bridge) },
        .has_set = set != null,
        .setter = if (set) |f| .{ .native_fn = try vm.heap.newNativeFn(name, guarded(f), bridge) } else .undefined,
        .has_enumerable = true,
        .enumerable = true,
        .has_configurable = true,
        .configurable = true,
    });
}

/// What a setter gets, which script can also call without anything.
pub fn assigned(args: []const Value) Value {
    return if (args.len > 0) args[0] else .undefined;
}

pub fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

pub fn bridgeFromCtx(ctx: ?*anyopaque) *Bridge {
    return @ptrCast(@alignCast(ctx.?));
}

pub fn extractNodeId(val: Value) ?NodeId {
    if (val != .object) return null;
    const nid_val = val.object.getOwn("__zbe_nid") orelse return null;
    if (nid_val != .number) return null;
    const n = nid_val.number;
    if (!std.math.isFinite(n) or n < 0 or n >= @as(f64, @floatFromInt(dom_runtime_mod.none))) return null;
    return @intFromFloat(n);
}
