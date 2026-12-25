//! Class definitions: members, private names, `super` and construction.

const std = @import("std");
const bytecode = @import("../bytecode.zig");
const objects = @import("objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const JsObject = value.JsObject;
const Vm = vm_mod.Vm;
const Error = vm_mod.Error;

pub const MemberKind = enum { method, getter, setter };

/// Name an anonymous function after the property it is stored in.
pub fn setFunctionName(vm: *Vm, fn_val: Value, key: Value, prefix: []const u8) Error!void {
    if (fn_val != .function) return;
    const f = fn_val.function;
    if (f.props) |pr| if (pr.getOwnProp("name") != null) return;
    if (key == .symbol) {
        const text = key.symbol.description orelse {
            if (prefix.len > 0) f.name = prefix;
            return;
        };
        f.name = try std.fmt.allocPrint(vm.heap.alloc(), "{s}[{s}]", .{ prefix, text });
    } else {
        const text = (try vm.valueToString(key)).bytes;
        f.name = if (prefix.len == 0) text else try std.mem.concat(vm.heap.alloc(), u8, &.{ prefix, text });
    }
}

pub fn defineMember(vm: *Vm, target: *JsObject, key_val: Value, fn_val: Value, kind: MemberKind, enumerable: bool) Error!void {
    if (fn_val == .function) fn_val.function.home = target;
    var desc: value.PropDescriptorInput = .hidden(fn_val);
    switch (kind) {
        .method => {},
        .getter => {
            try setFunctionName(vm, fn_val, key_val, "get ");
            desc = .{ .has_get = true, .getter = fn_val, .has_configurable = true, .configurable = true };
        },
        .setter => {
            try setFunctionName(vm, fn_val, key_val, "set ");
            desc = .{ .has_set = true, .setter = fn_val, .has_configurable = true, .configurable = true };
        },
    }
    desc.has_enumerable = true;
    desc.enumerable = enumerable;
    const ok = if (key_val == .symbol)
        try target.defineSymbolProperty(vm.heap.alloc(), key_val.symbol, desc)
    else
        try target.defineProperty(vm.heap.alloc(), (try vm.valueToString(key_val)).bytes, desc);
    if (!ok) return vm.throwJsError("TypeError", "Cannot redefine a class member");
}

/// The object that `super` in a member of `ctor` starts from.
pub fn homeOf(vm: *Vm, ctor: Value, is_static: bool) Error!*JsObject {
    return if (is_static) try objects.functionProps(vm, ctor) else ctor.function.prototype.?;
}

pub fn defineClassMember(vm: *Vm, ctor: Value, key_val: Value, fn_val: Value, kind: MemberKind, is_static: bool) Error!void {
    if (is_static and key_val == .string and std.mem.eql(u8, key_val.string.bytes, "prototype")) {
        return vm.throwJsError("TypeError", "Classes may not have a static property named 'prototype'");
    }
    if (kind == .method and fn_val == .function and fn_val.function.name.len == 0) try setFunctionName(vm, fn_val, key_val, "");
    try defineMember(vm, try homeOf(vm, ctor, is_static), key_val, fn_val, kind, false);
}

/// Link a new class to the class it extends.
pub fn setSuperclass(vm: *Vm, ctor: Value, super_val: Value) Error!void {
    const f = ctor.function;
    if (super_val == .null_val) {
        f.prototype.?.proto = null;
        return;
    }
    if (!super_val.isConstructor()) {
        return vm.throwJsError("TypeError", "Class extends value is not a constructor or null");
    }
    const proto = try vm.getNamed(super_val, "prototype");
    if (proto != .null_val and !proto.isObjectLike()) {
        return vm.throwJsError("TypeError", "Class extends value does not have a valid prototype");
    }
    f.prototype.?.proto = try objects.ensureProps(vm, proto);
    if (super_val == .proxy) return;
    f.props = try vm.heap.newObject(try objects.functionProps(vm, super_val));
    (try f.props.?.ensureRare(vm.heap.alloc())).owner = ctor;
}

/// Where `super.x` in the function `current_fn` is looked up, or null.
pub fn superBase(current_fn: ?*value.JsFunction) Value {
    const cf = current_fn orelse return .null_val;
    const home = cf.home orelse return .null_val;
    return if (home.proto) |proto| proto.asValue() else .null_val;
}

/// `super[key]` in the function `current_fn`.
pub fn superProperty(vm: *Vm, current_fn: ?*value.JsFunction, this_val: Value, key: Value) Error!Value {
    const base = superBase(current_fn);
    if (base == .null_val) return vm.throwJsError("TypeError", "Cannot read properties of null");
    return try vm.getPropertyWithReceiver(base, key, this_val);
}

fn classOf(vm: *Vm, current_fn: ?*value.JsFunction) Error!*value.JsFunction {
    if (current_fn) |f| if (if (f.is_class) f else f.class_fn) |class_fn| return class_fn;
    return vm.throwJsError("SyntaxError", "'super' keyword unexpected here");
}

/// What `super()` calls, which can be anything: script can change the prototype of a class.
pub fn superConstructor(vm: *Vm, current_fn: ?*value.JsFunction) Error!Value {
    const class_fn = try classOf(vm, current_fn);
    return if (objects.protoOf(vm, .{ .function = class_fn })) |p| p.asValue() else .null_val;
}

/// `super(...args)`: make the instance and give it to `this` of the constructor.
pub fn callSuper(vm: *Vm, current_fn: ?*value.JsFunction, env: *value.Env, parent: Value, args: []const Value) Error!Value {
    const class_fn = try classOf(vm, current_fn);
    if (!parent.isConstructor()) return vm.throwJsError("TypeError", "Super constructor is not a constructor");
    const new_target = env.get(bytecode.new_target_name) orelse .undefined;
    const instance = try vm.constructVisible(parent, args, new_target);
    const binding = env.find(bytecode.this_name).?;
    if (binding.val != .undefined) return vm.throwJsError("ReferenceError", "Super constructor may only be called once");
    binding.val = instance;
    try initFields(vm, class_fn, instance);
    return instance;
}

pub fn initFields(vm: *Vm, class_fn: *const value.JsFunction, instance: Value) Error!void {
    const class = class_fn.class orelse return;
    if (class.fields_init) |init| _ = try vm.callValue(.{ .function = init }, instance, &.{});
}

// ---------------------------------------------------------------------------
// Private names
// ---------------------------------------------------------------------------

/// Private elements live beside the properties, where neither reflection nor a
/// proxy sees them.
fn findPrivate(vm: *Vm, obj: Value, name: *const value.JsSymbol) Error!?*value.SymbolProperty {
    const pr = objects.props(obj) orelse return null;
    const rare = pr.rare orelse return null;
    try vm.chargeSearch(rare.privates.items.len, 0);
    for (rare.privates.items) |*p| if (p.sym == name) return p;
    return null;
}

pub fn privateHas(vm: *Vm, obj: Value, name: *const value.JsSymbol) Error!bool {
    return try findPrivate(vm, obj, name) != null;
}

pub fn privateGet(vm: *Vm, obj: Value, name: *const value.JsSymbol) Error!Value {
    const p = try findPrivate(vm, obj, name) orelse {
        return vm.throwJsError("TypeError", "Cannot read a private member from an object whose class did not declare it");
    };
    if (!p.isAccessor()) return p.val;
    const getter = p.getter orelse return vm.throwJsError("TypeError", "The private accessor has no getter");
    return try vm.callValue(getter, obj, &.{});
}

pub fn privateSet(vm: *Vm, obj: Value, name: *const value.JsSymbol, val: Value) Error!void {
    const p = try findPrivate(vm, obj, name) orelse {
        return vm.throwJsError("TypeError", "Cannot write a private member to an object whose class did not declare it");
    };
    if (p.isAccessor()) {
        const setter = p.setter orelse return vm.throwJsError("TypeError", "The private accessor has no setter");
        _ = try vm.callValue(setter, obj, &.{val});
        return;
    }
    if (!p.writable) return vm.throwJsError("TypeError", "Private methods are not writable");
    p.val = val;
}

pub fn addPrivate(vm: *Vm, obj: Value, name: *value.JsSymbol, val: Value, kind: bytecode.PrivateKind) Error!void {
    const pr = try objects.ensureProps(vm, obj) orelse {
        return vm.throwJsError("TypeError", "Cannot add a private member to this value");
    };
    if (try findPrivate(vm, obj, name)) |p| {
        // The other half of an accessor.
        if (kind == .getter and p.setter != null and p.getter == null) {
            p.getter = val;
        } else if (kind == .setter and p.getter != null and p.setter == null) {
            p.setter = val;
        } else return vm.throwJsError("TypeError", "Cannot add the same private member twice");
        return;
    }
    try (try pr.ensureRare(vm.heap.alloc())).privates.append(vm.heap.alloc(), switch (kind) {
        .field => .{ .sym = name, .val = val },
        .method => .{ .sym = name, .val = val, .writable = false },
        .getter => .{ .sym = name, .getter = val },
        .setter => .{ .sym = name, .setter = val },
    });
}
