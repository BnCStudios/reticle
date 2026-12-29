//! `new.target` for constructors written in Zig.
//!
//! A constructor takes what `new` was used on before it runs any script, and gets
//! the prototype of its instance from that where ECMA-262 calls
//! `OrdinaryCreateFromConstructor` or `GetPrototypeFromConstructor`; `instanceProto`
//! shows how. The instance of a constructor that does not take `new.target` gets its
//! prototype after the constructor has returned.
//!
//! No collection sees what was taken or the prototype. A constructor that calls
//! script with `callHolding` while it needs one of them names it there.

const std = @import("std");
const lazy = @import("../builtins/lazy.zig");
const objects = @import("objects.zig");
const realm_mod = @import("../realm.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsObject = value.JsObject;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// The field of `Realm` that holds a prototype.
pub const Intrinsic = std.meta.FieldEnum(realm_mod.Realm);

/// What `new` was used on, or undefined for a plain call. To be called once, at
/// the start of a constructor.
pub fn takeNewTarget(vm: *Vm) Value {
    defer vm.new_target = .undefined;
    return vm.new_target;
}

/// `takeNewTarget` for the constructor `name`, which cannot be called without `new`.
pub fn needNewTarget(vm: *Vm, comptime name: []const u8) Error!Value {
    const new_target = takeNewTarget(vm);
    if (new_target == .undefined) return vm.throwJsError("TypeError", "Constructor " ++ name ++ " requires 'new'");
    return new_target;
}

/// ECMA-262 `GetPrototypeFromConstructor`. `default` is the prototype for a plain
/// call and for a `new_target` whose `prototype` is not an object. Reading that can
/// run script.
///
///     const new_target = try instances.needNewTarget(vm, "Map");
///     const proto = try instances.instanceProto(vm, new_target, .map_proto);
///     const map = Value{ .map = try vm.heap.newMap() };
///     try instances.setInstanceProto(vm, map, proto);
///
/// An instance that takes a prototype when it is made, as `Slot.create` does, needs
/// no `setInstanceProto`.
pub fn instanceProto(vm: *Vm, new_target: Value, comptime default: Intrinsic) Error!*JsObject {
    if (try ownProto(vm, new_target)) |own| return own;
    const realm = realm_mod.ofFunction(vm, new_target);
    const field = @field(realm, @tagName(default));
    if (@TypeOf(field) == *JsObject) return field;
    const before = vm.enter(realm);
    defer _ = vm.enter(before);
    return try lazy.proto(vm, default);
}

/// `instanceProto` where `default` has a prototype for each `kind`.
pub fn instanceProtoOfKind(vm: *Vm, new_target: Value, comptime default: Intrinsic, kind: anytype) Error!*JsObject {
    return try ownProto(vm, new_target) orelse @field(realm_mod.ofFunction(vm, new_target), @tagName(default)).get(kind);
}

/// Give an instance that was just made the prototype `proto`.
pub fn setInstanceProto(vm: *Vm, instance: Value, proto: *JsObject) Error!void {
    if (objects.protoOf(vm, instance) == proto) return;
    (try objects.ensureProps(vm, instance)).?.proto = proto;
}

/// The `prototype` of `new_target`, or null when it is not an object.
pub fn ownProto(vm: *Vm, new_target: Value) Error!?*JsObject {
    if (new_target == .undefined) return null;
    if (new_target == .function) if (new_target.function.prototype) |proto| return proto;
    return try objects.ensureProps(vm, try vm.getNamed(new_target, "prototype"));
}
