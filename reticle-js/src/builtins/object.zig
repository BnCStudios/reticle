//! The Object constructor and `Object.prototype`. Everything goes through the
//! essential internal methods in `vm/`, so that every kind of object behaves the
//! same; plain objects take a shorter way where script cannot tell.

const std = @import("std");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const date = @import("date.zig");
const copy_props = @import("../vm/copy_props.zig");
const descriptors = @import("../vm/descriptors.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const integrity = @import("../vm/integrity.zig");
const legacy = @import("object_legacy.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const proto = vm.realm.object_proto;
    const ctor = try install_fn.constructor(vm, "Object", 1, native(construct), proto);
    vm.realm.object_ctor = ctor;
    const Entry = struct { []const u8, u8, value.NativeFnPtr };
    for ([_]Entry{
        .{ "hasOwnProperty", 1, native(hasOwnProperty) },
        .{ "isPrototypeOf", 1, native(isPrototypeOf) },
        .{ "propertyIsEnumerable", 1, native(propertyIsEnumerable) },
        .{ "toLocaleString", 0, native(toLocaleString) },
        .{ "toString", 0, objectToString },
        .{ "valueOf", 0, native(valueOf) },
    }) |m| try install_fn.method(vm, proto, m[0], m[1], m[2]);
    try legacy.install(vm);
    for ([_]Entry{
        .{ "assign", 2, native(assign) },
        .{ "create", 2, native(create) },
        .{ "defineProperties", 2, native(definePropertiesMethod) },
        .{ "defineProperty", 3, native(defineProperty) },
        .{ "entries", 1, native(list(.entries)) },
        .{ "freeze", 1, native(setLevel(.frozen)) },
        .{ "fromEntries", 1, native(fromEntries) },
        .{ "getOwnPropertyDescriptor", 2, native(getOwnPropertyDescriptor) },
        .{ "getOwnPropertyDescriptors", 1, native(getOwnPropertyDescriptors) },
        .{ "getOwnPropertyNames", 1, native(ownKeysOf(.string)) },
        .{ "getOwnPropertySymbols", 1, native(ownKeysOf(.symbol)) },
        .{ "getPrototypeOf", 1, native(getPrototypeOf) },
        .{ "groupBy", 2, native(groupBy) },
        .{ "hasOwn", 2, native(hasOwn) },
        .{ "is", 2, native(is) },
        .{ "isExtensible", 1, native(isExtensible) },
        .{ "isFrozen", 1, native(hasLevel(.frozen)) },
        .{ "isSealed", 1, native(hasLevel(.sealed)) },
        .{ "keys", 1, native(list(.keys)) },
        .{ "preventExtensions", 1, native(preventExtensions) },
        .{ "seal", 1, native(setLevel(.sealed)) },
        .{ "setPrototypeOf", 2, native(setPrototypeOf) },
        .{ "values", 1, native(list(.values)) },
    }) |m| try install_fn.method(vm, ctor.props.?, m[0], m[1], m[2]);
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = instances.takeNewTarget(vm);
    if (new_target != .undefined and !new_target.strictEquals(.{ .native_fn = vm.realm.object_ctor })) {
        return .{ .object = try vm.heap.newObject(try instances.instanceProto(vm, new_target, .object_proto)) };
    }
    if (!arg(args, 0).isNullish()) return try vm.toObject(args[0]);
    return .{ .object = try vm.heap.newObject(vm.realm.object_proto) };
}

// ---- Object.prototype ----

fn hasOwnProperty(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    // The key is converted first.
    const key = try vm.propertyKey(arg(args, 0));
    return .{ .bool_val = try objects.getOwnProperty(vm, try vm.toObject(this_val), key) != null };
}

fn hasOwn(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(arg(args, 0));
    return .{ .bool_val = try objects.getOwnProperty(vm, obj, arg(args, 1)) != null };
}

fn propertyIsEnumerable(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const key = try vm.propertyKey(arg(args, 0));
    const p = try objects.getOwnProperty(vm, try vm.toObject(this_val), key);
    return .{ .bool_val = p != null and p.?.enumerable };
}

fn isPrototypeOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    var cur = arg(args, 0);
    if (!cur.isObjectLike()) return .{ .bool_val = false };
    const obj = try vm.toObject(this_val);
    while (try objects.getProto(vm, cur)) |proto| {
        try vm.chargeElements(1);
        cur = proto.asValue();
        if (cur.strictEquals(obj)) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn valueOf(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return try vm.toObject(this_val);
}

fn toLocaleString(vm: *Vm, this_val: Value, _: []const Value) Error!Value {
    return try vm.callValue(try vm.getNamed(this_val, "toString"), this_val, &.{});
}

pub fn objectToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = common.vmFromOpaque(vm_ptr);
    if (this_val == .undefined) return .{ .string = try vm.heap.newString("[object Undefined]") };
    if (this_val == .null_val) return .{ .string = try vm.heap.newString("[object Null]") };
    const builtin_tag: []const u8 = if (try common.isArray(vm, this_val)) "Array" else switch (this_val) {
        .bool_val => "Boolean",
        .number => "Number",
        .string => "String",
        .symbol => "Symbol",
        .bigint => "BigInt",
        .function, .native_fn => "Function",
        .proxy => if (this_val.isCallable()) "Function" else "Object",
        .map => "Map",
        .set => "Set",
        .promise => "Promise",
        .regexp => "RegExp",
        .err => "Error",
        .url => "URL",
        .url_search_params => "URLSearchParams",
        .text_encoder => "TextEncoder",
        .text_decoder => "TextDecoder",
        .weak_map => "WeakMap",
        .weak_set => "WeakSet",
        .generator => "Generator",
        .async_generator => "AsyncGenerator",
        .object => |o| if (o.primitive()) |p| switch (p) {
            .bool_val => "Boolean",
            .number => "Number",
            .string => "String",
            else => "Object",
        } else if (o.is_arguments) "Arguments" else if (date.DateSlot.of(this_val) != null) "Date" else "Object",
        .undefined, .null_val, .array, .array_buffer, .data_view, .typed_array => "Object",
    };
    const tag = try vm.getSymbolProperty(this_val, vm.sym_to_string_tag);
    const text = if (tag == .string) tag.string.bytes else builtin_tag;
    const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{text});
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

// ---- Keys and values ----

fn ownKeysOf(comptime kind: std.meta.Tag(Value)) common.Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const keys = try vm.ownKeys(try vm.toObject(arg(args, 0)));
            const out = try vm.heap.newArray();
            try vm.chargeElements(common.copy_cost * keys.items.items.len);
            for (keys.items.items) |key| if (key == kind) try out.items.append(vm.heap.alloc(), key);
            return .{ .array = out };
        }
    }.call;
}

const What = enum { keys, values, entries };

fn list(comptime what: What) common.Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            return .{ .array = try enumerableOwn(vm, try vm.toObject(arg(args, 0)), what) };
        }
    }.call;
}

/// ECMA-262 `EnumerableOwnProperties`.
fn enumerableOwn(vm: *Vm, obj: Value, what: What) Error!*value.JsArray {
    const out = try vm.heap.newArray();
    if (obj == .object) if (obj.object.dataProperties()) |props| {
        try vm.chargeElements(budget.property_cost * props.len);
        var count: usize = 0;
        for (props) |*p| count += @intFromBool(p.enumerable);
        try out.items.ensureTotalCapacityPrecise(vm.heap.alloc(), count);
        for (props) |*p| {
            if (!p.enumerable) continue;
            out.items.appendAssumeCapacity(switch (what) {
                .keys => .{ .string = try vm.heap.newString(p.key) },
                .values => p.val,
                .entries => try vm.makePair(.{ .string = try vm.heap.newString(p.key) }, p.val),
            });
        }
        return out;
    };
    if (what == .keys) {
        try objects.enumerableKeys(vm, obj, out);
        return out;
    }
    const alloc = vm.heap.alloc();
    if (obj == .object) {
        var props = try copy_props.OwnProps.init(vm, obj.object);
        defer props.deinit();
        while (try props.next()) |p| {
            if (p.sym != null) break;
            const val = try props.read(p);
            try out.items.append(alloc, if (what == .values) val else try vm.makePair(.{ .string = try vm.heap.newString(p.key) }, val));
        }
        return out;
    }
    const keys = try vm.ownKeys(obj);
    for (keys.items.items) |key| {
        if (key != .string) continue;
        const own = try objects.getOwnProperty(vm, obj, key) orelse continue;
        if (!own.enumerable) continue;
        const val = try vm.getProperty(obj, key);
        try out.items.append(alloc, if (what == .values) val else try vm.makePair(key, val));
    }
    return out;
}

fn assign(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = try vm.toObject(arg(args, 0));
    for (args[@min(args.len, 1)..]) |arg_val| {
        if (arg_val.isNullish()) continue;
        const source = try vm.toObject(arg_val);
        if (source == .object) {
            var props = try copy_props.OwnProps.init(vm, source.object);
            defer props.deinit();
            while (try props.next()) |p| {
                const val = try props.read(p);
                try setOrThrow(vm, target, if (p.sym) |sym| .{ .symbol = sym } else .{ .string = try vm.heap.newString(p.key) }, val);
            }
            continue;
        }
        const keys = try vm.ownKeys(source);
        for (keys.items.items) |key| {
            const own = try objects.getOwnProperty(vm, source, key) orelse continue;
            if (own.enumerable) try setOrThrow(vm, target, key, try vm.getProperty(source, key));
        }
    }
    return target;
}

fn setOrThrow(vm: *Vm, obj: Value, key: Value, val: Value) Error!void {
    if (!try vm.setPropertyChecked(obj, key, val, obj)) return vm.throwJsError("TypeError", "Cannot assign to read only property");
}

fn fromEntries(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const iterable = arg(args, 0);
    if (iterable.isNullish()) return vm.throwJsError("TypeError", "Object.fromEntries requires an iterable");
    const obj = Value{ .object = try vm.heap.newObject(vm.realm.object_proto) };
    var it = try vm.iterateWith(iterable, try vm.getSymbolProperty(iterable, vm.sym_iterator));
    defer it.deinit();
    while (try it.next()) |entry| addEntry(vm, obj, entry) catch |err| return it.fail(err);
    return obj;
}

fn addEntry(vm: *Vm, obj: Value, entry: Value) Error!void {
    if (!entry.isObjectLike()) return vm.throwJsError("TypeError", "Iterator value is not an entry object");
    const key = try vm.getProperty(entry, .{ .number = 0 });
    const val = try vm.getProperty(entry, .{ .number = 1 });
    try vm.defineData(obj, try vm.propertyKey(key), val);
}

/// The part `name` of a plain object that is an entry of a collection.
pub fn entryPart(vm: *Vm, entry: *const value.JsObject, name: []const u8) Error!Value {
    return if (try vm.find(entry, name)) |p| p.val else .undefined;
}

fn groupBy(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const items = arg(args, 0);
    if (items.isNullish()) return vm.throwJsError("TypeError", "Object.groupBy requires an iterable");
    const callback = arg(args, 1);
    if (!callback.isCallable()) return vm.throwJsError("TypeError", "Callback is not a function");
    const out = try vm.heap.newObject(null);
    var it = try vm.iterateWith(items, try vm.getSymbolProperty(items, vm.sym_iterator));
    defer it.deinit();
    var i: usize = 0;
    while (try it.next()) |item| : (i += 1) group(vm, out, callback, item, i) catch |err| return it.fail(err);
    return .{ .object = out };
}

fn group(vm: *Vm, out: *value.JsObject, callback: Value, item: Value, i: usize) Error!void {
    const key = try vm.propertyKey(try vm.callValue(callback, .undefined, &.{ item, common.number(i) }));
    // Nothing but this gets at the object, so what it holds are arrays.
    const group_of = try vm.getProperty(.{ .object = out }, key);
    if (group_of == .array) return try group_of.array.items.append(vm.heap.alloc(), item);
    const members = try vm.heap.newArray();
    try members.items.append(vm.heap.alloc(), item);
    try vm.defineData(.{ .object = out }, key, .{ .array = members });
}

// ---- Properties ----

/// `Reflect.defineProperty` and the like: false when that is not allowed.
pub fn definePropertyInternal(vm: *Vm, target: Value, key_val: Value, desc_val: Value) Error!bool {
    const key = try vm.propertyKey(key_val);
    return try objects.defineOwnProperty(vm, target, key, try descriptors.fromObject(vm, desc_val));
}

fn defineProperty(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = arg(args, 0);
    if (!target.isObjectLike()) return vm.throwJsError("TypeError", "Object.defineProperty called on non-object");
    if (!try definePropertyInternal(vm, target, arg(args, 1), arg(args, 2))) return vm.throwJsError("TypeError", "Cannot redefine property");
    return target;
}

fn definePropertiesMethod(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = arg(args, 0);
    if (!target.isObjectLike()) return vm.throwJsError("TypeError", "Object.defineProperties called on non-object");
    try defineProperties(vm, target, arg(args, 1));
    return target;
}

/// ECMA-262 `ObjectDefineProperties`: every descriptor is read before the first
/// property is defined.
fn defineProperties(vm: *Vm, target: Value, props_arg: Value) Error!void {
    const source = try vm.toObject(props_arg);
    const keys = try vm.ownKeys(source);
    const Change = struct { key: Value, desc: value.PropDescriptorInput };
    var changes: std.ArrayListUnmanaged(Change) = .empty;
    defer changes.deinit(vm.backing);
    for (keys.items.items) |key| {
        const own = try objects.getOwnProperty(vm, source, key) orelse continue;
        if (!own.enumerable) continue;
        const desc = try descriptors.fromObject(vm, try vm.getProperty(source, key));
        try changes.append(vm.backing, .{ .key = key, .desc = desc });
    }
    for (changes.items) |change| {
        if (!try objects.defineOwnProperty(vm, target, change.key, change.desc)) return vm.throwJsError("TypeError", "Cannot redefine property");
    }
}

/// The descriptor of an own property as an object, or undefined.
pub fn getOwnPropDescInternal(vm: *Vm, target: Value, key: Value) Error!Value {
    const p = try objects.getOwnProperty(vm, target, key) orelse return .undefined;
    return try descriptors.toObject(vm, descriptors.ofProperty(p));
}

fn getOwnPropertyDescriptor(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return try getOwnPropDescInternal(vm, try vm.toObject(arg(args, 0)), arg(args, 1));
}

fn getOwnPropertyDescriptors(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const obj = try vm.toObject(arg(args, 0));
    const out = Value{ .object = try vm.heap.newObject(vm.realm.object_proto) };
    const keys = try vm.ownKeys(obj);
    for (keys.items.items) |key| {
        const desc = try getOwnPropDescInternal(vm, obj, key);
        if (desc != .undefined) try vm.defineData(out, key, desc);
    }
    return out;
}

// ---- Prototypes and integrity ----

/// What an object that inherits from `val` holds. TypeError for other primitives
/// than null.
pub fn protoArg(vm: *Vm, val: Value) Error!?*value.JsObject {
    if (val == .null_val) return null;
    return try objects.ensureProps(vm, val) orelse return vm.throwJsError("TypeError", "Object prototype may only be an Object or null");
}

fn create(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const obj = Value{ .object = try vm.heap.newObject(try protoArg(vm, arg(args, 0))) };
    if (arg(args, 1) != .undefined) try defineProperties(vm, obj, args[1]);
    return obj;
}

fn getPrototypeOf(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const proto = try objects.getProto(vm, try vm.toObject(arg(args, 0)));
    return if (proto) |p| p.asValue() else .null_val;
}

fn setPrototypeOf(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = arg(args, 0);
    if (target.isNullish()) return vm.throwJsError("TypeError", "Object.setPrototypeOf called on null or undefined");
    const proto = try protoArg(vm, arg(args, 1));
    if (target.isObjectLike() and !try objects.setProto(vm, target, proto)) {
        return vm.throwJsError("TypeError", "Cannot set the prototype of this object");
    }
    return target;
}

fn setLevel(comptime level: integrity.Level) common.Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            const target = arg(args, 0);
            if (target.isObjectLike() and !try integrity.set(vm, target, level)) {
                return vm.throwJsError("TypeError", "Cannot make this object " ++ @tagName(level));
            }
            return target;
        }
    }.call;
}

fn hasLevel(comptime level: integrity.Level) common.Method {
    return struct {
        fn call(vm: *Vm, _: Value, args: []const Value) Error!Value {
            return .{ .bool_val = try integrity.is(vm, arg(args, 0), level) };
        }
    }.call;
}

fn preventExtensions(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const target = arg(args, 0);
    if (target.isObjectLike() and !try integrity.preventExtensions(vm, target)) {
        return vm.throwJsError("TypeError", "Cannot prevent extensions");
    }
    return target;
}

fn isExtensible(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .bool_val = try integrity.isExtensible(vm, arg(args, 0)) };
}

fn is(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const a = arg(args, 0);
    const b = arg(args, 1);
    if (a == .number) return .{ .bool_val = a.sameValue(b) };
    return .{ .bool_val = try vm.strictEqualsCharged(a, b) };
}
