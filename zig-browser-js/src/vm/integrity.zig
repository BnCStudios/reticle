//! Whether objects can get, lose or change properties.

const std = @import("std");
const budget = @import("budget.zig");
const internal = @import("../value/internal.zig");
const namespaces = @import("../modules/namespaces.zig");
const objects = @import("objects.zig");
const proxy = @import("proxy.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

pub const Level = enum { sealed, frozen };

/// `[[IsExtensible]]`.
pub fn isExtensible(vm: *Vm, val: Value) Error!bool {
    return switch (val) {
        .undefined, .null_val, .bool_val, .number, .bigint, .string, .symbol => false,
        .proxy => |pr| try proxy.isExtensible(vm, pr),
        .array => |a| a.extensible,
        .object => |o| o.extensible or internal.changeOf(val) != null,
        else => if (objects.props(val)) |pr| pr.extensible else true,
    };
}

/// `[[PreventExtensions]]`.
pub fn preventExtensions(vm: *Vm, val: Value) Error!bool {
    switch (val) {
        .proxy => |pr| return try proxy.preventExtensions(vm, pr),
        // The elements of these come and go with their buffer.
        .typed_array => |ta| if (ta.fixed_length == null or ta.buffer.max_len != null) return false,
        .array => |a| a.extensible = false,
        .object => if (internal.changeOf(val) != null) return false,
        else => {},
    }
    if (val == .array and val.array.props == null) return true;
    if (try objects.ensureProps(vm, val)) |pr| pr.extensible = false;
    return true;
}

/// Charge a look at every property of `val`.
fn chargeProps(vm: *Vm, val: Value) Error!void {
    const special = if (val == .array) if (val.array.sparse) |s| s.special.count() else 0 else 0;
    const named = if (objects.props(val)) |pr| pr.props.items.len + pr.symbol_props.items.len else 0;
    try vm.chargeSearch(special + named, 0);
}

/// ECMA-262 `SetIntegrityLevel`.
pub fn set(vm: *Vm, val: Value, level: Level) Error!bool {
    if (val == .proxy or namespaces.is(val) or internal.changeOf(val) != null) return try setByKeys(vm, val, level);
    try chargeProps(vm, val);
    if (val == .typed_array and !try preventExtensions(vm, val)) return false;
    if (val == .typed_array and val.typed_array.len() > 0) {
        return vm.throwJsError("TypeError", "Cannot freeze or seal array buffer views with elements");
    }
    if (val == .function and level == .frozen) if (val.function.prototype) |proto| {
        _ = try objects.storePrototype(vm, val.function, proto.asValue(), false);
    };
    if (val == .array) {
        const a = val.array;
        a.extensible = false;
        a.sealed = true;
        a.frozen = a.frozen or level == .frozen;
        if (a.props == null) return true;
    }
    const pr = try objects.ensureProps(vm, val) orelse return true;
    if (level == .frozen) pr.freeze() else pr.seal();
    return true;
}

/// The way of the standard, where script can watch.
fn setByKeys(vm: *Vm, val: Value, level: Level) Error!bool {
    if (!try preventExtensions(vm, val)) return false;
    const keys = try vm.ownKeys(val);
    for (keys.items.items) |key| {
        var desc: value.PropDescriptorInput = .{ .has_configurable = true };
        if (level == .frozen) {
            const p = try objects.getOwnProperty(vm, val, key) orelse continue;
            desc.has_writable = !p.isAccessor();
        }
        if (!try objects.defineOwnProperty(vm, val, key, desc)) return vm.throwJsError("TypeError", "Cannot redefine property");
    }
    return true;
}

/// ECMA-262 `TestIntegrityLevel`.
pub fn is(vm: *Vm, val: Value, level: Level) Error!bool {
    if (!val.isObjectLike()) return true;
    if (try isExtensible(vm, val)) return false;
    if (val == .array and !val.array.isLocked(if (level == .frozen) .frozen else .sealed)) return false;
    if (val == .proxy or val == .function or val == .regexp or val == .typed_array or namespaces.is(val)) {
        const keys = try vm.ownKeys(val);
        for (keys.items.items) |key| {
            const p = try objects.getOwnProperty(vm, val, key) orelse continue;
            if (p.configurable or (level == .frozen and !p.isAccessor() and p.writable)) return false;
        }
        return true;
    }
    try chargeProps(vm, val);
    const pr = objects.props(val) orelse return true;
    return if (level == .frozen) pr.isFrozen() else pr.isSealed();
}
