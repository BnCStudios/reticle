const common = @import("common.zig");
const constructors = @import("collection_constructors.zig");
const install_fn = @import("install.zig");
const keyed = @import("keyed.zig");
const keyed_list = @import("../value/keyed_list.zig");
const quick = @import("quick.zig");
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
    quick.install(vm.realm.map_proto, "get", quickly(mapGetNow));
    quick.install(vm.realm.map_proto, "set", quickly(mapSetNow));
    quick.install(vm.realm.map_proto, "has", quickly(mapHasNow));
    try install_fn.method(vm, vm.realm.map_proto, "getOrInsert", 2, common.native(mapGetOrInsert));
    try install_fn.method(vm, vm.realm.map_proto, "getOrInsertComputed", 2, common.native(mapGetOrInsertComputed));
    const map_ctor = try install_fn.constructor(vm, "Map", 0, constructors.map, vm.realm.map_proto);
    try install_fn.species(vm, map_ctor);
    try install_fn.method(vm, map_ctor.props.?, "groupBy", 2, common.native(groupBy));

    // Set
    try install_fn.method(vm, vm.realm.set_proto, "add", 1, setAdd);
    try install_fn.method(vm, vm.realm.set_proto, "has", 1, setHas);
    try install_fn.method(vm, vm.realm.set_proto, "delete", 1, setDelete);
    try install_fn.method(vm, vm.realm.set_proto, "clear", 0, setClear);
    try install_fn.method(vm, vm.realm.set_proto, "forEach", 1, setForEach);
    quick.install(vm.realm.set_proto, "add", quickly(setAddNow));
    quick.install(vm.realm.set_proto, "has", quickly(setHasNow));
    try install_fn.species(vm, try install_fn.constructor(vm, "Set", 0, constructors.set, vm.realm.set_proto));
}

/// What is looked for without leaving the loop of script. Longer keys are left to the usual way,
/// which asks whether the budget has room for them before it reads them.
const max_quick_key = 64;

/// `func` as a `JsNativeFn.quick`: with a key that takes no time to read.
fn quickly(comptime func: fn (vm: *Vm, this: Value, key: Value, args: []const Value) ?Value) @typeInfo(@FieldType(value.JsNativeFn, "quick")).optional.child {
    return struct {
        fn call(vm_ptr: *anyopaque, this: Value, args: []const Value) ?Value {
            if (args.len == 0) return null;
            const key = args[0];
            if (key == .bigint or (key == .string and key.string.bytes.len > max_quick_key)) return null;
            return func(vmFromOpaque(vm_ptr), this, key, args);
        }
    }.call;
}

/// The most steps of a table that a quick call takes for its price. Longer searches are done again
/// by the usual way, which charges for them: the loop of script does not see here what that costs.
const max_quick_work = 8;

fn mapGetNow(_: *Vm, this: Value, key: Value, _: []const Value) ?Value {
    if (this != .map) return null;
    const entries = &this.map.entries;
    const found = entries.find(key);
    if (!entries.takeLittleWork(max_quick_work)) return null;
    return if (found.place) |place| entries.items.items[place].val else .undefined;
}

fn mapHasNow(_: *Vm, this: Value, key: Value, _: []const Value) ?Value {
    return if (this == .map) hasNow(&this.map.entries, key) else null;
}

fn setHasNow(_: *Vm, this: Value, key: Value, _: []const Value) ?Value {
    return if (this == .set) hasNow(&this.set.items, key) else null;
}

inline fn hasNow(list: anytype, key: Value) ?Value {
    const found = list.find(key);
    return if (list.takeLittleWork(max_quick_work)) .{ .bool_val = found.place != null } else null;
}

fn mapSetNow(vm: *Vm, this: Value, key: Value, args: []const Value) ?Value {
    if (this != .map or args.len != 2) return null;
    const entries = &this.map.entries;
    const found = entries.find(key);
    if (found.place) |place| {
        if (!entries.takeLittleWork(max_quick_work)) return null;
        entries.items.items[place].val = args[1];
    } else if (!addNow(vm, entries, value.MapEntry{ .key = kept(key), .val = args[1] }, found.hash)) return null;
    return this;
}

fn setAddNow(vm: *Vm, this: Value, key: Value, _: []const Value) ?Value {
    if (this != .set) return null;
    const items = &this.set.items;
    const found = items.find(key);
    if (found.place == null) {
        if (!addNow(vm, items, kept(key), found.hash)) return null;
    } else if (!items.takeLittleWork(max_quick_work)) return null;
    return this;
}

/// -0 becomes 0.
inline fn kept(key: Value) Value {
    return if (key == .number and key.number == 0) .{ .number = 0 } else key;
}

/// Add an entry that is not there, if that is allowed and there is memory for it.
inline fn addNow(vm: *Vm, list: anytype, entry: anytype, hash: keyed_list.Hash) bool {
    if (list.count() >= vm.limits.max_collection_entries or !list.hasRoom()) return false;
    if (!list.takeLittleWork(max_quick_work)) return false;
    list.appendAssumeRoom(entry, hash);
    // What is too much here is for the next call that is charged.
    _ = list.takeLittleWork(max_quick_work);
    return true;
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

fn mapGetOrInsert(vm: *Vm, this_val: Value, args: []const Value) vm_mod.Error!Value {
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    return try keyed.getOrPut(vm, &this_val.map.entries, common.arg(args, 0), common.arg(args, 1), "Map");
}

fn mapGetOrInsertComputed(vm: *Vm, this_val: Value, args: []const Value) vm_mod.Error!Value {
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    return try keyed.getOrCompute(vm, this_val, &this_val.map.entries, common.arg(args, 0), common.arg(args, 1), "Map");
}

fn groupBy(vm: *Vm, _: Value, args: []const Value) vm_mod.Error!Value {
    const items = common.arg(args, 0);
    if (items.isNullish()) return vm.throwJsError("TypeError", "Map.groupBy requires an iterable");
    const callback = common.arg(args, 1);
    if (!callback.isCallable()) return vm.throwJsError("TypeError", "Callback is not a function");
    const out = try vm.heap.newMap();
    const iteration = try vm.iterateWith(items, try vm.getSymbolProperty(items, vm.sym_iterator));
    defer iteration.deinit();
    var i: usize = 0;
    while (try iteration.next()) |item| : (i += 1) {
        const key = vm.callValue(callback, .undefined, &.{ item, common.number(i) }) catch |err| return iteration.fail(err);
        // Script does not have the map yet, so what it holds are arrays.
        const group = if ((try keyed.find(vm, &out.entries, key)).place) |place| out.entries.items.items[place].val.array else group: {
            const group = try vm.heap.newArray();
            try keyed.put(vm, &out.entries, .{ .key = key, .val = .{ .array = group } }, "Map");
            break :group group;
        };
        try vm.appendTo(group, item);
    }
    return .{ .map = out };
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
