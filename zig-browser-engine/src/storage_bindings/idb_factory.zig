const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const numbers = @import("../bridge/numbers.zig");
const host_mod = @import("host.zig");
const idb_database_mod = @import("idb_database.zig");
const idb_request_mod = @import("idb_request.zig");
const idb_tasks_mod = @import("idb_tasks.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const PendingOpenSlot = host_mod.PendingOpenSlot;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const fire = idb_request_mod.fire;
const makeIdbDatabaseObj = idb_database_mod.makeIdbDatabaseObj;
const makeIdbRequestObj = idb_request_mod.makeIdbRequestObj;
const rejectWithDomError = host_mod.rejectWithDomError;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost) !void {
    const vm = &host.js.inner;
    const idb_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_obj, "open", host, jsIdbOpen);
    try addHostMethod(vm, idb_obj, "deleteDatabase", host, jsIdbDeleteDatabase);
    try addHostMethod(vm, idb_obj, "databases", host, jsIdbDatabases);
    try vm.global_object.set(vm.heap.alloc(), "indexedDB", .{ .object = idb_obj });
}

const UpgradeBridgeCtx = struct {
    vm: *Vm,
    host: *StorageBindingsHost,
    req_obj: *JsObject,
    db_name: []const u8,
    /// Why the engine could not run the callback. `IdbError` has no room for it.
    failure: ?anyerror = null,
};

fn idbUpgradeCallback(ctx: *UpgradeBridgeCtx, tx: *storage_mod.IdbTransaction, old_ver: u64, new_ver: u64) storage_mod.indexeddb.IdbError!void {
    runUpgradeCallback(ctx, tx, old_ver, new_ver) catch |err| {
        if (err != error.JsException) ctx.failure = err;
        tx.abort();
    };
    if (tx.state != .aborted) return;
    idb_tasks_mod.refuseUpgradeRequests(ctx.vm, ctx.host, ctx.failure == null) catch |err| {
        ctx.failure = err;
    };
    return error.AbortError;
}

fn runUpgradeCallback(ctx: *UpgradeBridgeCtx, tx: *storage_mod.IdbTransaction, old_ver: u64, new_ver: u64) !void {
    const prev = ctx.host.active_upgrade_tx;
    ctx.host.active_upgrade_tx = tx;
    defer ctx.host.active_upgrade_tx = prev;

    const ha = ctx.vm.heap.alloc();
    const db_obj = try makeIdbDatabaseObj(ctx.vm, ctx.host, ctx.db_name, new_ver, true);
    try ctx.req_obj.set(ha, "result", .{ .object = db_obj });

    if (ctx.req_obj.getOwn("onupgradeneeded")) |cb| {
        if (cb == .function or cb == .native_fn) {
            const evt = try ctx.vm.heap.newObject(ctx.vm.object_proto);
            try evt.set(ha, "type", .{ .string = try ctx.vm.heap.newString("upgradeneeded") });
            try evt.set(ha, "target", .{ .object = ctx.req_obj });
            try evt.set(ha, "oldVersion", .{ .number = @floatFromInt(old_ver) });
            try evt.set(ha, "newVersion", .{ .number = @floatFromInt(new_ver) });
            _ = try ctx.vm.callValue(cb, .{ .object = ctx.req_obj }, &.{.{ .object = evt }});
        }
    }
    try idb_tasks_mod.answerUpgradeRequests(ctx.vm, ctx.host, tx);
}

fn jsIdbOpen(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "indexedDB.open requires a database name");
    const name = (try vm.valueToString(args[0])).bytes;
    var version: u64 = 1;
    if (args.len > 1 and args[1] != .undefined) {
        version = try numbers.enforceRange(u64, vm, args[1]);
        if (version == 0) return vm.throwJsError("TypeError", "The version of a database is at least 1");
    }
    const req = try makeIdbRequestObj(vm);
    try req.set(vm.heap.alloc(), "onupgradeneeded", .null_val);
    return addPending(vm, hostFromCtx(ctx), req, name, version, false);
}

fn jsIdbDeleteDatabase(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "indexedDB.deleteDatabase requires a database name");
    const name = (try vm.valueToString(args[0])).bytes;
    return addPending(vm, hostFromCtx(ctx), try makeIdbRequestObj(vm), name, 0, true);
}

/// Opening and deleting happen after the caller had time to add its handlers to `req`.
fn addPending(vm: *Vm, host: *StorageBindingsHost, req: *JsObject, name: []const u8, version: u64, is_delete: bool) !Value {
    const slot = for (&host.pending_opens) |*s| {
        if (!s.in_use) break s;
    } else return vm.throwJsError("QuotaExceededError", "Too many pending indexedDB requests");
    const done: Value = .{ .string = try vm.heap.newString("done") };
    const aborted: Value = .{ .err = try vm.heap.newError("DOMException", "AbortError") };
    const name_dup = try host.allocator.dupe(u8, name);
    errdefer host.allocator.free(name_dup);
    try idb_tasks_mod.wake(vm, host);

    // Last, so that no failure leaves a slot behind that nothing will run.
    slot.* = .{
        .in_use = true,
        .id = host.next_open_id,
        .is_delete = is_delete,
        .db_name = name_dup,
        .version = version,
        .req_obj = req,
        .done = done,
        .aborted = aborted,
    };
    host.next_open_id +%= 1;
    if (host.next_open_id == 0) host.next_open_id = 1;
    return .{ .object = req };
}

/// Opens or deletes the first database that waits for nothing. False when there is none.
pub fn runNext(vm: *Vm, host: *StorageBindingsHost) !bool {
    var first: ?*PendingOpenSlot = null;
    for (&host.pending_opens) |*slot| {
        if (!slot.in_use or (first != null and first.?.id < slot.id)) continue;
        const waits = mustWait(host, slot) catch |err| {
            slot.abandon(vm.heap.alloc());
            host.allocator.free(slot.db_name);
            slot.* = .{};
            return err;
        };
        if (!waits) first = slot;
    }
    try runPending(vm, host, first orelse return false);
    return true;
}

/// Requests for one database are done in order, and changing it waits for its transactions.
fn mustWait(host: *StorageBindingsHost, slot: *const PendingOpenSlot) !bool {
    for (&host.pending_opens) |*earlier| {
        if (earlier.in_use and earlier.id < slot.id and std.mem.eql(u8, earlier.db_name, slot.db_name)) return true;
    }
    return host.idb.isBlocked(host.current_origin, slot.db_name, if (slot.is_delete) null else slot.version);
}

fn runPending(vm: *Vm, host: *StorageBindingsHost, slot: *PendingOpenSlot) !void {
    const db_name = slot.db_name;
    const version = slot.version;
    const is_delete = slot.is_delete;
    const req = slot.req_obj;
    const pending = slot.*;
    slot.* = .{};
    defer host.allocator.free(db_name);

    const ha = vm.heap.alloc();
    var finished = false;
    errdefer if (!finished) pending.abandon(ha);
    if (is_delete) {
        const deleted = host.idb.deleteDatabase(host.current_origin, db_name) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const err_obj = try vm.heap.newError("DOMException", @errorName(err));
            try req.set(ha, "error", .{ .err = err_obj });
            try req.set(ha, "readyState", pending.done);
            finished = true;
            try fire(vm, req, "onerror", "error");
            return;
        };
        try req.set(ha, "result", .{ .bool_val = deleted });
        try req.set(ha, "readyState", pending.done);
        finished = true;
        try fire(vm, req, "onsuccess", "success");
        return;
    }

    var up_ctx = UpgradeBridgeCtx{
        .vm = vm,
        .host = host,
        .req_obj = req,
        .db_name = db_name,
    };
    const final_ver = host.idb.open(host.current_origin, db_name, version, &up_ctx, idbUpgradeCallback) catch |err| {
        if (up_ctx.failure) |failure| return failure;
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const err_obj = try vm.heap.newError("DOMException", @errorName(err));
        try req.set(ha, "result", .undefined);
        try req.set(ha, "error", .{ .err = err_obj });
        try req.set(ha, "readyState", pending.done);
        finished = true;
        try fire(vm, req, "onerror", "error");
        return;
    };

    try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .storage, "indexedDB.open", db_name);
    const db_obj = try makeIdbDatabaseObj(vm, host, db_name, final_ver, false);
    try req.set(ha, "result", .{ .object = db_obj });
    try req.set(ha, "readyState", pending.done);
    finished = true;
    try fire(vm, req, "onsuccess", "success");
}

fn jsIdbDatabases(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const infos = host.idb.databases(host.allocator, host.current_origin) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    defer {
        for (infos) |*info| info.deinit(host.allocator);
        host.allocator.free(infos);
    }
    const arr = try vm.heap.newArray();
    const ha = vm.heap.alloc();
    for (infos) |info| {
        const entry = try vm.heap.newObject(vm.object_proto);
        try entry.set(ha, "name", .{ .string = try vm.heap.newString(info.name) });
        try entry.set(ha, "version", .{ .number = @floatFromInt(info.version) });
        try arr.items.append(ha, .{ .object = entry });
    }
    try vm.resolvePromise(p, .{ .array = arr });
    return .{ .promise = p };
}
