const common = @import("common.zig");
const constructors = @import("collection_constructors.zig");
const install_fn = @import("install.zig");
const keyed = @import("keyed.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Map
    try install_fn.method(vm, vm.realm.map_proto, "get", 1, mapGet);
    try install_fn.method(vm, vm.realm.map_proto, "set", 2, mapSet);
    try install_fn.method(vm, vm.realm.map_proto, "has", 1, mapHas);
    try install_fn.method(vm, vm.realm.map_proto, "delete", 1, mapDelete);
    try install_fn.method(vm, vm.realm.map_proto, "clear", 0, mapClear);
    try install_fn.method(vm, vm.realm.map_proto, "forEach", 1, mapForEach);
    try install_fn.species(vm, try install_fn.constructor(vm, "Map", 0, constructors.map, vm.realm.map_proto));

    // Set
    try install_fn.method(vm, vm.realm.set_proto, "add", 1, setAdd);
    try install_fn.method(vm, vm.realm.set_proto, "has", 1, setHas);
    try install_fn.method(vm, vm.realm.set_proto, "delete", 1, setDelete);
    try install_fn.method(vm, vm.realm.set_proto, "clear", 0, setClear);
    try install_fn.method(vm, vm.realm.set_proto, "forEach", 1, setForEach);
    try install_fn.species(vm, try install_fn.constructor(vm, "Set", 0, constructors.set, vm.realm.set_proto));
}

fn mapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const place = (try keyed.find(vm, &this_val.map.entries, k)).place orelse return .undefined;
    return this_val.map.entries.items.items[place].val;
}

fn mapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try keyed.put(vm, &this_val.map.entries, .{ .key = k, .val = v }, "Map");
    return this_val;
}

fn mapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = try keyed.has(vm, &this_val.map.entries, k) };
}

fn mapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = try keyed.remove(vm, &this_val.map.entries, &this_val.map.removals, k) };
}

fn mapClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    try this_val.map.entries.clear(&vm.heap, &this_val.map.removals);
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
    while (try keyed.next(vm, this_val.map, &cursor)) |e| {
        _ = try vm.callHolding(.{}, args[0], this_arg, &.{ e.val, e.key, this_val });
    }
    return .undefined;
}

fn setAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try keyed.put(vm, &this_val.set.items, v, "Set");
    return this_val;
}

fn setHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = try keyed.has(vm, &this_val.set.items, v) };
}

fn setDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = try keyed.remove(vm, &this_val.set.items, &this_val.set.removals, v) };
}

fn setClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    try this_val.set.items.clear(&vm.heap, &this_val.set.removals);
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
    while (try keyed.next(vm, this_val.set, &cursor)) |it| {
        _ = try vm.callHolding(.{}, args[0], this_arg, &.{ it, it, this_val });
    }
    return .undefined;
}
