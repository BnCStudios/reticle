//! The Temporal namespace, with what its classes share.

const std = @import("std");
const common = @import("common.zig");
const duration = @import("temporal/duration.zig");
const install_fn = @import("install.zig");
const instant = @import("temporal/instant.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub fn install(vm: *Vm) Error!void {
    const namespace = try vm.heap.newObject(vm.object_proto);
    try install_fn.toStringTag(vm, namespace, "Temporal");
    try vm.setGlobal("Temporal", .{ .object = namespace });
    try duration.install(vm, namespace);
    try instant.install(vm, namespace);
}

/// Add a class to the namespace; returns the object that holds its static members.
pub fn class(vm: *Vm, namespace: *value.JsObject, comptime name: []const u8, length: u8, func: value.NativeFnPtr, proto: *value.JsObject) Error!*value.JsObject {
    const ctor = try install_fn.hiddenConstructor(vm, name, length, func, null, proto);
    try namespace.defineHidden(vm.heap.alloc(), name, .{ .native_fn = ctor });
    try install_fn.toStringTag(vm, proto, "Temporal." ++ name);
    try install_fn.method(vm, proto, "valueOf", 0, common.native(noValueOf));
    return install_fn.statics(vm, ctor);
}

/// Comparing with `<` or adding with `+` would otherwise compare or join text.
fn noValueOf(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return vm.throwJsError("TypeError", "Temporal objects have no primitive value; use compare() or equals()");
}

pub fn order(result: std.math.Order) Value {
    return .{ .number = switch (result) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    } };
}
