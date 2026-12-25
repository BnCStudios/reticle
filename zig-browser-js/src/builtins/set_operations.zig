//! Set methods that take another set, or anything that has `size`, `has` and `keys`.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const records = @import("iterator_records.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsSet = value.JsSet;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const methods = [_]struct { []const u8, value.NativeFnPtr }{
        .{ "difference", native(difference) },
        .{ "intersection", native(intersection) },
        .{ "isDisjointFrom", native(isDisjointFrom) },
        .{ "isSubsetOf", native(isSubsetOf) },
        .{ "isSupersetOf", native(isSupersetOf) },
        .{ "symmetricDifference", native(symmetricDifference) },
        .{ "union", native(unite) },
    };
    for (methods) |method| try install_fn.method(vm, vm.set_proto, method[0], 1, method[1]);
}

/// ECMA-262 Set Record.
const Other = struct {
    set: Value,
    size: f64,
    has: Value,
    keys: Value,

    /// `GetSetRecord`
    fn read(vm: *Vm, val: Value) Error!Other {
        if (!val.isObjectLike()) return vm.throwJsError("TypeError", "Argument is not a set");
        const size = try vm.toNumber(try vm.getNamed(val, "size"));
        if (std.math.isNan(size)) return vm.throwJsError("TypeError", "The size of the argument is not a number");
        if (@trunc(size) < 0) return vm.throwJsError("RangeError", "The size of the argument is negative");
        const has = try vm.getNamed(val, "has");
        if (!has.isCallable()) return vm.throwJsError("TypeError", "The 'has' of the argument is not a function");
        const keys = try vm.getNamed(val, "keys");
        if (!keys.isCallable()) return vm.throwJsError("TypeError", "The 'keys' of the argument is not a function");
        return .{ .set = val, .size = @trunc(size), .has = has, .keys = keys };
    }

    fn contains(self: Other, vm: *Vm, val: Value) Error!bool {
        return (try vm.callValue(self.has, self.set, &.{val})).isTruthy();
    }

    fn iterate(self: Other, vm: *Vm) Error!records.Record {
        return try .fromMethod(vm, self.set, self.keys);
    }

    fn isSmallerThan(self: Other, set: *const JsSet) bool {
        return self.size < @as(f64, @floatFromInt(set.items.items.len));
    }
};

fn receiver(vm: *Vm, this_val: Value) Error!*JsSet {
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    return this_val.set;
}

fn copy(vm: *Vm, set: *const JsSet) Error!*JsSet {
    const out = try vm.heap.newSet();
    try vm.chargeElements(common.copy_cost * set.items.items.len);
    try out.items.appendSlice(vm.heap.alloc(), set.items.items);
    return out;
}

fn contained(vm: *Vm, set: *const JsSet, val: Value) Error!bool {
    try vm.chargeValueSearch(set.items.items.len, val);
    return set.has(val);
}

fn add(vm: *Vm, set: *JsSet, val: Value) Error!void {
    try vm.chargeElements(common.insert_cost);
    try vm.chargeValueSearch(set.items.items.len, val);
    set.addBounded(&vm.heap, val, vm.limits.max_collection_entries) catch |err| switch (err) {
        else => |e| return e,
        error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "Set maximum size exceeded"),
    };
}

fn remove(vm: *Vm, set: *JsSet, val: Value) Error!void {
    try vm.chargeValueSearch(set.items.items.len, val);
    try vm.chargeBytes(set.items.items.len * @sizeOf(Value));
    _ = try set.delete(&vm.heap, val);
}

fn unite(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const keys = try (try Other.read(vm, arg(args, 0))).iterate(vm);
    const out = try copy(vm, set);
    while (try keys.stepValue(vm)) |val| try add(vm, out, val);
    return .{ .set = out };
}

fn intersection(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const other = try Other.read(vm, arg(args, 0));
    const out = try vm.heap.newSet();
    if (other.isSmallerThan(set)) {
        const keys = try other.iterate(vm);
        while (try keys.stepValue(vm)) |val| if (try contained(vm, set, val)) try add(vm, out, val);
        return .{ .set = out };
    }
    var cursor = set.removals.open(&vm.heap, .native);
    defer set.removals.close(&vm.heap, .native);
    while (set.removals.next(&cursor, set.items.items.len)) |i| {
        const val = set.items.items[i];
        if (try other.contains(vm, val)) try add(vm, out, val);
    }
    return .{ .set = out };
}

fn difference(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const other = try Other.read(vm, arg(args, 0));
    const out = try copy(vm, set);
    if (other.isSmallerThan(set)) {
        const keys = try other.iterate(vm);
        while (try keys.stepValue(vm)) |val| try remove(vm, out, val);
        return .{ .set = out };
    }
    var cursor = set.removals.open(&vm.heap, .native);
    defer set.removals.close(&vm.heap, .native);
    while (set.removals.next(&cursor, set.items.items.len)) |i| {
        const val = set.items.items[i];
        if (try other.contains(vm, val)) try remove(vm, out, val);
    }
    return .{ .set = out };
}

fn symmetricDifference(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const keys = try (try Other.read(vm, arg(args, 0))).iterate(vm);
    const out = try copy(vm, set);
    // Script can change the set while the keys are read, so both are asked.
    while (try keys.stepValue(vm)) |val| {
        if (try contained(vm, set, val)) try remove(vm, out, val) else try add(vm, out, val);
    }
    return .{ .set = out };
}

fn isSubsetOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const other = try Other.read(vm, arg(args, 0));
    if (other.isSmallerThan(set)) return .{ .bool_val = false };
    var cursor = set.removals.open(&vm.heap, .native);
    defer set.removals.close(&vm.heap, .native);
    while (set.removals.next(&cursor, set.items.items.len)) |i| {
        if (!try other.contains(vm, set.items.items[i])) return .{ .bool_val = false };
    }
    return .{ .bool_val = true };
}

fn isSupersetOf(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const other = try Other.read(vm, arg(args, 0));
    if (@as(f64, @floatFromInt(set.items.items.len)) < other.size) return .{ .bool_val = false };
    return .{ .bool_val = try stopAtKey(vm, set, other, false) == null };
}

fn isDisjointFrom(vm: *Vm, this_val: Value, args: []const Value) Error!Value {
    const set = try receiver(vm, this_val);
    const other = try Other.read(vm, arg(args, 0));
    if (other.isSmallerThan(set)) return .{ .bool_val = try stopAtKey(vm, set, other, true) == null };
    var cursor = set.removals.open(&vm.heap, .native);
    defer set.removals.close(&vm.heap, .native);
    while (set.removals.next(&cursor, set.items.items.len)) |i| {
        if (try other.contains(vm, set.items.items[i])) return .{ .bool_val = false };
    }
    return .{ .bool_val = true };
}

/// The first key of `other` for which being in `set` is `wanted`; its iterator is
/// closed there.
fn stopAtKey(vm: *Vm, set: *const JsSet, other: Other, wanted: bool) Error!?Value {
    const keys = try other.iterate(vm);
    while (try keys.stepValue(vm)) |val| {
        if (try contained(vm, set, val) != wanted) continue;
        try keys.close(vm);
        return val;
    }
    return null;
}
