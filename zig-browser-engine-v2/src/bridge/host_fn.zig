const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");

const NodeId = dom_runtime_v2.NodeId;
const Value = js_v2.Value;
const Vm = js_v2.vm.Vm;
const JsObject = js_v2.value.JsObject;
const Bridge = bridge_mod.Bridge;

/// `func`, but an engine failure that it returns also fails the dispatch in progress, because the VM
/// lets script catch most errors of the host.
fn guarded(comptime func: js_v2.NativeFnPtr) js_v2.NativeFnPtr {
    return struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            return func(vm_p, ctx, this_val, args) catch |err| return bridgeFromCtx(ctx).noteFailure(err);
        }
    }.call;
}

pub fn defineHostFn(vm: *Vm, name: []const u8, bridge: *Bridge, comptime func: js_v2.NativeFnPtr) !void {
    try vm.defineHostFn(name, bridge, guarded(func));
}

pub fn addHostMethod(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    comptime func: js_v2.NativeFnPtr,
) !void {
    const nf = try vm.heap.newNativeFn(name, guarded(func), bridge);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

pub fn addHostAccessor(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    bridge: *Bridge,
    comptime get: js_v2.NativeFnPtr,
    comptime set: ?js_v2.NativeFnPtr,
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
    if (!std.math.isFinite(n) or n < 0 or n >= @as(f64, @floatFromInt(dom_runtime_v2.none))) return null;
    return @intFromFloat(n);
}
