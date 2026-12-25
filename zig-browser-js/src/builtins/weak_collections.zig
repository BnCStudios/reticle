const common = @import("common.zig");
const constructors = @import("collection_constructors.zig");
const install_fn = @import("install.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // WeakMap
    try install_fn.method(vm, vm.weak_map_proto, "get", 1, weakMapGet);
    try install_fn.method(vm, vm.weak_map_proto, "set", 2, weakMapSet);
    try install_fn.method(vm, vm.weak_map_proto, "has", 1, weakMapHas);
    try install_fn.method(vm, vm.weak_map_proto, "delete", 1, weakMapDelete);
    _ = try install_fn.constructor(vm, "WeakMap", 0, constructors.weak_map, vm.weak_map_proto);

    // WeakSet
    try install_fn.method(vm, vm.weak_set_proto, "add", 1, weakSetAdd);
    try install_fn.method(vm, vm.weak_set_proto, "has", 1, weakSetHas);
    try install_fn.method(vm, vm.weak_set_proto, "delete", 1, weakSetDelete);
    _ = try install_fn.constructor(vm, "WeakSet", 0, constructors.weak_set, vm.weak_set_proto);
}

fn weakMapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.get called on non-WeakMap");
    if (args.len == 0) return .undefined;
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    return this_val.weak_map.get(args[0]) orelse .undefined;
}

fn weakMapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.has called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    return .{ .bool_val = this_val.weak_map.has(args[0]) };
}

fn weakMapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.set called on non-WeakMap");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    if (!k.isObjectLike()) {
        return vm.throwJsError("TypeError", "Invalid value used as weak map key");
    }
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    vm.heap.noteWeak();
    this_val.weak_map.setBounded(&vm.heap, k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        else => |e| return e,
        error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "WeakMap size limit exceeded"),
    };
    return this_val;
}

fn weakMapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_map) return vm.throwJsError("TypeError", "WeakMap.prototype.delete called on non-WeakMap");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_map.entries.items.len, 0);
    try vm.chargeBytes(this_val.weak_map.entries.items.len * @sizeOf(value.MapEntry));
    return .{ .bool_val = this_val.weak_map.delete(args[0]) };
}

fn weakSetAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.add called on non-WeakSet");
    const v = if (args.len > 0) args[0] else .undefined;
    if (!v.isObjectLike()) {
        return vm.throwJsError("TypeError", "Invalid value used in weak set");
    }
    try vm.chargeSearch(this_val.weak_set.items.items.len, 0);
    vm.heap.noteWeak();
    this_val.weak_set.addBounded(&vm.heap, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        else => |e| return e,
        error.CollectionLimitExceeded => return vm.throwJsError("RangeError", "WeakSet size limit exceeded"),
    };
    return this_val;
}

fn weakSetHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.has called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_set.items.items.len, 0);
    return .{ .bool_val = this_val.weak_set.has(args[0]) };
}

fn weakSetDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .weak_set) return vm.throwJsError("TypeError", "WeakSet.prototype.delete called on non-WeakSet");
    if (args.len == 0) return .{ .bool_val = false };
    try vm.chargeSearch(this_val.weak_set.items.items.len, 0);
    try vm.chargeBytes(this_val.weak_set.items.items.len * @sizeOf(Value));
    return .{ .bool_val = this_val.weak_set.delete(args[0]) };
}
