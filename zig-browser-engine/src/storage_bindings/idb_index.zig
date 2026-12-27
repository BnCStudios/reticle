const js_mod = @import("js");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const idb_key_range_mod = @import("idb_key_range.zig");
const idb_store_mod = @import("idb_store.zig");
const idb_tasks_mod = @import("idb_tasks.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsString = js_mod.value.JsString;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const extractIdbKeyRange = idb_key_range_mod.extractIdbKeyRange;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

const Index = struct { transaction: host_mod.TxId, store: *JsString, name: *JsString };
const Indexes = js_mod.Slot(Index, "IDBIndex");

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_index_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, idb_index_proto, "get", host, jsIdbIndexGet);
    try addHostMethod(vm, idb_index_proto, "getAll", host, jsIdbIndexGetAll);
    try addHostMethod(vm, idb_index_proto, "count", host, jsIdbIndexCount);
    host.idb_index_proto = idb_index_proto;
}

pub fn create(vm: *Vm, host: *StorageBindingsHost, state: Index) !Value {
    const index = try Indexes.create(vm, host.idb_index_proto orelse vm.realm.object_proto, state);
    try index.object.set(vm.heap.alloc(), "name", .{ .string = state.name });
    return index;
}

fn submit(vm: *Vm, host: *StorageBindingsHost, this_val: Value, operation: idb_tasks_mod.Operation) !Value {
    const index = try guard.receiver(vm, Indexes, this_val);
    return idb_tasks_mod.submit(vm, host, index.transaction, index.store, index.name, operation);
}

fn jsIdbIndexGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Indexes, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "index.get requires a key or range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or range");
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get = range });
}

fn jsIdbIndexGetAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Indexes, this_val);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get_all = try idb_store_mod.manyOf(vm, args) });
}

fn jsIdbIndexCount(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Indexes, this_val);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .count = try idb_key_range_mod.optionalRange(vm, args) });
}
