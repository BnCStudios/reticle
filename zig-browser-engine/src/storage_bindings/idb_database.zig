const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const host_mod = @import("host.zig");
const idb_transaction_mod = @import("idb_transaction.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const jsIdbAutoCommitTx = idb_transaction_mod.jsIdbAutoCommitTx;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost, _: *JsObject) !void {
    const vm = &host.js.inner;
    const idb_db_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_db_proto, "createObjectStore", host, jsIdbDbCreateObjectStore);
    try addHostMethod(vm, idb_db_proto, "deleteObjectStore", host, jsIdbDbDeleteObjectStore);
    try addHostMethod(vm, idb_db_proto, "transaction", host, jsIdbDbTransaction);
    try addHostMethod(vm, idb_db_proto, "close", host, jsIdbDbClose);
    host.idb_db_proto = idb_db_proto;
}

pub fn makeIdbDatabaseObj(vm: *Vm, host: *StorageBindingsHost, db_name: []const u8, version: u64, is_upgrade: bool) !*JsObject {
    const ha = vm.heap.alloc();
    const db = try vm.heap.newObject(host.idb_db_proto orelse vm.object_proto);
    try db.set(ha, "name", .{ .string = try vm.heap.newString(db_name) });
    try db.set(ha, "version", .{ .number = @floatFromInt(version) });
    try db.set(ha, "__zbe_idb_upgrade", .{ .bool_val = is_upgrade });
    try db.set(ha, "__zbe_idb_closed", .{ .bool_val = false });
    return db;
}

fn jsIdbDbCreateObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    _ = this_val;
    const tx = host.active_upgrade_tx orelse {
        return vm.throwJsError("InvalidStateError", "createObjectStore is only allowed during onupgradeneeded");
    };
    if (args.len == 0) return vm.throwJsError("TypeError", "createObjectStore requires store name");
    const store_name = (try vm.valueToString(args[0])).bytes;
    var opts: storage_mod.ObjectStoreOptions = .{};
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("keyPath")) |kp| {
            if (kp == .string) opts.key_path = kp.string.bytes;
        }
        if (args[1].object.get("autoIncrement")) |ai| {
            opts.auto_increment = ai.isTruthy();
        }
    }
    tx.createObjectStore(store_name, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };

    const ha = vm.heap.alloc();
    const store_obj = try vm.heap.newObject(host.idb_store_proto orelse vm.object_proto);
    try store_obj.set(ha, "name", .{ .string = try vm.heap.newString(store_name) });
    try store_obj.set(ha, "__zbe_tx_id", .{ .number = 0 }); // 0 = active_upgrade_tx
    return .{ .object = store_obj };
}

fn jsIdbDbDeleteObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const tx = host.active_upgrade_tx orelse {
        return vm.throwJsError("InvalidStateError", "deleteObjectStore is only allowed during onupgradeneeded");
    };
    if (args.len == 0) return vm.throwJsError("TypeError", "deleteObjectStore requires store name");
    const store_name = (try vm.valueToString(args[0])).bytes;
    tx.deleteObjectStore(store_name) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };
    return .undefined;
}

fn jsIdbDbClose(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (this_val == .object) {
        try this_val.object.set(vm.heap.alloc(), "__zbe_idb_closed", .{ .bool_val = true });
    }
    return .undefined;
}

fn jsIdbDbTransaction(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return vm.throwJsError("TypeError", "Invalid IDBDatabase receiver");
    const db_name_v = this_val.object.getOwn("name") orelse return vm.throwJsError("InvalidStateError", "Missing database name");
    const db_name = (try vm.valueToString(db_name_v)).bytes;
    if (args.len == 0) return vm.throwJsError("TypeError", "transaction requires store names");

    var store_names: std.ArrayList([]const u8) = .empty;
    defer store_names.deinit(host.allocator);
    if (args[0] == .array) {
        // Converting a name can call script that changes the array.
        var i: usize = 0;
        while (i < args[0].array.items.items.len) : (i += 1) {
            const it = args[0].array.items.items[i];
            try store_names.append(host.allocator, (try vm.valueToString(it)).bytes);
        }
    } else {
        try store_names.append(host.allocator, (try vm.valueToString(args[0])).bytes);
    }

    var mode: storage_mod.TransactionMode = .readonly;
    var mode_str: []const u8 = "readonly";
    if (args.len > 1 and args[1] != .undefined and args[1] != .null_val) {
        const ms = (try vm.valueToString(args[1])).bytes;
        if (std.mem.eql(u8, ms, "readwrite")) {
            mode = .readwrite;
            mode_str = "readwrite";
        }
    }

    var tx = host.idb.beginTransaction(host.current_origin, db_name, store_names.items, mode) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };
    var tx_moved = false;
    errdefer if (!tx_moved) tx.deinit();

    const ha = vm.heap.alloc();
    const tx_obj = try vm.heap.newObject(host.idb_tx_proto orelse vm.object_proto);
    const tx_id = host.allocOpenTx(tx, tx_obj) catch {
        return vm.throwJsError("QuotaExceededError", "Too many open IndexedDB transactions");
    };
    tx_moved = true;
    errdefer host.releaseOpenTx(tx_id);

    try tx_obj.set(ha, "__zbe_tx_id", .{ .number = @floatFromInt(tx_id) });
    try tx_obj.set(ha, "mode", .{ .string = try vm.heap.newString(mode_str) });
    try tx_obj.set(ha, "oncomplete", .null_val);
    try tx_obj.set(ha, "onerror", .null_val);
    try tx_obj.set(ha, "onabort", .null_val);

    // Schedule auto-commit at end of microtask checkpoint if still active.
    const p = try vm.heap.newPromise();
    const auto_commit = try vm.heap.newNativeFn("__zbe_idb_autocommit", jsIdbAutoCommitTx, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = auto_commit },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .number = @floatFromInt(tx_id) },
    });

    return .{ .object = tx_obj };
}
