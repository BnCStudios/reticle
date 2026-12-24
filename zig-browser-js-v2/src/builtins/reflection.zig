const common = @import("common.zig");
const function = @import("function.zig");
const install_fn = @import("install.zig");
const object = @import("object.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Proxy
    const proxy_ctor = try vm.heap.newNativeFn("Proxy", proxyCtor, null);
    proxy_ctor.length = 2;
    _ = try install_fn.statics(vm, proxy_ctor);
    try install_fn.method(vm, proxy_ctor.props.?, "revocable", 2, proxyRevocable);
    try vm.setGlobal("Proxy", .{ .native_fn = proxy_ctor });

    // Reflect
    const reflect_obj = try vm.heap.newObject(vm.object_proto);
    try install_fn.method(vm, reflect_obj, "get", 2, reflectGet);
    try install_fn.method(vm, reflect_obj, "set", 3, reflectSet);
    try install_fn.method(vm, reflect_obj, "has", 2, reflectHas);
    try install_fn.method(vm, reflect_obj, "deleteProperty", 2, reflectDeleteProperty);
    try install_fn.method(vm, reflect_obj, "ownKeys", 1, reflectOwnKeys);
    try install_fn.method(vm, reflect_obj, "apply", 3, reflectApply);
    try install_fn.method(vm, reflect_obj, "construct", 2, reflectConstruct);
    try install_fn.method(vm, reflect_obj, "defineProperty", 3, reflectDefineProperty);
    try install_fn.method(vm, reflect_obj, "getOwnPropertyDescriptor", 2, reflectGetOwnPropertyDescriptor);
    try install_fn.method(vm, reflect_obj, "getPrototypeOf", 1, reflectGetPrototypeOf);
    try install_fn.method(vm, reflect_obj, "setPrototypeOf", 2, reflectSetPrototypeOf);
    try install_fn.method(vm, reflect_obj, "isExtensible", 1, reflectIsExtensible);
    try install_fn.method(vm, reflect_obj, "preventExtensions", 1, reflectPreventExtensions);
    try vm.setGlobal("Reflect", .{ .object = reflect_obj });
}

fn proxyCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike() or !args[1].isObjectLike()) {
        return vm.throwJsError("TypeError", "Cannot create proxy with a non-object as target or handler");
    }
    const pr = try vm.heap.newProxy(args[0], args[1]);
    return .{ .proxy = pr };
}

fn proxyRevokeFn(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    if (ctx) |ptr| {
        const pr: *value.JsProxy = @ptrCast(@alignCast(ptr));
        pr.handler = null;
    }
    return .undefined;
}

fn proxyRevocable(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike() or !args[1].isObjectLike()) {
        return vm.throwJsError("TypeError", "Cannot create proxy with a non-object as target or handler");
    }
    const pr = try vm.heap.newProxy(args[0], args[1]);
    const revoke_fn = try vm.heap.newBuiltin("", proxyRevokeFn, @ptrCast(pr), 0);
    const out = try vm.heap.newObject(vm.object_proto);
    try out.set(vm.heap.alloc(), "proxy", .{ .proxy = pr });
    try out.set(vm.heap.alloc(), "revoke", .{ .native_fn = revoke_fn });
    return .{ .object = out };
}

fn reflectGet(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.get called on non-object");
    }
    const prop = if (args.len > 1) args[1] else .undefined;
    const receiver = if (args.len > 2) args[2] else args[0];
    return try vm.getPropertyWithReceiver(args[0], prop, receiver);
}

fn reflectSet(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.set called on non-object");
    }
    const prop = if (args.len > 1) args[1] else .undefined;
    const val = if (args.len > 2) args[2] else .undefined;
    const receiver = if (args.len > 3) args[3] else args[0];
    const ok = try vm.setPropertyChecked(args[0], prop, val, receiver);
    return .{ .bool_val = ok };
}

fn reflectHas(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.has called on non-object");
    }
    const prop = if (args.len > 1) args[1] else .undefined;
    return .{ .bool_val = try vm.hasProperty(args[0], prop) };
}

fn reflectDeleteProperty(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.deleteProperty called on non-object");
    }
    const prop = if (args.len > 1) args[1] else .undefined;
    return .{ .bool_val = try vm.deleteProperty(args[0], prop) };
}

fn reflectOwnKeys(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.ownKeys called on non-object");
    }
    return .{ .array = try vm.ownKeys(args[0]) };
}

fn reflectApply(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 3 or !args[0].isCallable()) {
        return vm.throwJsError("TypeError", "Reflect.apply target is not callable");
    }
    if (!args[2].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.apply argumentsList must be an object");
    }
    const this_arg = args[1];
    const call_args = try function.listFromArrayLike(vm, args[2]);
    return try vm.callValue(args[0], this_arg, call_args.items.items);
}

fn reflectConstruct(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isConstructor()) {
        return vm.throwJsError("TypeError", "Reflect.construct target is not a constructor");
    }
    if (!args[1].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.construct argumentsList must be an object");
    }
    const new_target = if (args.len > 2) args[2] else args[0];
    if (!new_target.isConstructor()) {
        return vm.throwJsError("TypeError", "Reflect.construct newTarget is not a constructor");
    }
    const call_args = try function.listFromArrayLike(vm, args[1]);
    return try vm.constructValueWithNewTarget(args[0], call_args.items.items, new_target);
}

fn reflectDefineProperty(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 3 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.defineProperty called on non-object");
    }
    const ok = try object.definePropertyInternal(vm, args[0], args[1], args[2]);
    return .{ .bool_val = ok };
}

fn reflectGetOwnPropertyDescriptor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.getOwnPropertyDescriptor called on non-object");
    }
    return try object.getOwnPropDescInternal(vm, args[0], args[1]);
}

fn reflectGetPrototypeOf(vm_ptr: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.getPrototypeOf called on non-object");
    }
    return try object.objectGetPrototypeOf(vm_ptr, ctx, this_val, args);
}

fn reflectSetPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.setPrototypeOf called on non-object");
    }
    const new_proto: ?*value.JsObject = if (args[1] == .null_val)
        null
    else
        try objects.ensureProps(vm, args[1]) orelse return vm.throwJsError("TypeError", "Reflect.setPrototypeOf prototype must be an Object or null");
    return .{ .bool_val = try objects.setProto(vm, args[0], new_proto) };
}

fn reflectIsExtensible(vm_ptr: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.isExtensible called on non-object");
    }
    return try object.objectIsExtensible(vm_ptr, ctx, this_val, args);
}

fn reflectPreventExtensions(vm_ptr: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.preventExtensions called on non-object");
    }
    _ = try object.objectPreventExtensions(vm_ptr, ctx, this_val, args);
    return .{ .bool_val = true };
}
