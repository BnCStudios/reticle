//! Names inside a `with` statement: ECMA-262 Object Environment Records.

const globals = @import("globals.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Env = value.Env;
const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// The object of a `with` statement that has `name`, or null when a variable
/// is nearer or no object has it.
pub fn find(vm: *Vm, env: *Env, name: []const u8) Error!?Value {
    try vm.chargeVarSearch(env, name);
    var key: ?Value = null;
    var cur: ?*Env = env;
    while (cur) |scope| : (cur = scope.parent) {
        try vm.chargeElements(1);
        const object = scope.with_object orelse {
            if (scope.findOwn(name) != null) return null;
            continue;
        };
        if (key == null) key = .{ .string = try vm.heap.newString(name) };
        if (!try vm.hasProperty(object, key.?)) continue;
        const hidden = try vm.getSymbolProperty(object, vm.sym_unscopables);
        if (hidden.isObjectLike() and (try vm.getProperty(hidden, key.?)).isTruthy()) continue;
        return object;
    }
    return null;
}

/// The value of `name`, found in `object` or, if that is undefined, among the variables.
pub fn get(vm: *Vm, env: *Env, object: Value, name: []const u8, is_strict: bool) Error!Value {
    if (object == .undefined) {
        if (try vm.findVar(env, name)) |b| return if (b.is_uninit) vm.throwUninit() else b.val;
        return try globals.get(vm, name) orelse vm.throwNamedError("ReferenceError", "{s} is not defined", name);
    }
    // Finding it can have run code that deleted it.
    const key = Value{ .string = try vm.heap.newString(name) };
    if (try vm.hasProperty(object, key)) return try vm.getProperty(object, key);
    return if (is_strict) vm.throwNamedError("ReferenceError", "{s} is not defined", name) else .undefined;
}

pub fn set(vm: *Vm, object: Value, name: []const u8, val: Value, is_strict: bool) Error!void {
    const key = Value{ .string = try vm.heap.newString(name) };
    if (!try vm.hasProperty(object, key) and is_strict) return vm.throwNamedError("ReferenceError", "{s} is not defined", name);
    if (!try vm.setPropertyChecked(object, key, val, object) and is_strict) {
        return vm.throwJsError("TypeError", "Cannot assign to a read-only property");
    }
}
