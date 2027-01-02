const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const interfaces_mod = @import("interfaces.zig");
const members = @import("members.zig");
const node_state = @import("node_state.zig");

const NodeId = dom_runtime_mod.NodeId;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const Bridge = bridge_mod.Bridge;

/// An object that stands for a node.
pub const NodeObject = node_state.Slot;

/// `func`, but the host hears of what it changed in the document, and an engine failure that it
/// returns also fails the dispatch in progress, because the VM lets script catch most errors of the
/// host.
pub fn guarded(comptime func: js_mod.NativeFnPtr) js_mod.NativeFnPtr {
    return struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const result = func(vm_p, ctx, this_val, args);
            try members.documentChangedAtEnd(bridge, result catch .undefined);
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
    try putAccessor(vm, obj, name, bridge, guarded(get), comptime if (set) |f| guarded(f) else null);
}

fn putAccessor(vm: *Vm, obj: *JsObject, name: []const u8, ctx: ?*anyopaque, get: js_mod.NativeFnPtr, set: ?js_mod.NativeFnPtr) !void {
    _ = try obj.defineProperty(vm.heap.alloc(), name, .{
        .has_get = true,
        .getter = .{ .native_fn = try vm.heap.newNativeFn(name, get, ctx) },
        .has_set = set != null,
        .setter = if (set) |f| .{ .native_fn = try vm.heap.newNativeFn(name, f, ctx) } else .undefined,
        .has_enumerable = true,
        .enumerable = true,
        .has_configurable = true,
        .configurable = true,
    });
}

/// The prototype that a function is on, which says whose nodes it is for.
pub const Home = struct { bridge: *Bridge, interface: interfaces_mod.Interface };

/// Puts a method on `Bridge.element_proto`, from where each interface that has it takes one of its
/// own with `atHome`. On anything but the nodes of that interface it throws.
pub fn addNodeMethod(bridge: *Bridge, comptime name: []const u8, comptime func: js_mod.NativeFnPtr) !void {
    const heap = &bridge.js.inner.heap;
    try bridge.element_proto.?.set(heap.alloc(), name, .{ .native_fn = try heap.newNativeFn(name, onNodes(func), null) });
}

/// The same for an accessor.
pub fn addNodeAccessor(bridge: *Bridge, comptime name: []const u8, comptime get: js_mod.NativeFnPtr, comptime set: ?js_mod.NativeFnPtr) !void {
    try putAccessor(&bridge.js.inner, bridge.element_proto.?, name, null, onNodes(get), comptime if (set) |f| onNodes(f) else null);
}

/// What the interface of `home` has of a function of `Bridge.element_proto`: a copy that is only for
/// its nodes. One that is for no interface in particular stays as it is.
pub fn atHome(vm: *Vm, func: Value, home: *Home) !Value {
    if (func != .native_fn or func.native_fn.ctx != null) return func;
    return .{ .native_fn = try vm.heap.newNativeFn(func.native_fn.name, func.native_fn.func, home) };
}

/// The function gets a `Home`.
fn onNodes(comptime func: js_mod.NativeFnPtr) js_mod.NativeFnPtr {
    return struct {
        fn call(vm: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const home: *const Home = @ptrCast(@alignCast(ctx.?));
            if (!interfaces_mod.isNodeOf(home.bridge, this_val, home.interface)) {
                return vmFromOpaque(vm).throwJsError("TypeError", "Illegal invocation");
            }
            return guarded(inWindowOfNode(func))(vm, home.bridge, this_val, args);
        }
    }.call;
}

fn inWindowOfNode(comptime func: js_mod.NativeFnPtr) js_mod.NativeFnPtr {
    return struct {
        fn call(vm: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
            const bridge = bridgeFromCtx(ctx);
            const own = if (extractNodeId(this_val)) |node| bridge.at(node) else bridge;
            if (own == bridge) return func(vm, ctx, this_val, args);
            return try guarded(func)(vm, own, this_val, args);
        }
    }.call;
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
    return (NodeObject.of(val) orelse return null).node;
}
