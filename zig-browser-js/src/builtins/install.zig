//! Helpers that put built-in functions and prototypes on the global object.

const std = @import("std");
const common = @import("common.zig");
const objects = @import("../vm/objects.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

/// Define a built-in method: not enumerable, and not a constructor.
pub fn method(vm: *Vm, obj: *value.JsObject, name: []const u8, length: u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newBuiltin(name, func, null, length);
    try obj.defineHidden(vm.heap.alloc(), name, .{ .native_fn = nf });
}

/// Define a method keyed by a well-known symbol; `name` is its `name` property.
pub fn symbolMethod(vm: *Vm, obj: *value.JsObject, sym: *value.JsSymbol, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newBuiltin(name, func, null, 0);
    _ = try obj.defineSymbolProperty(vm.heap.alloc(), sym, .hidden(.{ .native_fn = nf }));
}

pub fn getter(vm: *Vm, obj: *value.JsObject, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const fn_name = try std.mem.concat(vm.heap.alloc(), u8, &.{ "get ", name });
    const nf = try vm.heap.newBuiltin(fn_name, func, null, 0);
    _ = try obj.defineProperty(vm.heap.alloc(), name, .{
        .has_get = true,
        .getter = .{ .native_fn = nf },
        .has_configurable = true,
        .configurable = true,
    });
}

pub fn symbolGetter(vm: *Vm, obj: *value.JsObject, sym: *value.JsSymbol, comptime name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newBuiltin("get " ++ name, func, null, 0);
    _ = try obj.defineSymbolProperty(vm.heap.alloc(), sym, .{
        .has_get = true,
        .getter = .{ .native_fn = nf },
        .has_configurable = true,
        .configurable = true,
    });
}

/// `get [Symbol.species]` of a constructor: the constructor itself.
pub fn species(vm: *Vm, ctor: *value.JsNativeFn) vm_mod.Error!void {
    try symbolGetter(vm, try statics(vm, ctor), vm.sym_species, "[Symbol.species]", common.returnThis);
}

/// A property that can be neither changed nor deleted, such as `Math.PI`.
pub fn constant(vm: *Vm, obj: *value.JsObject, name: []const u8, val: Value) vm_mod.Error!void {
    _ = try obj.defineProperty(vm.heap.alloc(), name, .constant(val));
}

pub fn toStringTag(vm: *Vm, obj: *value.JsObject, tag: []const u8) vm_mod.Error!void {
    _ = try obj.defineSymbolProperty(vm.heap.alloc(), vm.sym_to_string_tag, .readOnly(.{ .string = try vm.heap.newString(tag) }));
}

/// The object that holds the static properties of `nf`.
pub fn statics(vm: *Vm, nf: *value.JsNativeFn) vm_mod.Error!*value.JsObject {
    return try objects.functionProps(vm, .{ .native_fn = nf });
}

/// Create a constructor, link it to its prototype object and make it a global.
pub fn constructor(vm: *Vm, name: []const u8, length: u8, func: value.NativeFnPtr, proto: *value.JsObject) vm_mod.Error!*value.JsNativeFn {
    return constructorCtx(vm, name, length, func, null, proto);
}

pub fn constructorCtx(vm: *Vm, name: []const u8, length: u8, func: value.NativeFnPtr, ctx: ?*anyopaque, proto: *value.JsObject) vm_mod.Error!*value.JsNativeFn {
    const ctor = try hiddenConstructor(vm, name, length, func, ctx, proto);
    try vm.setGlobal(name, .{ .native_fn = ctor });
    return ctor;
}

/// Create a constructor that is not a global.
pub fn hiddenConstructor(vm: *Vm, name: []const u8, length: u8, func: value.NativeFnPtr, ctx: ?*anyopaque, proto: *value.JsObject) vm_mod.Error!*value.JsNativeFn {
    const ctor = try vm.heap.newNativeFn(name, func, ctx);
    ctor.length = length;
    try constant(vm, try statics(vm, ctor), "prototype", .{ .object = proto });
    try proto.defineHidden(vm.heap.alloc(), "constructor", .{ .native_fn = ctor });
    return ctor;
}

pub fn globalFunction(vm: *Vm, name: []const u8, length: u8, func: value.NativeFnPtr) vm_mod.Error!void {
    try vm.setGlobal(name, .{ .native_fn = try vm.heap.newBuiltin(name, func, null, length) });
}
