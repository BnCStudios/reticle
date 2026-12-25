const common = @import("common.zig");
const constructors = @import("collection_constructors.zig");
const install_fn = @import("install.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const insert_cost = common.insert_cost;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Map
    try install_fn.method(vm, vm.map_proto, "get", 1, mapGet);
    try install_fn.method(vm, vm.map_proto, "set", 2, mapSet);
    try install_fn.method(vm, vm.map_proto, "has", 1, mapHas);
    try install_fn.method(vm, vm.map_proto, "delete", 1, mapDelete);
    try install_fn.method(vm, vm.map_proto, "clear", 0, mapClear);
    try install_fn.method(vm, vm.map_proto, "forEach", 1, mapForEach);
    try install_fn.species(vm, try install_fn.constructor(vm, "Map", 0, constructors.map, vm.map_proto));

    // Set
    try install_fn.method(vm, vm.set_proto, "add", 1, setAdd);
    try install_fn.method(vm, vm.set_proto, "has", 1, setHas);
    try install_fn.method(vm, vm.set_proto, "delete", 1, setDelete);
    try install_fn.method(vm, vm.set_proto, "clear", 0, setClear);
    try install_fn.method(vm, vm.set_proto, "forEach", 1, setForEach);
    try install_fn.species(vm, try install_fn.constructor(vm, "Set", 0, constructors.set, vm.set_proto));
}

fn mapSetEntryBounded(vm: *Vm, m: *value.JsMap, k: Value, v: Value) vm_mod.Error!void {
    try vm.chargeElements(insert_cost);
    try vm.chargeValueSearch(m.entries.items.len, k);
    m.setBounded(&vm.heap, k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        else => |e| return e,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Map maximum size exceeded");
        },
    };
}

fn setAddItemBounded(vm: *Vm, s: *value.JsSet, v: Value) vm_mod.Error!void {
    try vm.chargeElements(insert_cost);
    try vm.chargeValueSearch(s.items.items.len, v);
    s.addBounded(&vm.heap, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        else => |e| return e,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Set maximum size exceeded");
        },
    };
}

fn mapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    return this_val.map.get(k) orelse .undefined;
}

fn mapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try mapSetEntryBounded(vm, this_val.map, k, v);
    return this_val;
}

fn mapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    return .{ .bool_val = this_val.map.get(k) != null };
}

fn mapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    try vm.chargeBytes(this_val.map.entries.items.len * @sizeOf(value.MapEntry));
    return .{ .bool_val = try this_val.map.delete(&vm.heap, k) };
}

fn mapClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    try this_val.map.clear(&vm.heap);
    return .undefined;
}

fn mapForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Map.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    const removals = &this_val.map.removals;
    var cursor = removals.open(&vm.heap, .native);
    defer removals.close(&vm.heap, .native);
    while (removals.next(&cursor, this_val.map.entries.items.len)) |i| {
        const e = this_val.map.entries.items[i];
        _ = try vm.callHolding(.{}, args[0], this_arg, &.{ e.val, e.key, this_val });
    }
    return .undefined;
}

fn setAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try setAddItemBounded(vm, this_val.set, v);
    return this_val;
}

fn setHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.set.items.items.len, v);
    return .{ .bool_val = this_val.set.has(v) };
}

fn setDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.set.items.items.len, v);
    try vm.chargeBytes(this_val.set.items.items.len * @sizeOf(Value));
    return .{ .bool_val = try this_val.set.delete(&vm.heap, v) };
}

fn setClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    try this_val.set.clear(&vm.heap);
    return .undefined;
}

fn setForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Set.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    const removals = &this_val.set.removals;
    var cursor = removals.open(&vm.heap, .native);
    defer removals.close(&vm.heap, .native);
    while (removals.next(&cursor, this_val.set.items.items.len)) |i| {
        const it = this_val.set.items.items[i];
        _ = try vm.callHolding(.{}, args[0], this_arg, &.{ it, it, this_val });
    }
    return .undefined;
}
