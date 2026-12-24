const storage_mod = @import("storage");
const js_mod = @import("js");
const host_mod = @import("host.zig");
const idb_key_range_mod = @import("idb_key_range.zig");
const idb_request_mod = @import("idb_request.zig");
const json_mod = @import("json.zig");

const Value = js_mod.Value;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const extractIdbKeyRange = idb_key_range_mod.extractIdbKeyRange;
const hostFromCtx = host_mod.hostFromCtx;
const jsonParseValue = json_mod.jsonParseValue;
const makeIdbRequestObj = idb_request_mod.makeIdbRequestObj;
const scheduleIdbRequestFire = idb_request_mod.scheduleIdbRequestFire;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost, _: *JsObject) !void {
    const vm = &host.js.inner;
    const idb_index_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_index_proto, "get", host, jsIdbIndexGet);
    try addHostMethod(vm, idb_index_proto, "getAll", host, jsIdbIndexGetAll);
    try addHostMethod(vm, idb_index_proto, "count", host, jsIdbIndexCount);
    host.idb_index_proto = idb_index_proto;
}

fn resolveIndexTx(host: *StorageBindingsHost, this_val: Value) ?struct { tx: *storage_mod.IdbTransaction, store_name: []const u8, index_name: []const u8 } {
    if (this_val != .object) return null;
    const idx_v = this_val.object.getOwn("name") orelse return null;
    const store_v = this_val.object.getOwn("__zbe_store_name") orelse return null;
    const tx_id_v = this_val.object.getOwn("__zbe_tx_id") orelse return null;
    if (idx_v != .string or store_v != .string or tx_id_v != .number) return null;
    const tx_id: u32 = @intFromFloat(tx_id_v.number);
    const tx_ptr: *storage_mod.IdbTransaction = if (tx_id == 0)
        (host.active_upgrade_tx orelse return null)
    else
        &(host.findOpenTx(tx_id) orelse return null).tx;
    return .{ .tx = tx_ptr, .store_name = store_v.string.bytes, .index_name = idx_v.string.bytes };
}

fn jsIdbIndexGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const r = resolveIndexTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    if (args.len == 0) return vm.throwJsError("TypeError", "index.get requires a key or range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or range");

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    const raw_opt = r.tx.indexGet(host.allocator, r.store_name, r.index_name, range) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    if (raw_opt) |raw| {
        defer host.allocator.free(raw);
        try req.set(ha, "result", try jsonParseValue(vm, raw));
    } else {
        try req.set(ha, "result", .undefined);
    }
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbIndexGetAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const r = resolveIndexTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    const range_opt: ?storage_mod.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
        extractIdbKeyRange(args[0])
    else
        null;
    const limit_opt: ?usize = if (args.len > 1 and args[1] == .number and args[1].number >= 0)
        @intFromFloat(args[1].number)
    else
        null;

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    const records = r.tx.indexGetAll(host.allocator, r.store_name, r.index_name, range_opt, limit_opt) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    defer {
        for (records) |*rec| rec.deinit(host.allocator);
        host.allocator.free(records);
    }
    const arr = try vm.heap.newArray();
    for (records) |rec| {
        try arr.items.append(ha, try jsonParseValue(vm, rec.value));
    }
    try req.set(ha, "result", .{ .array = arr });
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbIndexCount(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const r = resolveIndexTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    const range_opt: ?storage_mod.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
        extractIdbKeyRange(args[0])
    else
        null;

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    const n = r.tx.indexCount(r.store_name, r.index_name, range_opt) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    try req.set(ha, "result", .{ .number = @floatFromInt(n) });
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}
