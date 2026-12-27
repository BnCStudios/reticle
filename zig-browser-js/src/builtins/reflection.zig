//! Proxy and Reflect.

const common = @import("common.zig");
const function_prototype = @import("function_prototype.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const integrity = @import("../vm/integrity.zig");
const object = @import("object.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const proxy_ctor = try vm.heap.newNativeFn("Proxy", native(construct), null);
    proxy_ctor.length = 2;
    try install_fn.method(vm, try install_fn.statics(vm, proxy_ctor), "revocable", 2, native(revocable));
    try vm.setGlobal("Proxy", .{ .native_fn = proxy_ctor });

    const reflect = try vm.heap.newObject(vm.realm.object_proto);
    const methods = [_]struct { []const u8, u8, common.Method }{
        .{ "apply", 3, apply },
        .{ "construct", 2, constructWith },
        .{ "defineProperty", 3, defineProperty },
        .{ "deleteProperty", 2, deleteProperty },
        .{ "get", 2, get },
        .{ "getOwnPropertyDescriptor", 2, getOwnPropertyDescriptor },
        .{ "getPrototypeOf", 1, getPrototypeOf },
        .{ "has", 2, has },
        .{ "isExtensible", 1, isExtensible },
        .{ "ownKeys", 1, ownKeys },
        .{ "preventExtensions", 1, preventExtensions },
        .{ "set", 3, set },
        .{ "setPrototypeOf", 2, setPrototypeOf },
    };
    inline for (methods) |m| try install_fn.method(vm, reflect, m[0], m[1], native(m[2]));
    try install_fn.toStringTag(vm, reflect, "Reflect");
    try vm.setGlobal("Reflect", .{ .object = reflect });
}

fn newProxy(vm: *Vm, args: []const Value) Error!*value.JsProxy {
    if (!arg(args, 0).isObjectLike() or !arg(args, 1).isObjectLike()) {
        return vm.throwJsError("TypeError", "Cannot create proxy with a non-object as target or handler");
    }
    return try vm.heap.newProxy(args[0], args[1]);
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    _ = try instances.needNewTarget(vm, "Proxy");
    return .{ .proxy = try newProxy(vm, args) };
}

fn revoke(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const pr: *value.JsProxy = @ptrCast(@alignCast(ctx.?));
    pr.handler = null;
    return .undefined;
}

fn revocable(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const pr = try newProxy(vm, args);
    const out = try vm.heap.newObject(vm.realm.object_proto);
    try out.append(vm.heap.alloc(), .{ .key = "proxy", .val = .{ .proxy = pr } });
    try out.append(vm.heap.alloc(), .{ .key = "revoke", .val = .{ .native_fn = try vm.heap.newClosure("", revoke, pr, 0) } });
    return .{ .object = out };
}

fn targetArg(vm: *Vm, args: []const Value) Error!Value {
    const target = arg(args, 0);
    return if (target.isObjectLike()) target else vm.throwJsError("TypeError", "Reflect method called on non-object");
}

fn get(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = try targetArg(vm, args);
    return try vm.getPropertyWithReceiver(target, try vm.propertyKey(arg(args, 1)), if (args.len > 2) args[2] else target);
}

fn set(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = try targetArg(vm, args);
    const key = try vm.propertyKey(arg(args, 1));
    return .{ .bool_val = try vm.setPropertyChecked(target, key, arg(args, 2), if (args.len > 3) args[3] else target) };
}

fn has(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try vm.hasProperty(try targetArg(vm, args), arg(args, 1)) };
}

fn deleteProperty(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try vm.deleteProperty(try targetArg(vm, args), arg(args, 1)) };
}

fn ownKeys(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .array = try vm.ownKeys(try targetArg(vm, args)) };
}

fn listArg(vm: *Vm, val: Value) Error!*value.JsArray {
    if (!val.isObjectLike()) return vm.throwJsError("TypeError", "The list of arguments must be an object");
    return try function_prototype.listFromArrayLike(vm, val);
}

fn apply(vm: *Vm, _: Value, args: []const Value) Error!Value {
    if (!arg(args, 0).isCallable()) return vm.throwJsError("TypeError", "Reflect.apply target is not callable");
    const call_args = try listArg(vm, arg(args, 2));
    return try vm.callHolding(.{}, args[0], arg(args, 1), call_args.items.items);
}

fn constructWith(vm: *Vm, _: Value, args: []const Value) Error!Value {
    if (!arg(args, 0).isConstructor()) return vm.throwJsError("TypeError", "Reflect.construct target is not a constructor");
    const new_target = if (args.len > 2) args[2] else args[0];
    if (!new_target.isConstructor()) return vm.throwJsError("TypeError", "Reflect.construct newTarget is not a constructor");
    const call_args = try listArg(vm, arg(args, 1));
    return try vm.constructValueWithNewTarget(args[0], call_args.items.items, new_target);
}

fn defineProperty(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try object.definePropertyInternal(vm, try targetArg(vm, args), arg(args, 1), arg(args, 2)) };
}

fn getOwnPropertyDescriptor(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return try object.getOwnPropDescInternal(vm, try targetArg(vm, args), arg(args, 1));
}

fn getPrototypeOf(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const proto = try objects.getProto(vm, try targetArg(vm, args));
    return if (proto) |p| p.asValue() else .null_val;
}

fn setPrototypeOf(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = try targetArg(vm, args);
    return .{ .bool_val = try objects.setProto(vm, target, try object.protoArg(vm, arg(args, 1))) };
}

fn isExtensible(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try integrity.isExtensible(vm, try targetArg(vm, args)) };
}

fn preventExtensions(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try integrity.preventExtensions(vm, try targetArg(vm, args)) };
}
