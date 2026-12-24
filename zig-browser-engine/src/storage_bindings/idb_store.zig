const storage_mod = @import("storage");
const js_mod = @import("js");
const host_mod = @import("host.zig");
const idb_key_range_mod = @import("idb_key_range.zig");
const idb_request_mod = @import("idb_request.zig");
const json_mod = @import("json.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const extractIdbKeyRange = idb_key_range_mod.extractIdbKeyRange;
const hostFromCtx = host_mod.hostFromCtx;
const idbKeyToJsValue = idb_key_range_mod.idbKeyToJsValue;
const jsValueToIdbKey = idb_key_range_mod.jsValueToIdbKey;
const jsonParseValue = json_mod.jsonParseValue;
const jsonStringifyValue = json_mod.jsonStringifyValue;
const makeIdbRequestObj = idb_request_mod.makeIdbRequestObj;
const scheduleIdbRequestFire = idb_request_mod.scheduleIdbRequestFire;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost, _: *JsObject) !void {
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

fn resolveStoreTx(host: *StorageBindingsHost, this_val: Value) ?struct { tx: *storage_mod.IdbTransaction, store_name: []const u8 } {
    if (this_val != .object) return null;
    const name_v = this_val.object.getOwn("name") orelse return null;
    if (name_v != .string) return null;
    const tx_id_v = this_val.object.getOwn("__zbe_tx_id") orelse return null;
    if (tx_id_v != .number) return null;
    const tx_id: u32 = @intFromFloat(tx_id_v.number);
    if (tx_id == 0) {
        const up_tx = host.active_upgrade_tx orelse return null;
        return .{ .tx = up_tx, .store_name = name_v.string.bytes };
    }
    const slot = host.findOpenTx(tx_id) orelse return null;
    return .{ .tx = &slot.tx, .store_name = name_v.string.bytes };
}

fn jsIdbStorePutInternal(vm: *Vm, host: *StorageBindingsHost, this_val: Value, args: []const Value, is_add: bool) !Value {
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    if (args.len == 0) return vm.throwJsError("TypeError", "put/add requires a value");

    const val_json = try jsonStringifyValue(vm, args[0]);
    const explicit_key: ?storage_mod.IdbKey = if (args.len > 1 and args[1] != .undefined and args[1] != .null_val)
        jsValueToIdbKey(args[1])
    else
        null;

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();

    var key_res = (if (is_add)
        resolved.tx.add(host.allocator, resolved.store_name, val_json, explicit_key)
    else
        resolved.tx.put(host.allocator, resolved.store_name, val_json, explicit_key)) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    defer key_res.deinit(host.allocator);

    try req.set(ha, "result", try idbKeyToJsValue(vm, key_res));
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbStorePut(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return jsIdbStorePutInternal(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, args, false);
}

fn jsIdbStoreAdd(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return jsIdbStorePutInternal(vmFromOpaque(vm_p), hostFromCtx(ctx), this_val, args, true);
}

fn jsIdbStoreGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    if (args.len == 0) return vm.throwJsError("TypeError", "get requires a key or key range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or key range");

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    const raw_opt = resolved.tx.get(host.allocator, resolved.store_name, range) catch |err| {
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

fn jsIdbStoreGetAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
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
    const records = resolved.tx.getAll(host.allocator, resolved.store_name, range_opt, limit_opt) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    defer {
        for (records) |*r| r.deinit(host.allocator);
        host.allocator.free(records);
    }
    const arr = try vm.heap.newArray();
    for (records) |r| {
        try arr.items.append(ha, try jsonParseValue(vm, r.value));
    }
    try req.set(ha, "result", .{ .array = arr });
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbStoreGetAllKeys(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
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
    const keys = resolved.tx.getAllKeys(host.allocator, resolved.store_name, range_opt, limit_opt) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    defer {
        for (keys) |*k| k.deinit(host.allocator);
        host.allocator.free(keys);
    }
    const arr = try vm.heap.newArray();
    for (keys) |k| {
        try arr.items.append(ha, try idbKeyToJsValue(vm, k));
    }
    try req.set(ha, "result", .{ .array = arr });
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbStoreDelete(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    if (args.len == 0) return vm.throwJsError("TypeError", "delete requires a key or range");
    const range = extractIdbKeyRange(args[0]) orelse return vm.throwJsError("DataError", "Invalid key or range");

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    _ = resolved.tx.deleteRange(resolved.store_name, range) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    try req.set(ha, "result", .undefined);
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbStoreClear(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    resolved.tx.clear(resolved.store_name) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "error", .{ .err = err_obj });
        try scheduleIdbRequestFire(vm, host, req, true);
        return .{ .object = req };
    };
    try req.set(ha, "result", .undefined);
    try scheduleIdbRequestFire(vm, host, req, false);
    return .{ .object = req };
}

fn jsIdbStoreCount(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
    const range_opt: ?storage_mod.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
        extractIdbKeyRange(args[0])
    else
        null;

    const req = try makeIdbRequestObj(vm);
    const ha = vm.heap.alloc();
    const n = resolved.tx.count(resolved.store_name, range_opt) catch |err| {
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

fn jsIdbStoreCreateIndex(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resolved = resolveStoreTx(host, this_val) orelse return vm.throwJsError("InvalidStateError", "No active upgrade transaction");
    if (args.len < 2) return vm.throwJsError("TypeError", "createIndex requires name and keyPath");
    const idx_name = (try vm.valueToString(args[0])).bytes;
    const key_path = (try vm.valueToString(args[1])).bytes;
    var opts: storage_mod.IndexOptions = .{};
    if (args.len > 2 and args[2] == .object) {
        if (args[2].object.get("unique")) |uv| opts.unique = uv.isTruthy();
    }
    resolved.tx.createIndex(resolved.store_name, idx_name, key_path, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };

    const ha = vm.heap.alloc();
    const idx_obj = try vm.heap.newObject(host.idb_index_proto orelse vm.object_proto);
    try idx_obj.set(ha, "name", .{ .string = try vm.heap.newString(idx_name) });
    try idx_obj.set(ha, "__zbe_store_name", .{ .string = try vm.heap.newString(resolved.store_name) });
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

    const ha = vm.heap.alloc();
    const idx_obj = try vm.heap.newObject(host.idb_index_proto orelse vm.object_proto);
    try idx_obj.set(ha, "name", .{ .string = try vm.heap.newString(idx_name) });
    try idx_obj.set(ha, "__zbe_store_name", store_name_v);
    try idx_obj.set(ha, "__zbe_tx_id", tx_id_v);
    return .{ .object = idx_obj };
}
