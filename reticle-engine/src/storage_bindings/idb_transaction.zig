const js_mod = @import("js");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const idb_store_mod = @import("idb_store.zig");
const idb_tasks_mod = @import("idb_tasks.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

pub const Transactions = js_mod.Slot(struct { id: host_mod.TxId, database: *js_mod.value.JsObject }, "IDBTransaction");

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_tx_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, idb_tx_proto, "objectStore", host, jsIdbTxObjectStore);
    try addHostMethod(vm, idb_tx_proto, "commit", host, jsIdbTxCommit);
    try addHostMethod(vm, idb_tx_proto, "abort", host, jsIdbTxAbort);
    host.idb_tx_proto = idb_tx_proto;
}

fn jsIdbTxObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const id = (try guard.receiver(vm, Transactions, this_val)).id;
    if (args.len == 0) return vm.throwJsError("TypeError", "objectStore requires store name");
    const store_name = try vm.valueToString(args[0]);
    const slot = host.findOpenTx(id);
    if (slot == null or slot.?.state == .aborted) return vm.throwJsError("InvalidStateError", "The transaction is over");
    if (!slot.?.tx.hasStore(store_name.bytes)) return vm.throwJsError("NotFoundError", "The transaction has no such object store");
    const store = try idb_store_mod.create(vm, host, id, store_name);
    try store.set(vm.heap.alloc(), "transaction", this_val);
    return .{ .object = store };
}

fn jsIdbTxCommit(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const state = try guard.receiver(vm, Transactions, this_val);
    const slot = host.findOpenTx(state.id) orelse return .undefined;
    if (slot.state == .inactive) return vm.throwJsError("InvalidStateError", "The transaction is not active");
    if (slot.state == .active) slot.state = .committing;
    try idb_tasks_mod.wake(vm, host);
    return .undefined;
}

fn jsIdbTxAbort(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const state = try guard.receiver(vm, Transactions, this_val);
    const slot = host.findOpenTx(state.id) orelse return .undefined;
    slot.state = .aborted;
    slot.tx.abort();
    try idb_tasks_mod.wake(vm, host);
    return .undefined;
}
