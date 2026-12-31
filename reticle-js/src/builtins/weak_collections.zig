const common = @import("common.zig");
const constructors = @import("collection_constructors.zig");
const install_fn = @import("install.zig");
const keyed = @import("keyed.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");
const weak_references = @import("weak_references.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // WeakMap
    try install_fn.method(vm, vm.realm.weak_map_proto, "get", 1, weakMapGet);
    try install_fn.method(vm, vm.realm.weak_map_proto, "set", 2, weakMapSet);
    try install_fn.method(vm, vm.realm.weak_map_proto, "has", 1, weakMapHas);
    try install_fn.method(vm, vm.realm.weak_map_proto, "delete", 1, weakMapDelete);
    try install_fn.method(vm, vm.realm.weak_map_proto, "getOrInsert", 2, common.native(getOrInsert));
    try install_fn.method(vm, vm.realm.weak_map_proto, "getOrInsertComputed", 2, common.native(getOrInsertComputed));
    try install_fn.toStringTag(vm, vm.realm.weak_map_proto, "WeakMap");
    _ = try install_fn.constructor(vm, "WeakMap", 0, constructors.weak_map, vm.realm.weak_map_proto);

    // WeakSet
    try install_fn.method(vm, vm.realm.weak_set_proto, "add", 1, weakSetAdd);
    try install_fn.method(vm, vm.realm.weak_set_proto, "has", 1, weakSetHas);
    try install_fn.method(vm, vm.realm.weak_set_proto, "delete", 1, weakSetDelete);
    try install_fn.toStringTag(vm, vm.realm.weak_set_proto, "WeakSet");
    _ = try install_fn.constructor(vm, "WeakSet", 0, constructors.weak_set, vm.realm.weak_set_proto);
}

fn weakMapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.get called on non-WeakMap");
    if (args.len == 0) return .undefined;
    const place = (try keyed.find(vm, &this_val.weak_map.entries, args[0])).place orelse return .undefined;
    return this_val.weak_map.entries.items.items[place].val;
}

fn weakMapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.has called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = try keyed.has(vm, &this_val.weak_map.entries, args[0]) };
}

fn weakMapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.set called on non-WeakMap");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try requireKey(vm, k);
    vm.heap.noteWeak();
    try keyed.put(vm, &this_val.weak_map.entries, .{ .key = k, .val = v }, "WeakMap");
    return this_val;
}

fn requireKey(vm: *Vm, key: Value) vm_mod.Error!void {
    if (!try weak_references.canBeHeld(vm, key)) return vm.throwJsError("TypeError", "Invalid value used as weak map key");
}

fn getOrInsert(vm: *Vm, this_val: Value, args: []const Value) vm_mod.Error!Value {
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.getOrInsert called on non-WeakMap");
    try requireKey(vm, common.arg(args, 0));
    vm.heap.noteWeak();
    return try keyed.getOrPut(vm, &this_val.weak_map.entries, common.arg(args, 0), common.arg(args, 1), "WeakMap");
}

fn getOrInsertComputed(vm: *Vm, this_val: Value, args: []const Value) vm_mod.Error!Value {
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.getOrInsertComputed called on non-WeakMap");
    try requireKey(vm, common.arg(args, 0));
    vm.heap.noteWeak();
    return try keyed.getOrCompute(vm, this_val, &this_val.weak_map.entries, common.arg(args, 0), common.arg(args, 1), "WeakMap");
}

fn weakMapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.delete called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = try keyed.remove(vm, &this_val.weak_map.entries, null, args[0]) };
}

fn weakSetAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.add called on non-WeakSet");
    const v = if (args.len > 0) args[0] else .undefined;
    if (!try weak_references.canBeHeld(vm, v)) {
        return vm.throwJsError("TypeError", "Invalid value used in weak set");
    }
    vm.heap.noteWeak();
    try keyed.put(vm, &this_val.weak_set.items, v, "WeakSet");
    return this_val;
}

fn weakSetHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.has called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = try keyed.has(vm, &this_val.weak_set.items, args[0]) };
}

fn weakSetDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.delete called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = try keyed.remove(vm, &this_val.weak_set.items, null, args[0]) };
}
