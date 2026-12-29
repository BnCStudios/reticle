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

/// What `name` means now, for `get` and `set` after code that can change it: an object
/// that has it, how many scopes out its variable is, or null if nothing has this name.
pub fn reference(vm: *Vm, env: *Env, name: []const u8) Error!Value {
    if (try find(vm, env, name)) |object| return object;
    var steps: usize = 0;
    var cur: ?*Env = env;
    while (cur) |scope| : (cur = scope.parent) {
        if (scope.findOwn(name) != null) return .{ .number = @floatFromInt(steps) };
        steps += 1;
    }
    const global = Value{ .object = vm.realm.global_object };
    return if (try vm.find(vm.realm.global_object, name) != null) global else .null_val;
}

/// The scope of a reference.
fn scopeAt(env: *Env, steps: f64) *Env {
    var scope = env;
    for (0..@intFromFloat(steps)) |_| scope = scope.parent.?;
    return scope;
}

/// Change the variable `name` that is found from `env`.
pub fn setVar(vm: *Vm, env: *Env, name: []const u8, val: Value, is_strict: bool) Error!void {
    switch (env.set(name, val)) {
        .ok => {},
        .is_uninit => return vm.throwUninit(),
        .is_const_err => return vm.throwJsError("TypeError", "Assignment to constant variable"),
        .is_silent_const => if (is_strict) return vm.throwJsError("TypeError", "Assignment to constant variable"),
        .not_found => try globals.set(vm, name, val, is_strict),
    }
}

/// The value of `name`, found in `object` or, if that is undefined, among the variables.
/// `object` can also be a reference.
pub fn get(vm: *Vm, env: *Env, object: Value, name: []const u8, is_strict: bool) Error!Value {
    if (object == .undefined) {
        if (try vm.findVar(env, name)) |b| return if (b.is_uninit) vm.throwUninit() else b.val;
        return try globals.get(vm, name) orelse vm.throwNamedError("ReferenceError", "{s} is not defined", name);
    }
    if (object == .number) return try get(vm, scopeAt(env, object.number), .undefined, name, is_strict);
    if (object == .null_val) return vm.throwNamedError("ReferenceError", "{s} is not defined", name);
    // Finding it can have run code that deleted it.
    const key = Value{ .string = try vm.heap.newString(name) };
    if (try vm.hasProperty(object, key)) return try vm.getProperty(object, key);
    return if (is_strict) vm.throwNamedError("ReferenceError", "{s} is not defined", name) else .undefined;
}

/// Assign to `name` where `reference` found it.
pub fn set(vm: *Vm, env: *Env, object: Value, name: []const u8, val: Value, is_strict: bool) Error!void {
    if (object == .number) {
        const scope = scopeAt(env, object.number);
        if (scope.findOwn(name) != null) return try setVar(vm, scope, name, val, is_strict);
        // It was deleted since.
        if (is_strict) return vm.throwNamedError("ReferenceError", "{s} is not defined", name);
        try scope.defineDeletable(vm.heap.alloc(), name, val);
        vm.noteScope(scope, name);
        return;
    }
    if (object == .null_val) {
        if (is_strict) return vm.throwNamedError("ReferenceError", "{s} is not defined", name);
        return try globals.set(vm, name, val, false);
    }
    const key = Value{ .string = try vm.heap.newString(name) };
    if (!try vm.hasProperty(object, key) and is_strict) return vm.throwNamedError("ReferenceError", "{s} is not defined", name);
    if (!try vm.setPropertyChecked(object, key, val, object) and is_strict) {
        return vm.throwJsError("TypeError", "Cannot assign to a read-only property");
    }
}
