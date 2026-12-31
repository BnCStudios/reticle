//! Finding, adding and removing the entries of Map, Set, WeakMap and WeakSet, with
//! what that costs charged.

const budget = @import("../vm/budget.zig");
const collections = @import("../value/collections.zig");
const common = @import("common.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// What a step of a table's work costs, in elements. It reads memory out of order.
const step_cost = 8;

fn List(comptime Pointer: type) type {
    return @typeInfo(Pointer).pointer.child;
}

/// Look for `key` in `list`, a pointer to a `KeyedList`.
pub fn find(vm: *Vm, list: anytype, key: Value) Error!List(@TypeOf(list)).Found {
    if (list.table == null) {
        try vm.chargeValueSearch(list.items.items.len, key);
        return list.find(key);
    }
    try vm.chargeBytes(budget.comparedBytes(key));
    const found = list.find(key);
    try charge(vm, list);
    return found;
}

pub fn has(vm: *Vm, list: anytype, key: Value) Error!bool {
    return (try find(vm, list, key)).place != null;
}

/// Add `entry`, or give the entry that has its key the new value. `name` is that of
/// the collection.
pub fn put(vm: *Vm, list: anytype, entry: List(@TypeOf(list)).Entry, comptime name: []const u8) Error!void {
    const Entry = @TypeOf(entry);
    try vm.chargeElements(common.insert_cost);
    var added = entry;
    const key: *Value = if (Entry == Value) &added else &added.key;
    // -0 becomes 0.
    if (key.* == .number and key.number == 0) key.* = .{ .number = 0 };
    const found = try find(vm, list, key.*);
    if (found.place) |place| {
        if (Entry != Value) list.items.items[place].val = entry.val;
        return;
    }
    if (list.count() >= vm.limits.max_collection_entries) return vm.throwJsError("RangeError", name ++ " maximum size exceeded");
    try list.append(&vm.heap, added, found.hash);
    try charge(vm, list);
}

/// The value for `key`, or `val` once that was added for it.
pub fn getOrPut(vm: *Vm, list: anytype, key: Value, val: Value, comptime name: []const u8) Error!Value {
    if ((try find(vm, list, key)).place) |place| return list.items.items[place].val;
    try put(vm, list, .{ .key = key, .val = val }, name);
    return val;
}

/// The value for `key`, or what `callback` returns for it once that was added. `holder` is
/// the collection.
pub fn getOrCompute(vm: *Vm, holder: Value, list: anytype, key_in: Value, callback: Value, comptime name: []const u8) Error!Value {
    if (!callback.isCallable()) return vm.throwJsError("TypeError", "Callback is not a function");
    // -0 becomes 0.
    const key: Value = if (key_in == .number and key_in.number == 0) .{ .number = 0 } else key_in;
    if ((try find(vm, list, key)).place) |place| return list.items.items[place].val;
    const val = try vm.callHolding(.{ holder, key }, callback, .undefined, &.{key});
    // The callback can have added it too.
    try put(vm, list, .{ .key = key, .val = val }, name);
    return val;
}

/// Whether there was an entry with this key, which is gone now.
pub fn remove(vm: *Vm, list: anytype, removals: ?*collections.Removals, key: Value) Error!bool {
    const place = (try find(vm, list, key)).place orelse return false;
    try list.remove(&vm.heap, place, removals);
    try charge(vm, list);
    return true;
}

/// The next entry of `collection`, a Map or Set, for `cursor`.
pub fn next(vm: *Vm, collection: anytype, cursor: *value.Cursor) Error!?List(@TypeOf(collection.list())).Entry {
    try vm.chargeElements(collection.removals.behind(cursor));
    const entry = collection.list().next(&collection.removals, cursor);
    try charge(vm, collection.list());
    return entry;
}

fn charge(vm: *Vm, list: anytype) Error!void {
    try vm.chargeElements(list.takeWork() *| step_cost);
}
