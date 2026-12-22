//! ES6 meta-programming, property descriptors, WeakMap/WeakSet, Proxy/Reflect,
//! and Generator.prototype built-ins.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn addNative(vm: *Vm, obj: *value.JsObject, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newNativeFn(name, func, null);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn addFnStatic(vm: *Vm, fn_obj: *value.JsNativeFn, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    if (fn_obj.props == null) fn_obj.props = try vm.heap.newObject(vm.object_proto);
    const nf = try vm.heap.newNativeFn(name, func, null);
    try fn_obj.props.?.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn addFnStaticVal(vm: *Vm, fn_obj: *value.JsNativeFn, name: []const u8, val: Value) vm_mod.Error!void {
    if (fn_obj.props == null) fn_obj.props = try vm.heap.newObject(vm.object_proto);
    try fn_obj.props.?.set(vm.heap.alloc(), name, val);
}

pub fn install(vm: *Vm, object_ctor: *value.JsNativeFn) vm_mod.Error!void {
    // Object descriptor, integrity, and prototype statics
    try addFnStatic(vm, object_ctor, "freeze", objectFreeze);
    try addFnStatic(vm, object_ctor, "isFrozen", objectIsFrozen);
    try addFnStatic(vm, object_ctor, "seal", objectSeal);
    try addFnStatic(vm, object_ctor, "isSealed", objectIsSealed);
    try addFnStatic(vm, object_ctor, "preventExtensions", objectPreventExtensions);
    try addFnStatic(vm, object_ctor, "isExtensible", objectIsExtensible);
    try addFnStatic(vm, object_ctor, "defineProperty", objectDefineProperty);
    try addFnStatic(vm, object_ctor, "defineProperties", objectDefineProperties);
    try addFnStatic(vm, object_ctor, "getOwnPropertyDescriptor", objectGetOwnPropertyDescriptor);
    try addFnStatic(vm, object_ctor, "getOwnPropertyDescriptors", objectGetOwnPropertyDescriptors);
    try addFnStatic(vm, object_ctor, "getOwnPropertyNames", objectGetOwnPropertyNames);
    try addFnStatic(vm, object_ctor, "getPrototypeOf", objectGetPrototypeOf);
    try addFnStatic(vm, object_ctor, "setPrototypeOf", objectSetPrototypeOf);

    // WeakMap
    try addNative(vm, vm.weak_map_proto, "get", weakMapGet);
    try addNative(vm, vm.weak_map_proto, "set", weakMapSet);
    try addNative(vm, vm.weak_map_proto, "has", weakMapHas);
    try addNative(vm, vm.weak_map_proto, "delete", weakMapDelete);
    const weak_map_ctor = try vm.heap.newNativeFn("WeakMap", weakMapCtor, null);
    try addFnStaticVal(vm, weak_map_ctor, "prototype", .{ .object = vm.weak_map_proto });
    try vm.setGlobal("WeakMap", .{ .native_fn = weak_map_ctor });

    // WeakSet
    try addNative(vm, vm.weak_set_proto, "add", weakSetAdd);
    try addNative(vm, vm.weak_set_proto, "has", weakSetHas);
    try addNative(vm, vm.weak_set_proto, "delete", weakSetDelete);
    const weak_set_ctor = try vm.heap.newNativeFn("WeakSet", weakSetCtor, null);
    try addFnStaticVal(vm, weak_set_ctor, "prototype", .{ .object = vm.weak_set_proto });
    try vm.setGlobal("WeakSet", .{ .native_fn = weak_set_ctor });

    // Proxy
    const proxy_ctor = try vm.heap.newNativeFn("Proxy", proxyCtor, null);
    try addFnStatic(vm, proxy_ctor, "revocable", proxyRevocable);
    try vm.setGlobal("Proxy", .{ .native_fn = proxy_ctor });

    // Reflect
    const reflect_obj = try vm.heap.newObject(vm.object_proto);
    try addNative(vm, reflect_obj, "get", reflectGet);
    try addNative(vm, reflect_obj, "set", reflectSet);
    try addNative(vm, reflect_obj, "has", reflectHas);
    try addNative(vm, reflect_obj, "deleteProperty", reflectDeleteProperty);
    try addNative(vm, reflect_obj, "ownKeys", reflectOwnKeys);
    try addNative(vm, reflect_obj, "apply", reflectApply);
    try addNative(vm, reflect_obj, "construct", reflectConstruct);
    try addNative(vm, reflect_obj, "defineProperty", reflectDefineProperty);
    try addNative(vm, reflect_obj, "getOwnPropertyDescriptor", reflectGetOwnPropertyDescriptor);
    try addNative(vm, reflect_obj, "getPrototypeOf", reflectGetPrototypeOf);
    try addNative(vm, reflect_obj, "setPrototypeOf", reflectSetPrototypeOf);
    try addNative(vm, reflect_obj, "isExtensible", reflectIsExtensible);
    try addNative(vm, reflect_obj, "preventExtensions", reflectPreventExtensions);
    try vm.setGlobal("Reflect", .{ .object = reflect_obj });

    // Generator.prototype
    try addNative(vm, vm.generator_proto, "next", generatorNext);
    try addNative(vm, vm.generator_proto, "return", generatorReturn);
    try addNative(vm, vm.generator_proto, "throw", generatorThrow);
    const gen_self_iter = try vm.heap.newNativeFn("[Symbol.iterator]", generatorReturnThis, null);
    try vm.generator_proto.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = gen_self_iter });
}

fn objectFreeze(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .undefined;
    switch (args[0]) {
        .object => |o| o.freeze(),
        .array => |a| {
            a.frozen = true;
            a.sealed = true;
            a.extensible = false;
            if (a.props) |pr| pr.freeze();
        },
        .function => |f| {
            if (f.props) |pr| pr.freeze();
        },
        else => {},
    }
    return args[0];
}

fn objectIsFrozen(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    return .{ .bool_val = switch (args[0]) {
        .object => |o| o.isFrozen(),
        .array => |a| a.frozen or (!a.extensible and a.items.items.len == 0),
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => true,
        else => false,
    } };
}

fn objectSeal(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .undefined;
    switch (args[0]) {
        .object => |o| o.seal(),
        .array => |a| {
            a.sealed = true;
            a.extensible = false;
            if (a.props) |pr| pr.seal();
        },
        .function => |f| {
            if (f.props) |pr| pr.seal();
        },
        else => {},
    }
    return args[0];
}

fn objectIsSealed(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    return .{ .bool_val = switch (args[0]) {
        .object => |o| o.isSealed(),
        .array => |a| a.sealed or a.frozen or (!a.extensible and a.items.items.len == 0),
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => true,
        else => false,
    } };
}

fn objectPreventExtensions(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .undefined;
    switch (args[0]) {
        .object => |o| o.extensible = false,
        .array => |a| {
            a.extensible = false;
            if (a.props) |pr| pr.extensible = false;
        },
        else => {},
    }
    return args[0];
}

fn objectIsExtensible(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = switch (args[0]) {
        .object => |o| o.extensible and !o.frozen and !o.sealed,
        .array => |a| a.extensible and !a.frozen and !a.sealed,
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => false,
        else => true,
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
    const backing_obj: *value.JsObject = switch (target) {
        .object => |o| o,
        .function => |f| blk: {
            if (f.props == null) f.props = try vm.heap.newObject(vm.object_proto);
            break :blk f.props.?;
        },
        .native_fn => |nf| blk: {
            if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
            break :blk nf.props.?;
        },
        .array => |a| blk: {
            if (a.frozen) return false;
            if (a.props == null) a.props = try vm.heap.newObject(vm.object_proto);
            break :blk a.props.?;
        },
        else => return vm.throwJsError("TypeError", "Object.defineProperty called on non-object"),
    };
    if (prop_key == .symbol) {
        return try backing_obj.defineSymbolProperty(vm.heap.alloc(), prop_key.symbol, desc);
    }
    const ks = try vm.valueToString(prop_key);
    return try backing_obj.defineProperty(vm.heap.alloc(), ks.bytes, desc);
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
        for (props_arg.object.props.items) |p| {
            if (!p.enumerable) continue;
            const k = Value{ .string = try vm.heap.newString(p.key) };
            const dv = if (p.getter) |g| try vm.callValue(g, props_arg, &.{}) else p.val;
            const ok = try definePropertyInternal(vm, target, k, dv);
            if (!ok) return vm.throwJsError("TypeError", "Cannot define property");
        }
        for (props_arg.object.symbol_props.items) |sp| {
            if (!sp.enumerable) continue;
            const k = Value{ .symbol = sp.sym };
            const dv = if (sp.getter) |g| try vm.callValue(g, props_arg, &.{}) else sp.val;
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
        const obj_opt: ?*const value.JsObject = switch (target) {
            .object => |o| o,
            .function => |f| f.props,
            .native_fn => |nf| nf.props,
            .array => |a| a.props,
            else => null,
        };
        if (obj_opt) |o| {
            if (o.getOwnSymbolProp(key_val.symbol)) |sp| {
                return try buildDescriptorObject(vm, sp.val, sp.getter, sp.setter, sp.writable, sp.enumerable, sp.configurable);
            }
        }
        return .undefined;
    }
    const ks = try vm.valueToString(key_val);
    switch (target) {
        .object => |o| {
            if (o.getOwnProp(ks.bytes)) |pr| {
                return try buildDescriptorObject(vm, pr.val, pr.getter, pr.setter, pr.writable, pr.enumerable, pr.configurable);
            }
        },
        .array => |a| {
            if (std.mem.eql(u8, ks.bytes, "length")) {
                return try buildDescriptorObject(vm, .{ .number = @floatFromInt(a.items.items.len) }, null, null, !a.frozen, false, false);
            }
            if (std.fmt.parseInt(usize, ks.bytes, 10)) |idx| {
                if (idx < a.items.items.len) {
                    return try buildDescriptorObject(vm, a.items.items[idx], null, null, !a.frozen, true, !a.frozen and !a.sealed);
                }
            } else |_| {}
            if (a.props) |pr_obj| {
                if (pr_obj.getOwnProp(ks.bytes)) |pr| {
                    return try buildDescriptorObject(vm, pr.val, pr.getter, pr.setter, pr.writable, pr.enumerable, pr.configurable);
                }
            }
        },
        .function => |f| {
            if (f.props) |pr_obj| {
                if (pr_obj.getOwnProp(ks.bytes)) |pr| {
                    return try buildDescriptorObject(vm, pr.val, pr.getter, pr.setter, pr.writable, pr.enumerable, pr.configurable);
                }
            }
        },
        .native_fn => |nf| {
            if (nf.props) |pr_obj| {
                if (pr_obj.getOwnProp(ks.bytes)) |pr| {
                    return try buildDescriptorObject(vm, pr.val, pr.getter, pr.setter, pr.writable, pr.enumerable, pr.configurable);
                }
            }
        },
        else => {},
    }
    return .undefined;
}

fn objectGetOwnPropertyDescriptor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or args[0].isNullish()) return .undefined;
    return try getOwnPropDescInternal(vm, args[0], args[1]);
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
    return switch (args[0]) {
        .object => |o| if (o.proto) |pr| .{ .object = pr } else .null_val,
        .array => .{ .object = vm.array_proto },
        .function, .native_fn => .{ .object = vm.function_proto },
        .map => .{ .object = vm.map_proto },
        .set => .{ .object = vm.set_proto },
        .weak_map => .{ .object = vm.weak_map_proto },
        .weak_set => .{ .object = vm.weak_set_proto },
        .generator => .{ .object = vm.generator_proto },
        .promise => .{ .object = vm.promise_proto },
        .regexp => .{ .object = vm.regexp_proto },
        .bigint => .{ .object = vm.bigint_proto },
        else => .{ .object = vm.object_proto },
    };
}

fn objectSetPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isObjectLike()) {
        return vm.throwJsError("TypeError", "Object.setPrototypeOf called on non-object");
    }
    const new_proto: ?*value.JsObject = if (args[1] == .null_val)
        null
    else if (args[1] == .object)
        args[1].object
    else
        return vm.throwJsError("TypeError", "Object prototype may only be an Object or null");
    if (args[0] == .object) {
        if (!args[0].object.extensible) {
            return vm.throwJsError("TypeError", "Cannot set prototype of non-extensible object");
        }
        args[0].object.proto = new_proto;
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
            const k = try vm.getProperty(entry, .{ .string = try vm.heap.newString("0") });
            const v = try vm.getProperty(entry, .{ .string = try vm.heap.newString("1") });
            if (!k.isObjectLike()) {
                return vm.throwJsError("TypeError", "Invalid value used as weak map key");
            }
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
    return this_val.weak_map.get(args[0]) orelse .undefined;
}

fn weakMapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.has called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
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
    return .{ .bool_val = this_val.weak_set.has(args[0]) };
}

fn weakSetDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.delete called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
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
    const revoke_fn = try vm.heap.newNativeFn("revoke", proxyRevokeFn, @ptrCast(pr));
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
    var call_args: std.ArrayListUnmanaged(Value) = .empty;
    defer call_args.deinit(vm.backing);
    if (args[2] == .array) {
        for (args[2].array.items.items) |it| try call_args.append(vm.backing, it);
    } else {
        const len_v = try vm.getProperty(args[2], .{ .string = try vm.heap.newString("length") });
        const n = len_v.toNumber();
        const len: usize = if (std.math.isNan(n) or n <= 0) 0 else @intFromFloat(@min(@trunc(n), 4096.0));
        var buf: [32]u8 = undefined;
        for (0..len) |i| {
            const ks = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
            try call_args.append(vm.backing, try vm.getProperty(args[2], .{ .string = try vm.heap.newString(ks) }));
        }
    }
    return try vm.callValue(args[0], this_arg, call_args.items);
}

fn reflectConstruct(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len < 2 or !args[0].isCallable()) {
        return vm.throwJsError("TypeError", "Reflect.construct target is not a constructor");
    }
    if (!args[1].isObjectLike()) {
        return vm.throwJsError("TypeError", "Reflect.construct argumentsList must be an object");
    }
    const new_target = if (args.len > 2) args[2] else args[0];
    if (!new_target.isCallable()) {
        return vm.throwJsError("TypeError", "Reflect.construct newTarget is not a constructor");
    }
    var call_args: std.ArrayListUnmanaged(Value) = .empty;
    defer call_args.deinit(vm.backing);
    if (args[1] == .array) {
        for (args[1].array.items.items) |it| try call_args.append(vm.backing, it);
    } else {
        const len_v = try vm.getProperty(args[1], .{ .string = try vm.heap.newString("length") });
        const n = len_v.toNumber();
        const len: usize = if (std.math.isNan(n) or n <= 0) 0 else @intFromFloat(@min(@trunc(n), 4096.0));
        var buf: [32]u8 = undefined;
        for (0..len) |i| {
            const ks = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
            try call_args.append(vm.backing, try vm.getProperty(args[1], .{ .string = try vm.heap.newString(ks) }));
        }
    }
    return try vm.constructValueWithNewTarget(args[0], call_args.items, new_target);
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
    else if (args[1] == .object)
        args[1].object
    else
        return vm.throwJsError("TypeError", "Reflect.setPrototypeOf prototype must be an Object or null");
    if (args[0] == .object) {
        if (!args[0].object.extensible) return .{ .bool_val = false };
        args[0].object.proto = new_proto;
        return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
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
