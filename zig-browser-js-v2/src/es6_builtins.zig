//! ES6 meta-programming, property descriptors, WeakMap/WeakSet, Proxy/Reflect,
//! and Generator.prototype built-ins.

const std = @import("std");
const builtins = @import("builtins.zig");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");
const install_fn = @import("install.zig");
const objects = vm_mod.objects;

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

pub fn install(vm: *Vm, object_ctor: *value.JsNativeFn) vm_mod.Error!void {
    // Object descriptor, integrity, and prototype statics
    try install_fn.method(vm, object_ctor.props.?, "freeze", 1, objectFreeze);
    try install_fn.method(vm, object_ctor.props.?, "isFrozen", 1, objectIsFrozen);
    try install_fn.method(vm, object_ctor.props.?, "seal", 1, objectSeal);
    try install_fn.method(vm, object_ctor.props.?, "isSealed", 1, objectIsSealed);
    try install_fn.method(vm, object_ctor.props.?, "preventExtensions", 1, objectPreventExtensions);
    try install_fn.method(vm, object_ctor.props.?, "isExtensible", 1, objectIsExtensible);
    try install_fn.method(vm, object_ctor.props.?, "defineProperty", 3, objectDefineProperty);
    try install_fn.method(vm, object_ctor.props.?, "defineProperties", 2, objectDefineProperties);
    try install_fn.method(vm, object_ctor.props.?, "getOwnPropertyDescriptor", 2, objectGetOwnPropertyDescriptor);
    try install_fn.method(vm, object_ctor.props.?, "getOwnPropertyDescriptors", 1, objectGetOwnPropertyDescriptors);
    try install_fn.method(vm, object_ctor.props.?, "getOwnPropertyNames", 1, objectGetOwnPropertyNames);
    try install_fn.method(vm, object_ctor.props.?, "getPrototypeOf", 1, objectGetPrototypeOf);
    try install_fn.method(vm, object_ctor.props.?, "setPrototypeOf", 2, objectSetPrototypeOf);

    // WeakMap
    try install_fn.method(vm, vm.weak_map_proto, "get", 1, weakMapGet);
    try install_fn.method(vm, vm.weak_map_proto, "set", 2, weakMapSet);
    try install_fn.method(vm, vm.weak_map_proto, "has", 1, weakMapHas);
    try install_fn.method(vm, vm.weak_map_proto, "delete", 1, weakMapDelete);
    _ = try install_fn.constructor(vm, "WeakMap", 0, weakMapCtor, vm.weak_map_proto);

    // WeakSet
    try install_fn.method(vm, vm.weak_set_proto, "add", 1, weakSetAdd);
    try install_fn.method(vm, vm.weak_set_proto, "has", 1, weakSetHas);
    try install_fn.method(vm, vm.weak_set_proto, "delete", 1, weakSetDelete);
    _ = try install_fn.constructor(vm, "WeakSet", 0, weakSetCtor, vm.weak_set_proto);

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

    // Generator.prototype
    try install_fn.method(vm, vm.generator_proto, "next", 1, generatorNext);
    try install_fn.method(vm, vm.generator_proto, "return", 1, generatorReturn);
    try install_fn.method(vm, vm.generator_proto, "throw", 1, generatorThrow);
    try install_fn.symbolMethod(vm, vm.generator_proto, vm.sym_iterator, "[Symbol.iterator]", generatorReturnThis);
}

/// Charge a look at every property of `val`.
fn chargeProps(vm: *Vm, val: Value) vm_mod.Error!void {
    const special = if (val == .array) if (val.array.sparse) |s| s.special.count() else 0 else 0;
    const named = if (objects.props(val)) |pr| pr.props.items.len + pr.symbol_props.items.len else 0;
    try vm.chargeSearch(special + named, 0);
}

fn objectFreeze(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .undefined;
    try chargeProps(vmFromOpaque(vm_ptr), args[0]);
    switch (args[0]) {
        .object => |o| o.freeze(),
        .array => |a| {
            a.frozen = true;
            a.sealed = true;
            a.extensible = false;
            if (a.props) |pr| pr.freeze();
        },
        else => {
            const vm = vmFromOpaque(vm_ptr);
            if (args[0] == .function) if (args[0].function.prototype) |proto| {
                _ = try objects.storePrototype(vm, args[0].function, proto.asValue(), false);
            };
            if (try objects.ensureProps(vm, args[0])) |pr| pr.freeze();
        },
    }
    return args[0];
}

fn objectIsFrozen(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    try chargeProps(vmFromOpaque(vm_ptr), args[0]);
    return .{ .bool_val = switch (args[0]) {
        .object => |o| o.isFrozen(),
        .array => |a| a.isLocked(.frozen) and (a.props == null or a.props.?.isFrozen()),
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => true,
        else => if (objects.props(args[0])) |pr| pr.isFrozen() else false,
    } };
}

fn objectSeal(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .undefined;
    try chargeProps(vmFromOpaque(vm_ptr), args[0]);
    switch (args[0]) {
        .object => |o| o.seal(),
        .array => |a| {
            a.sealed = true;
            a.extensible = false;
            if (a.props) |pr| pr.seal();
        },
        else => if (try objects.ensureProps(vmFromOpaque(vm_ptr), args[0])) |pr| pr.seal(),
    }
    return args[0];
}

fn objectIsSealed(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    try chargeProps(vmFromOpaque(vm_ptr), args[0]);
    return .{ .bool_val = switch (args[0]) {
        .object => |o| o.isSealed(),
        .array => |a| a.isLocked(.sealed) and (a.props == null or a.props.?.isSealed()),
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => true,
        else => if (objects.props(args[0])) |pr| pr.isSealed() else false,
    } };
}

fn objectPreventExtensions(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .undefined;
    switch (args[0]) {
        .object => |o| o.extensible = false,
        .array => |a| {
            a.extensible = false;
            if (a.props) |pr| pr.extensible = false;
        },
        else => if (try objects.ensureProps(vmFromOpaque(vm_ptr), args[0])) |pr| {
            pr.extensible = false;
        },
    }
    return args[0];
}

fn objectIsExtensible(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = switch (args[0]) {
        .object => |o| o.extensible and !o.frozen and !o.sealed,
        .array => |a| a.extensible and !a.frozen and !a.sealed,
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => false,
        else => if (objects.props(args[0])) |pr| pr.extensible else true,
    } };
}

fn parsePropDescriptor(vm: *Vm, desc_val: Value) vm_mod.Error!value.PropDescriptorInput {
    if (!desc_val.isObjectLike()) {
        return vm.throwJsError("TypeError", "Property description must be an object");
    }
    var out: value.PropDescriptorInput = .{};

    const k_value = Value{ .string = try vm.heap.newString("value") };
    if (try vm.hasProperty(desc_val, k_value)) {
        out.has_value = true;
        out.val = try vm.getProperty(desc_val, k_value);
    }
    const k_writable = Value{ .string = try vm.heap.newString("writable") };
    if (try vm.hasProperty(desc_val, k_writable)) {
        out.has_writable = true;
        out.writable = (try vm.getProperty(desc_val, k_writable)).isTruthy();
    }
    const k_enum = Value{ .string = try vm.heap.newString("enumerable") };
    if (try vm.hasProperty(desc_val, k_enum)) {
        out.has_enumerable = true;
        out.enumerable = (try vm.getProperty(desc_val, k_enum)).isTruthy();
    }
    const k_conf = Value{ .string = try vm.heap.newString("configurable") };
    if (try vm.hasProperty(desc_val, k_conf)) {
        out.has_configurable = true;
        out.configurable = (try vm.getProperty(desc_val, k_conf)).isTruthy();
    }
    const k_get = Value{ .string = try vm.heap.newString("get") };
    if (try vm.hasProperty(desc_val, k_get)) {
        const gv = try vm.getProperty(desc_val, k_get);
        if (gv != .undefined and !gv.isCallable()) {
            return vm.throwJsError("TypeError", "Getter must be a function");
        }
        out.has_get = true;
        out.getter = if (gv == .undefined) null else gv;
    }
    const k_set = Value{ .string = try vm.heap.newString("set") };
    if (try vm.hasProperty(desc_val, k_set)) {
        const sv = try vm.getProperty(desc_val, k_set);
        if (sv != .undefined and !sv.isCallable()) {
            return vm.throwJsError("TypeError", "Setter must be a function");
        }
        out.has_set = true;
        out.setter = if (sv == .undefined) null else sv;
    }
    if (out.isAccessor() and out.isData()) {
        return vm.throwJsError("TypeError", "Invalid property descriptor: cannot specify both accessors and value/writable");
    }
    return out;
}

fn definePropertyInternal(vm: *Vm, target: Value, prop_key: Value, desc_val: Value) vm_mod.Error!bool {
    const desc = try parsePropDescriptor(vm, desc_val);
    if (target == .proxy) return vm.throwJsError("TypeError", "Object.defineProperty called on a proxy");
    return try objects.defineOwnProperty(vm, target, prop_key, desc);
}

fn objectDefineProperty(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 3 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Object.defineProperty called on non-object");
    }
    const ok = try definePropertyInternal(vm, args[0], args[1], args[2]);
    if (!ok) {
        return vm.throwJsError("TypeError", "Cannot define property");
    }
    return args[0];
}

pub fn definePropertiesOnTarget(vm: *Vm, target: Value, props_arg: Value) vm_mod.Error!void {
    if (props_arg.isNullish()) {
        return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    }
    if (props_arg == .object) {
        var props = try vm_mod.OwnProps.init(vm, props_arg.object);
        defer props.deinit();
        while (try props.next()) |p| {
            const k: Value = if (p.sym) |sym| .{ .symbol = sym } else .{ .string = try vm.heap.newString(p.key) };
            const dv = try props.read(p);
            const ok = try definePropertyInternal(vm, target, k, dv);
            if (!ok) return vm.throwJsError("TypeError", "Cannot define property");
        }
    }
}

fn objectDefineProperties(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Object.defineProperties called on non-object");
    }
    try definePropertiesOnTarget(vm, args[0], args[1]);
    return args[0];
}

fn buildDescriptorObject(vm: *Vm, val: Value, getter: ?Value, setter: ?Value, writable: bool, enumerable: bool, configurable: bool) vm_mod.Error!Value {
    const d = try vm.heap.newObject(vm.object_proto);
    if (getter != null or setter != null) {
        try d.set(vm.heap.alloc(), "get", getter orelse .undefined);
        try d.set(vm.heap.alloc(), "set", setter orelse .undefined);
    } else {
        try d.set(vm.heap.alloc(), "value", val);
        try d.set(vm.heap.alloc(), "writable", .{ .bool_val = writable });
    }
    try d.set(vm.heap.alloc(), "enumerable", .{ .bool_val = enumerable });
    try d.set(vm.heap.alloc(), "configurable", .{ .bool_val = configurable });
    return .{ .object = d };
}

fn getOwnPropDescInternal(vm: *Vm, target: Value, key_val: Value) vm_mod.Error!Value {
    if (key_val == .symbol) {
        const pr = objects.props(target) orelse return .undefined;
        const p = try vm.findOwnSymbol(pr, key_val.symbol) orelse return .undefined;
        return try buildDescriptorObject(vm, p.val, p.getter, p.setter, p.writable, p.enumerable, p.configurable);
    }
    const key = (try vm.valueToString(key_val)).bytes;
    const p = try objects.ownProperty(vm, target, key) orelse return .undefined;
    return try buildDescriptorObject(vm, p.val, p.getter, p.setter, p.writable, p.enumerable, p.configurable);
}

fn objectGetOwnPropertyDescriptor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    }
    return try getOwnPropDescInternal(vm, args[0], if (args.len > 1) args[1] else .undefined);
}

fn objectGetOwnPropertyDescriptors(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    }
    const out = try vm.heap.newObject(vm.object_proto);
    const keys = try vm.ownKeys(args[0]);
    for (keys.items.items) |k| {
        const desc = try getOwnPropDescInternal(vm, args[0], k);
        if (desc != .undefined) {
            try vm.setProperty(.{ .object = out }, k, desc);
        }
    }
    return .{ .object = out };
}

fn objectGetOwnPropertyNames(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    }
    const keys = try vm.ownKeys(args[0]);
    const out = try vm.heap.newArray();
    for (keys.items.items) |k| {
        if (k == .string) try out.items.append(vm.heap.alloc(), k);
    }
    return .{ .array = out };
}

fn objectGetPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    }
    const target = if (args[0] == .proxy) args[0].proxy.target else args[0];
    return if (objects.protoOf(vm, target)) |proto| proto.asValue() else .null_val;
}

fn objectSetPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Object.setPrototypeOf called on non-object");
    }
    const new_proto: ?*value.JsObject = if (args[1] == .null_val)
        null
    else
        try objects.ensureProps(vm, args[1]) orelse return vm.throwJsError("TypeError", "Object prototype may only be an Object or null");
    if (!try objects.setProto(vm, args[0], new_proto)) {
        return vm.throwJsError("TypeError", "Cannot set the prototype of this object");
    }
    return args[0];
}

// ---------------------------------------------------------------------------
// WeakMap & WeakSet
// ---------------------------------------------------------------------------

fn weakMapCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const wm = try vm.heap.newWeakMap();
    if (args.len > 0 and !args[0].isNullish()) {
        const items = try vm.collectIterable(args[0]);
        for (items.items.items) |entry| {
            if (!entry.isObjectLike()) {
                return vm.throwJsError("TypeError", "Iterator value is not an entry object");
            }
            const k = try vm.getNamed(entry, "0");
            const v = try vm.getNamed(entry, "1");
            if (!k.isObjectLike()) {
                return vm.throwJsError("TypeError", "Invalid value used as weak map key");
            }
            try vm.chargeSearch(wm.entries.items.len, 0);
            wm.setBounded(vm.heap.alloc(), k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "WeakMap size limit exceeded"),
            };
        }
    }
    return .{ .weak_map = wm };
}

fn weakMapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.get called on non-WeakMap");
    if (args.len == 0) return .undefined;
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    return this_val.weak_map.get(args[0]) orelse .undefined;
}

fn weakMapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.has called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    return .{ .bool_val = this_val.weak_map.has(args[0]) };
}

fn weakMapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.set called on non-WeakMap");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    if (!k.isObjectLike()) {
        return vm.throwJsError("TypeError", "Invalid value used as weak map key");
    }
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    this_val.weak_map.setBounded(vm.heap.alloc(), k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "WeakMap size limit exceeded"),
    };
    return this_val;
}

fn weakMapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.delete called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    try vm.chargeBytes(this_val.weak_map.entries.items.len * @sizeOf(value.MapEntry));
    return .{ .bool_val = this_val.weak_map.delete(args[0]) };
}

fn weakSetCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const ws = try vm.heap.newWeakSet();
    if (args.len > 0 and !args[0].isNullish()) {
        const items = try vm.collectIterable(args[0]);
        for (items.items.items) |it| {
            if (!it.isObjectLike()) {
                return vm.throwJsError("TypeError", "Invalid value used in weak set");
            }
            try vm.chargeSearch(ws.items.items.len, 0);
            ws.addBounded(vm.heap.alloc(), it, vm.limits.max_collection_entries) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "WeakSet size limit exceeded"),
            };
        }
    }
    return .{ .weak_set = ws };
}

fn weakSetAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.add called on non-WeakSet");
    const v = if (args.len > 0) args[0] else .undefined;
    if (!v.isObjectLike()) {
        return vm.throwJsError("TypeError", "Invalid value used in weak set");
    }
    try vm.chargeSearch(this_val.weak_set.items.items.len, 0);
    this_val.weak_set.addBounded(vm.heap.alloc(), v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "WeakSet size limit exceeded"),
    };
    return this_val;
}

fn weakSetHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.has called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_set.items.items.len, 0);
    return .{ .bool_val = this_val.weak_set.has(args[0]) };
}

fn weakSetDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.delete called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_set.items.items.len, 0);
    try vm.chargeBytes(this_val.weak_set.items.items.len * @sizeOf(Value));
    return .{ .bool_val = this_val.weak_set.delete(args[0]) };
}

// ---------------------------------------------------------------------------
// Proxy & Reflect
// ---------------------------------------------------------------------------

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
    const call_args = try builtins.listFromArrayLike(vm, args[2]);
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
    const call_args = try builtins.listFromArrayLike(vm, args[1]);
    return try vm.constructValueWithNewTarget(args[0], call_args.items.items, new_target);
}

fn reflectDefineProperty(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 3 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.defineProperty called on non-object");
    }
    const ok = try definePropertyInternal(vm, args[0], args[1], args[2]);
    return .{ .bool_val = ok };
}

fn reflectGetOwnPropertyDescriptor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.getOwnPropertyDescriptor called on non-object");
    }
    return try getOwnPropDescInternal(vm, args[0], args[1]);
}

fn reflectGetPrototypeOf(vm_ptr: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.getPrototypeOf called on non-object");
    }
    return try objectGetPrototypeOf(vm_ptr, ctx, this_val, args);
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
    return try objectIsExtensible(vm_ptr, ctx, this_val, args);
}

fn reflectPreventExtensions(vm_ptr: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 1 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.preventExtensions called on non-object");
    }
    _ = try objectPreventExtensions(vm_ptr, ctx, this_val, args);
    return .{ .bool_val = true };
}

// ---------------------------------------------------------------------------
// Generators
// ---------------------------------------------------------------------------

fn generatorReturnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
}

fn generatorNext(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .generator) return vm.throwJsError("TypeError", "Generator.prototype.next called on non-Generator");
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.stepGenerator(this_val.generator, .next, arg);
}

fn generatorReturn(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .generator) return vm.throwJsError("TypeError", "Generator.prototype.return called on non-Generator");
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.stepGenerator(this_val.generator, .return_val, arg);
}

fn generatorThrow(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .generator) return vm.throwJsError("TypeError", "Generator.prototype.throw called on non-Generator");
    const arg = if (args.len > 0) args[0] else .undefined;
    return try vm.stepGenerator(this_val.generator, .throw_err, arg);
}
