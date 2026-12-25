const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const numbers = @import("../bridge/numbers.zig");
const host_mod = @import("host.zig");
const idb_key_range_mod = @import("idb_key_range.zig");
const idb_tasks_mod = @import("idb_tasks.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const extractIdbKeyRange = idb_key_range_mod.extractIdbKeyRange;
const hostFromCtx = host_mod.hostFromCtx;
const jsValueToIdbKey = idb_key_range_mod.jsValueToIdbKey;
const optionalRange = idb_key_range_mod.optionalRange;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_store_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_store_proto, "put", host, jsIdbStorePut);
    try addHostMethod(vm, idb_store_proto, "add", host, jsIdbStoreAdd);
    try addHostMethod(vm, idb_store_proto, "get", host, jsIdbStoreGet);
    try addHostMethod(vm, idb_store_proto, "getAll", host, jsIdbStoreGetAll);
    try addHostMethod(vm, idb_store_proto, "getAllKeys", host, jsIdbStoreGetAllKeys);
    try addHostMethod(vm, idb_store_proto, "delete", host, jsIdbStoreDelete);
    try addHostMethod(vm, idb_store_proto, "clear", host, jsIdbStoreClear);
    try addHostMethod(vm, idb_store_proto, "count", host, jsIdbStoreCount);
    try addHostMethod(vm, idb_store_proto, "createIndex", host, jsIdbStoreCreateIndex);
    try addHostMethod(vm, idb_store_proto, "index", host, jsIdbStoreIndex);
    host.idb_store_proto = idb_store_proto;
}

/// The number of the transaction and the name of the store.
fn resolveStoreTx(vm: *Vm, this_val: Value) !struct { u32, *js_mod.value.JsString } {
    if (this_val == .object) {
        const name = this_val.object.getOwn("name") orelse .undefined;
        const transaction = this_val.object.getOwn("__zbe_tx_id") orelse .undefined;
        if (name == .string and transaction == .number) return .{ std.math.lossyCast(u32, transaction.number), name.string };
    }
    return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
}

fn submit(vm: *Vm, host: *StorageBindingsHost, this_val: Value, operation: idb_tasks_mod.Operation) !Value {
    const transaction, const store = try resolveStoreTx(vm, this_val);
    return idb_tasks_mod.submit(vm, host, transaction, store, null, operation);
}

fn put(vm: *Vm, host: *StorageBindingsHost, this_val: Value, args: []const Value, is_add: bool) !Value {
    if (args.len == 0) return vm.throwJsError("TypeError", "put/add requires a value");
    const transaction, const store = try resolveStoreTx(vm, this_val);
    try idb_tasks_mod.needWritable(vm, host, transaction);
    const key = if (args.len > 1 and args[1] != .undefined)
        jsValueToIdbKey(args[1]) orelse return vm.throwJsError("DataError", "Invalid key")
    else
        null;
    const text = try idb_tasks_mod.copyValue(vm, host, transaction, args[0]);
    return idb_tasks_mod.submit(vm, host, transaction, store, null, .{ .put = .{ .value = text, .key = key, .is_add = is_add } });
}

fn jsIdbStorePut(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return put(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, args, false);
}

fn jsIdbStoreAdd(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return put(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, args, true);
}

fn jsIdbStoreGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "get requires a key or key range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or key range");
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get = range });
}

/// The range and the most results of `getAll` and the like.
pub fn manyOf(vm: *Vm, args: []const Value) !idb_tasks_mod.Many {
    const limit = if (args.len > 1 and args[1] != .undefined) try numbers.enforceRange(u32, vm, args[1]) else 0;
    return .{ .range = try optionalRange(vm, args), .limit = if (limit == 0) null else limit };
}

fn jsIdbStoreGetAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get_all = try manyOf(vm, args) });
}

fn jsIdbStoreGetAllKeys(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get_all_keys = try manyOf(vm, args) });
}

fn jsIdbStoreDelete(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "delete requires a key or range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or range");
    return submit(vm, hostFromCtx(ctx), this_val, .{ .delete = range });
}

fn jsIdbStoreClear(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return submit(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, .clear);
}

fn jsIdbStoreCount(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .count = try optionalRange(vm, args) });
}

fn jsIdbStoreCreateIndex(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len < 2) return vm.throwJsError("TypeError", "createIndex requires name and keyPath");
    const idx_name = (try vm.valueToString(args[0])).bytes;
    const key_path = (try vm.valueToString(args[1])).bytes;
    var opts: storage_mod.IndexOptions = .{};
    if (args.len > 2 and args[2] == .object) {
        if (args[2].object.get("unique")) |uv| opts.unique = uv.isTruthy();
    }
    const transaction, const store = try resolveStoreTx(vm, this_val);
    const tx = if (transaction == 0) host.active_upgrade_tx else null;
    (tx orelse return vm.throwJsError("InvalidStateError", "No active upgrade transaction")).createIndex(store.bytes, idx_name, key_path, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };

    const ha = vm.heap.alloc();
    const idx_obj = try vm.heap.newObject(host.idb_index_proto orelse vm.object_proto);
    try idx_obj.set(ha, "name", .{ .string = try vm.heap.newString(idx_name) });
    try idx_obj.set(ha, "__zbe_store_name", .{ .string = store });
    try idx_obj.set(ha, "__zbe_tx_id", this_val.object.getOwn("__zbe_tx_id") orelse .{ .number = 0 });
    return .{ .object = idx_obj };
}

fn jsIdbStoreIndex(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return vm.throwJsError("TypeError", "index requires index name");
    const store_name_v = this_val.object.getOwn("name") orelse return vm.throwJsError("InvalidStateError", "Missing store name");
    const tx_id_v = this_val.object.getOwn("__zbe_tx_id") orelse return vm.throwJsError("InvalidStateError", "Missing transaction");
    const idx_name = (try vm.valueToString(args[0])).bytes;
    const transaction = if (tx_id_v == .number) host.transaction(std.math.lossyCast(u32, tx_id_v.number)) else null;
    const tx = transaction orelse return vm.throwJsError("InvalidStateError", "The transaction is over");
    if (store_name_v != .string or !tx.hasIndex(store_name_v.string.bytes, idx_name)) return vm.throwJsError("NotFoundError", "The object store has no such index");

    const ha = vm.heap.alloc();
    const idx_obj = try vm.heap.newObject(host.idb_index_proto orelse vm.object_proto);
    try idx_obj.set(ha, "name", .{ .string = try vm.heap.newString(idx_name) });
    try idx_obj.set(ha, "__zbe_store_name", store_name_v);
    try idx_obj.set(ha, "__zbe_tx_id", tx_id_v);
    return .{ .object = idx_obj };
}
