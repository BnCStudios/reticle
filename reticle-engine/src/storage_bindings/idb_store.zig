const storage_mod = @import("storage");
const js_mod = @import("js");
const numbers = @import("../bridge/numbers.zig");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const idb_index_mod = @import("idb_index.zig");
const idb_key_range_mod = @import("idb_key_range.zig");
const idb_tasks_mod = @import("idb_tasks.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const extractIdbKeyRange = idb_key_range_mod.extractIdbKeyRange;
const hostFromCtx = host_mod.hostFromCtx;
const jsValueToIdbKey = idb_key_range_mod.jsValueToIdbKey;
const optionalRange = idb_key_range_mod.optionalRange;
const vmFromOpaque = host_mod.vmFromOpaque;

const Stores = js_mod.Slot(struct { transaction: host_mod.TxId, name: *JsString }, "IDBObjectStore");

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_store_proto = try vm.heap.newObject(vm.realm.object_proto);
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

pub fn create(vm: *Vm, host: *StorageBindingsHost, transaction: host_mod.TxId, name: *JsString) !*JsObject {
    const store = (try Stores.create(vm, host.idb_store_proto orelse vm.realm.object_proto, .{ .transaction = transaction, .name = name })).object;
    try store.set(vm.heap.alloc(), "name", .{ .string = name });
    return store;
}

fn submit(vm: *Vm, host: *StorageBindingsHost, this_val: Value, operation: idb_tasks_mod.Operation) !Value {
    const store = try guard.receiver(vm, Stores, this_val);
    return idb_tasks_mod.submit(vm, host, store.transaction, store.name, null, operation);
}

fn put(vm: *Vm, host: *StorageBindingsHost, this_val: Value, args: []const Value, is_add: bool) !Value {
    const store = try guard.receiver(vm, Stores, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "put/add requires a value");
    try idb_tasks_mod.needWritable(vm, host, store.transaction);
    const key = if (args.len > 1 and args[1] != .undefined)
        jsValueToIdbKey(args[1]) orelse return vm.throwJsError("DataError", "Invalid key")
    else
        null;
    const text = try idb_tasks_mod.copyValue(vm, host, store.transaction, args[0]);
    return idb_tasks_mod.submit(vm, host, store.transaction, store.name, null, .{ .put = .{ .value = text, .key = key, .is_add = is_add } });
}

fn jsIdbStorePut(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return put(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, args, false);
}

fn jsIdbStoreAdd(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return put(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, args, true);
}

fn jsIdbStoreGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Stores, this_val);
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
    _ = try guard.receiver(vm, Stores, this_val);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get_all = try manyOf(vm, args) });
}

fn jsIdbStoreGetAllKeys(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Stores, this_val);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .get_all_keys = try manyOf(vm, args) });
}

fn jsIdbStoreDelete(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Stores, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "delete requires a key or range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or range");
    return submit(vm, hostFromCtx(ctx), this_val, .{ .delete = range });
}

fn jsIdbStoreClear(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return submit(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, .clear);
}

fn jsIdbStoreCount(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Stores, this_val);
    return submit(vm, hostFromCtx(ctx), this_val, .{ .count = try optionalRange(vm, args) });
}

fn jsIdbStoreCreateIndex(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const store = try guard.receiver(vm, Stores, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "createIndex requires name and keyPath");
    const name = try vm.valueToString(args[0]);
    const key_path = (try vm.valueToString(args[1])).bytes;
    var opts: storage_mod.IndexOptions = .{};
    if (args.len > 2 and args[2] == .object) {
        if (args[2].object.get("unique")) |uv| opts.unique = uv.isTruthy();
    }
    const tx = host.upgradeWith(store.transaction) orelse return vm.throwJsError("InvalidStateError", "No active upgrade transaction");
    tx.createIndex(store.name.bytes, name.bytes, key_path, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };
    return idb_index_mod.create(vm, host, .{ .transaction = store.transaction, .store = store.name, .name = name });
}

fn jsIdbStoreIndex(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const store = try guard.receiver(vm, Stores, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "index requires index name");
    const name = try vm.valueToString(args[0]);
    const tx = host.transaction(store.transaction) orelse return vm.throwJsError("InvalidStateError", "The transaction is over");
    if (!tx.hasIndex(store.name.bytes, name.bytes)) return vm.throwJsError("NotFoundError", "The object store has no such index");
    return idb_index_mod.create(vm, host, .{ .transaction = store.transaction, .store = store.name, .name = name });
}
