const std = @import("std");
const js_mod = @import("js");
const host_mod = @import("host.zig");
const idb_tasks_mod = @import("idb_tasks.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_tx_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_tx_proto, "objectStore", host, jsIdbTxObjectStore);
    try addHostMethod(vm, idb_tx_proto, "commit", host, jsIdbTxCommit);
    try addHostMethod(vm, idb_tx_proto, "abort", host, jsIdbTxAbort);
    host.idb_tx_proto = idb_tx_proto;
}

fn jsIdbTxObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return vm.throwJsError("TypeError", "objectStore requires store name");
    const tx_id_val = this_val.object.getOwn("__zbe_tx_id") orelse return vm.throwJsError("InvalidStateError", "Invalid transaction");
    const store_name = (try vm.valueToString(args[0])).bytes;
    const slot = if (tx_id_val == .number) host.findOpenTx(std.math.lossyCast(u32, tx_id_val.number)) else null;
    if (slot == null or slot.?.state == .aborted) return vm.throwJsError("InvalidStateError", "The transaction is over");
    if (!slot.?.tx.hasStore(store_name)) return vm.throwJsError("NotFoundError", "The transaction has no such object store");

    const ha = vm.heap.alloc();
    const store_obj = try vm.heap.newObject(host.idb_store_proto orelse vm.object_proto);
    try store_obj.set(ha, "name", .{ .string = try vm.heap.newString(store_name) });
    try store_obj.set(ha, "__zbe_tx_id", tx_id_val);
    try store_obj.set(ha, "transaction", this_val);
    return .{ .object = store_obj };
}

fn jsIdbTxCommit(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const tx_id_val = this_val.object.getOwn("__zbe_tx_id") orelse return .undefined;
    if (tx_id_val != .number) return .undefined;
    const slot = host.findOpenTx(std.math.lossyCast(u32, tx_id_val.number)) orelse return .undefined;
    if (slot.state == .inactive) return vm.throwJsError("InvalidStateError", "The transaction is not active");
    if (slot.state == .active) slot.state = .committing;
    try idb_tasks_mod.wake(vm, host);
    return .undefined;
}

fn jsIdbTxAbort(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const tx_id_val = this_val.object.getOwn("__zbe_tx_id") orelse return .undefined;
    if (tx_id_val != .number) return .undefined;
    const slot = host.findOpenTx(std.math.lossyCast(u32, tx_id_val.number)) orelse return .undefined;
    slot.state = .aborted;
    slot.tx.abort();
    try idb_tasks_mod.wake(vm, host);
    return .undefined;
}
