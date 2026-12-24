const std = @import("std");
const common = @import("common.zig");
const date = @import("date.zig");
const copy_props = @import("../vm/copy_props.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const copy_cost = common.copy_cost;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Object.prototype
    try install_fn.method(vm, vm.object_proto, "hasOwnProperty", 1, objectHasOwnProperty);
    try install_fn.method(vm, vm.object_proto, "isPrototypeOf", 1, objectIsPrototypeOf);
    try install_fn.method(vm, vm.object_proto, "propertyIsEnumerable", 1, objectPropertyIsEnumerable);
    try install_fn.method(vm, vm.object_proto, "toString", 0, objectToString);
    try install_fn.method(vm, vm.object_proto, "toLocaleString", 0, objectToLocaleString);
    try install_fn.method(vm, vm.object_proto, "valueOf", 0, objectValueOf);

    // Object constructor + statics
    const object_ctor = try install_fn.constructor(vm, "Object", 1, objectCtor, vm.object_proto);
    vm.object_ctor = object_ctor;
    try install_fn.method(vm, object_ctor.props.?, "keys", 1, objectKeys);
    try install_fn.method(vm, object_ctor.props.?, "values", 1, objectValues);
    try install_fn.method(vm, object_ctor.props.?, "entries", 1, objectEntries);
    try install_fn.method(vm, object_ctor.props.?, "fromEntries", 1, objectFromEntries);
    try install_fn.method(vm, object_ctor.props.?, "assign", 2, objectAssign);
    try install_fn.method(vm, object_ctor.props.?, "create", 2, objectCreate);
    try install_fn.method(vm, object_ctor.props.?, "hasOwn", 2, objectHasOwn);
    try install_fn.method(vm, object_ctor.props.?, "is", 2, objectIs);
    try install_fn.method(vm, object_ctor.props.?, "getOwnPropertySymbols", 1, objectGetOwnPropertySymbols);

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
}

fn objectCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const new_target = instances.takeNewTarget(vm);
    if (new_target != .undefined and !new_target.strictEquals(.{ .native_fn = vm.object_ctor })) {
        return .{ .object = try vm.heap.newObject(try instances.instanceProto(vm, new_target, .object_proto)) };
    }
    if (args.len > 0 and !args[0].isNullish()) return try vm.toObject(args[0]);
    return .{ .object = try vm.heap.newObject(vm.object_proto) };
}

fn hasOwn(vm: *Vm, target: Value, key: Value) vm_mod.Error!bool {
    if (key == .symbol) {
        return if (objects.props(target)) |pr| try vm.findOwnSymbol(pr, key.symbol) != null else false;
    }
    return try objects.ownProperty(vm, target, (try vm.valueToString(key)).bytes) != null;
}

fn requireObjectCoercible(vm: *Vm, val: Value) vm_mod.Error!void {
    if (val.isNullish()) return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
}

fn objectHasOwnProperty(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    try requireObjectCoercible(vm, this_val);
    return .{ .bool_val = try hasOwn(vm, this_val, if (args.len > 0) args[0] else .undefined) };
}

fn objectHasOwn(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const target = if (args.len > 0) args[0] else .undefined;
    try requireObjectCoercible(vm, target);
    return .{ .bool_val = try hasOwn(vm, target, if (args.len > 1) args[1] else .undefined) };
}

fn objectPropertyIsEnumerable(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    try requireObjectCoercible(vm, this_val);
    const key = if (args.len > 0) args[0] else .undefined;
    if (key == .symbol) {
        const pr = objects.props(this_val) orelse return .{ .bool_val = false };
        const p = try vm.findOwnSymbol(pr, key.symbol) orelse return .{ .bool_val = false };
        return .{ .bool_val = p.enumerable };
    }
    const p = try objects.ownProperty(vm, this_val, (try vm.valueToString(key)).bytes) orelse return .{ .bool_val = false };
    return .{ .bool_val = p.enumerable };
}

fn objectIsPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or !args[0].isObjectLike()) return .{ .bool_val = false };
    try requireObjectCoercible(vm, this_val);
    const target = objects.props(this_val) orelse return .{ .bool_val = false };
    var cur = objects.protoOf(vm, args[0]);
    while (cur) |p| : (cur = p.proto) {
        try vm.chargeElements(1);
        if (p == target) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn objectValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return try vmFromOpaque(vm_ptr).toObject(this_val);
}

fn objectToLocaleString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const to_string = try vm.getNamed(this_val, "toString");
    return try vm.callValue(to_string, this_val, &.{});
}

fn objectIs(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const a = if (args.len > 0) args[0] else .undefined;
    const b = if (args.len > 1) args[1] else .undefined;
    if (a == .number and b == .number and a.number == 0 and b.number == 0) {
        return .{ .bool_val = std.math.signbit(a.number) == std.math.signbit(b.number) };
    }
    if (a == .number) return .{ .bool_val = a.sameValueZero(b) };
    return .{ .bool_val = try vmFromOpaque(vm_ptr).strictEqualsCharged(a, b) };
}

pub fn objectToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    switch (this_val) {
        .undefined => return .{ .string = try vm.heap.newString("[object Undefined]") },
        .null_val => return .{ .string = try vm.heap.newString("[object Null]") },
        else => {},
    }
    const tag_val = try vm.getSymbolProperty(this_val, vm.sym_to_string_tag);
    if (tag_val == .string) {
        const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{tag_val.string.bytes});
        defer vm.backing.free(formatted);
        return .{ .string = try vm.heap.newString(formatted) };
    }
    const default_tag: []const u8 = switch (this_val) {
        .undefined => "Undefined",
        .null_val => "Null",
        .bool_val => "Boolean",
        .number => "Number",
        .string => "String",
        .symbol => "Symbol",
        .array => "Array",
        .function, .native_fn => "Function",
        .map => "Map",
        .set => "Set",
        .promise => "Promise",
        .regexp => "RegExp",
        .err => "Error",
        .url => "URL",
        .url_search_params => "URLSearchParams",
        .array_buffer, .data_view, .typed_array => "Object",
        .text_encoder => "TextEncoder",
        .text_decoder => "TextDecoder",
        .weak_map => "WeakMap",
        .weak_set => "WeakSet",
        .proxy => "Object",
        .generator => "Generator",
        .async_generator => "AsyncGenerator",
        .bigint => "BigInt",
        .object => |o| if (o.primitive()) |p| switch (p) {
            .bool_val => "Boolean",
            .number => "Number",
            .string => "String",
            else => "Object",
        } else if (o.is_arguments) "Arguments" else if (date.DateSlot.of(this_val) != null) "Date" else "Object",
    };
    const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{default_tag});
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn objectGetOwnPropertySymbols(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const target = if (args.len > 0) args[0] else .undefined;
    try requireObjectCoercible(vm, target);
    const out = try vm.heap.newArray();
    if (objects.props(target)) |pr| {
        try vm.chargeElements(copy_cost * pr.symbol_props.items.len);
        for (pr.symbol_props.items) |p| try out.items.append(vm.heap.alloc(), .{ .symbol = p.sym });
    }
    return .{ .array = out };
}

fn objectKeys(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const target = if (args.len > 0) args[0] else .undefined;
    try requireObjectCoercible(vm, target);
    const out = try vm.heap.newArray();
    try objects.enumerableKeys(vm, target, out);
    return .{ .array = out };
}

fn objectValues(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            var props = try copy_props.OwnProps.init(vm, o);
            defer props.deinit();
            while (try props.next()) |p| {
                if (p.sym != null) break;
                try out.items.append(vm.heap.alloc(), try props.read(p));
            }
        },
        .array => |a| {
            try vm.chargeElements(copy_cost * a.items.items.len);
            for (a.items.items) |it| {
                try out.items.append(vm.heap.alloc(), it);
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) {
                    const v = try vm.getProperty(args[0], k);
                    try out.items.append(vm.heap.alloc(), v);
                }
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectEntries(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            var props = try copy_props.OwnProps.init(vm, o);
            defer props.deinit();
            while (try props.next()) |p| {
                if (p.sym != null) break;
                const v = try props.read(p);
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(p.key) });
                try pair.items.append(vm.heap.alloc(), v);
                try out.items.append(vm.heap.alloc(), .{ .array = pair });
            }
        },
        .array => |a| {
            var buf: [32]u8 = undefined;
            for (a.items.items, 0..) |it, i| {
                const k = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(k) });
                try pair.items.append(vm.heap.alloc(), it);
                try out.items.append(vm.heap.alloc(), .{ .array = pair });
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) {
                    const v = try vm.getProperty(args[0], k);
                    const pair = try vm.heap.newArray();
                    try pair.items.append(vm.heap.alloc(), k);
                    try pair.items.append(vm.heap.alloc(), v);
                    try out.items.append(vm.heap.alloc(), .{ .array = pair });
                }
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectFromEntries(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Object.fromEntries requires an iterable");
    }
    const obj = try vm.heap.newObject(vm.object_proto);
    switch (args[0]) {
        .array => |arr| {
            // Converting a key can call script that changes `arr`.
            var i: usize = 0;
            while (arr.at(i)) |entry| : (i += 1) try setFromEntry(vm, obj, entry);
        },
        .map => |m| {
            var i: usize = 0;
            while (i < m.entries.items.len) : (i += 1) {
                const e = m.entries.items[i];
                const ks = try vm.valueToString(e.key);
                try vm.storeProp(obj, ks.bytes, e.val);
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                try vm.storeProp(obj, e.key, .{ .string = try vm.heap.newString(e.val) });
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |entry| try setFromEntry(vm, obj, entry);
        },
    }
    return .{ .object = obj };
}

pub fn entryPart(vm: *Vm, entry: *const value.JsObject, name: []const u8) vm_mod.Error!Value {
    return if (try vm.find(entry, name)) |p| p.val else .undefined;
}

fn setFromEntry(vm: *Vm, obj: *value.JsObject, entry: Value) vm_mod.Error!void {
    const k_val: Value, const v_val: Value = switch (entry) {
        .array => |a| .{ a.at(0) orelse .undefined, a.at(1) orelse .undefined },
        .object => |o| .{ try entryPart(vm, o, "0"), try entryPart(vm, o, "1") },
        else => return vm.throwJsError("TypeError", "Iterator value is not an entry object"),
    };
    const ks = try vm.valueToString(k_val);
    try vm.storeProp(obj, ks.bytes, v_val);
}

fn objectAssign(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .object) {
        return vm.throwJsError("TypeError", "Object.assign target must be an object");
    }
    const target = args[0].object;
    for (args[1..]) |src| {
        if (src == .object) {
            try vm.copyOwnProps(target, src.object);
        }
    }
    return .{ .object = target };
}

fn objectCreate(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const proto_arg = if (args.len > 0) args[0] else .undefined;
    const proto: ?*value.JsObject = if (proto_arg == .null_val)
        null
    else
        try objects.ensureProps(vm, proto_arg) orelse return vm.throwJsError("TypeError", "Object.create prototype must be an object or null");
    const obj = try vm.heap.newObject(proto);
    const res = Value{ .object = obj };
    if (args.len > 1 and args[1] != .undefined) {
        try definePropertiesOnTarget(vm, res, args[1]);
    }
    return res;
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

pub fn objectPreventExtensions(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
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

pub fn objectIsExtensible(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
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

pub fn definePropertyInternal(vm: *Vm, target: Value, prop_key: Value, desc_val: Value) vm_mod.Error!bool {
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
        var props = try copy_props.OwnProps.init(vm, props_arg.object);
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

pub fn getOwnPropDescInternal(vm: *Vm, target: Value, key_val: Value) vm_mod.Error!Value {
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

pub fn objectGetPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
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
