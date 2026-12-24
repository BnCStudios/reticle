const js_mod = @import("js");
const host_mod = @import("host.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost, _: *JsObject) !void {
    const vm = &host.js.inner;
    const idb_tx_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_tx_proto, "objectStore", host, jsIdbTxObjectStore);
    try addHostMethod(vm, idb_tx_proto, "commit", host, jsIdbTxCommit);
    try addHostMethod(vm, idb_tx_proto, "abort", host, jsIdbTxAbort);
    host.idb_tx_proto = idb_tx_proto;
}

fn commitTxSlot(vm: *Vm, host: *StorageBindingsHost, tx_id: u32) !void {
    const slot = host.findOpenTx(tx_id) orelse return;
    const tx_obj = slot.tx_obj;
    const commit_err: ?anyerror = blk: {
        slot.tx.commit() catch |err| break :blk err;
        break :blk null;
    };
    host.releaseOpenTx(tx_id);

    if (commit_err) |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        if (tx_obj) |to| {
            if (to.getOwn("onerror")) |cb| {
                if (cb == .function or cb == .native_fn) {
                    _ = try vm.callValue(cb, .{ .object = to }, &.{});
                }
            }
        }
        return;
    }

    if (tx_obj) |to| {
        if (to.getOwn("oncomplete")) |cb| {
            if (cb == .function or cb == .native_fn) {
                const ha = vm.heap.alloc();
                const evt = try vm.heap.newObject(vm.object_proto);
                try evt.set(ha, "type", .{ .string = try vm.heap.newString("complete") });
                try evt.set(ha, "target", .{ .object = to });
                _ = try vm.callValue(cb, .{ .object = to }, &.{.{ .object = evt }});
            }
        }
    }
}

pub fn jsIdbAutoCommitTx(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or args[0] != .number) return .undefined;
    const tx_id: u32 = @intFromFloat(args[0].number);
    try commitTxSlot(vm, host, tx_id);
    return .undefined;
}

fn jsIdbTxObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return vm.throwJsError("TypeError", "objectStore requires store name");
    const tx_id_val = this_val.object.getOwn("__zbe_tx_id") orelse return vm.throwJsError("InvalidStateError", "Invalid transaction");
    const store_name = (try vm.valueToString(args[0])).bytes;

    const ha = vm.heap.alloc();
    const store_obj = try vm.heap.newObject(host.idb_store_proto orelse vm.object_proto);
    try store_obj.set(ha, "name", .{ .string = try vm.heap.newString(store_name) });
    try store_obj.set(ha, "__zbe_tx_id", tx_id_val);
    return .{ .object = store_obj };
}

fn jsIdbTxCommit(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const tx_id_val = this_val.object.getOwn("__zbe_tx_id") orelse return .undefined;
    if (tx_id_val != .number) return .undefined;
    const tx_id: u32 = @intFromFloat(tx_id_val.number);
    try commitTxSlot(vm, host, tx_id);
    return .undefined;
}

fn jsIdbTxAbort(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const tx_id_val = this_val.object.getOwn("__zbe_tx_id") orelse return .undefined;
    if (tx_id_val != .number) return .undefined;
    const tx_id: u32 = @intFromFloat(tx_id_val.number);
    if (host.findOpenTx(tx_id)) |slot| {
        const tx_obj = slot.tx_obj;
        slot.tx.abort();
        host.releaseOpenTx(tx_id);
        if (tx_obj) |to| {
            if (to.getOwn("onabort")) |cb| {
                if (cb == .function or cb == .native_fn) {
                    _ = try vm.callValue(cb, .{ .object = to }, &.{});
                }
            }
        }
    }
    return .undefined;
}
