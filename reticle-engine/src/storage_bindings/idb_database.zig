const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const idb_store_mod = @import("idb_store.zig");
const idb_tasks_mod = @import("idb_tasks.zig");
const idb_transaction_mod = @import("idb_transaction.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_db_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addHostMethod(vm, idb_db_proto, "createObjectStore", host, jsIdbDbCreateObjectStore);
    try addHostMethod(vm, idb_db_proto, "deleteObjectStore", host, jsIdbDbDeleteObjectStore);
    try addHostMethod(vm, idb_db_proto, "transaction", host, jsIdbDbTransaction);
    try addHostMethod(vm, idb_db_proto, "close", host, jsIdbDbClose);
    host.idb_db_proto = idb_db_proto;
}

const Databases = js_mod.Slot(struct {
    name: *js_mod.value.JsString,
    /// The upgrade that this object was made for.
    upgrade: ?host_mod.TxId,
    closed: bool = false,
}, "IDBDatabase");

/// A connection to a database, for its upgrade if one is in progress.
pub fn makeIdbDatabaseObj(vm: *Vm, host: *StorageBindingsHost, db_name: []const u8, version: u64) !*JsObject {
    const ha = vm.heap.alloc();
    const name = try vm.heap.newString(db_name);
    const upgrade = if (host.upgrade) |upgrade| upgrade.id else null;
    const db = (try Databases.create(vm, host.idb_db_proto orelse vm.realm.object_proto, .{ .name = name, .upgrade = upgrade })).object;
    try db.set(ha, "name", .{ .string = name });
    try db.set(ha, "version", .{ .number = @floatFromInt(version) });
    return db;
}

fn jsIdbDbCreateObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const db = try guard.receiver(vm, Databases, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "createObjectStore requires store name");
    const store_name = try vm.valueToString(args[0]);
    var opts: storage_mod.ObjectStoreOptions = .{};
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("keyPath")) |kp| {
            if (kp == .string) opts.key_path = kp.string.bytes;
        }
        if (args[1].object.get("autoIncrement")) |ai| {
            opts.auto_increment = ai.isTruthy();
        }
    }
    const tx = host.upgradeWith(db.upgrade) orelse {
        return vm.throwJsError("InvalidStateError", "createObjectStore is only allowed during onupgradeneeded");
    };
    tx.createObjectStore(store_name.bytes, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };
    return .{ .object = try idb_store_mod.create(vm, host, db.upgrade.?, store_name) };
}

fn jsIdbDbDeleteObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const db = try guard.receiver(vm, Databases, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "deleteObjectStore requires store name");
    const store_name = (try vm.valueToString(args[0])).bytes;
    const tx = host.upgradeWith(db.upgrade) orelse {
        return vm.throwJsError("InvalidStateError", "deleteObjectStore is only allowed during onupgradeneeded");
    };
    tx.deleteObjectStore(store_name) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };
    return .undefined;
}

fn jsIdbDbClose(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    (try guard.receiver(vmFromOpaque(vm_p), Databases, this_val)).closed = true;
    return .undefined;
}

fn jsIdbDbTransaction(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const db = try guard.receiver(vm, Databases, this_val);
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
        } else if (!std.mem.eql(u8, ms, "readonly")) return vm.throwJsError("TypeError", "The mode of a transaction is readonly or readwrite");
    }

    if (host.upgradeWith(db.upgrade) != null) return vm.throwJsError("InvalidStateError", "The database is being upgraded");
    if (db.closed) return vm.throwJsError("InvalidStateError", "The connection to the database is closed");
    var tx = host.idb.beginTransaction(host.current_origin, db.name.bytes, store_names.items, mode) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return vm.throwJsError("DOMException", @errorName(err));
    };
    var tx_moved = false;
    errdefer if (!tx_moved) tx.deinit();

    const ha = vm.heap.alloc();
    const tx_obj = try vm.heap.newObject(host.idb_tx_proto orelse vm.realm.object_proto);
    const state = try idb_transaction_mod.Transactions.attach(vm, tx_obj, .{ .id = 0, .database = this_val.object });
    state.id = host.allocOpenTx(tx, tx_obj) catch {
        return vm.throwJsError("QuotaExceededError", "Too many open IndexedDB transactions");
    };
    tx_moved = true;
    errdefer host.releaseOpenTx(state.id);

    try tx_obj.set(ha, "mode", .{ .string = try vm.heap.newString(mode_str) });
    try tx_obj.set(ha, "db", this_val);
    try tx_obj.set(ha, "error", .null_val);
    try tx_obj.set(ha, "oncomplete", .null_val);
    try tx_obj.set(ha, "onerror", .null_val);
    try tx_obj.set(ha, "onabort", .null_val);

    // It ends when it has no requests left.
    try idb_tasks_mod.wake(vm, host);
    return .{ .object = tx_obj };
}
