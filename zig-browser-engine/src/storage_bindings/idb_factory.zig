const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const host_mod = @import("host.zig");
const idb_database_mod = @import("idb_database.zig");
const idb_request_mod = @import("idb_request.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const PendingOpenSlot = host_mod.PendingOpenSlot;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const jsIdbRunReqError = idb_request_mod.jsIdbRunReqError;
const jsIdbRunReqSuccess = idb_request_mod.jsIdbRunReqSuccess;
const makeIdbDatabaseObj = idb_database_mod.makeIdbDatabaseObj;
const makeIdbRequestObj = idb_request_mod.makeIdbRequestObj;
const rejectWithDomError = host_mod.rejectWithDomError;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost, win_obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    const idb_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_obj, "open", host, jsIdbOpen);
    try addHostMethod(vm, idb_obj, "deleteDatabase", host, jsIdbDeleteDatabase);
    try addHostMethod(vm, idb_obj, "databases", host, jsIdbDatabases);
    try vm.setGlobal("indexedDB", .{ .object = idb_obj });
    try win_obj.set(ha, "indexedDB", .{ .object = idb_obj });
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
        return error.AbortError;
    };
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
}

fn jsIdbOpen(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "indexedDB.open requires a database name");
    const name_s = (try vm.valueToString(args[0])).bytes;
    var version: u64 = 1;
    if (args.len > 1 and args[1] != .undefined and args[1] != .null_val) {
        const vf = args[1].toNumber();
        if (!std.math.isFinite(vf) or vf < 1) {
            return vm.throwJsError("TypeError", "Invalid IndexedDB version");
        }
        version = @intFromFloat(vf);
    }

    const req = try makeIdbRequestObj(vm);
    try req.set(vm.heap.alloc(), "onupgradeneeded", .null_val);

    // Reserve a pending open slot so the actual open runs in a microtask after
    // the caller attaches `req.onupgradeneeded` and `req.onsuccess`.
    var slot_opt: ?*PendingOpenSlot = null;
    for (&host.pending_opens) |*s| {
        if (!s.in_use) {
            slot_opt = s;
            break;
        }
    }
    const slot = slot_opt orelse return vm.throwJsError("QuotaExceededError", "Too many pending indexedDB.open requests");
    const done: Value = .{ .string = try vm.heap.newString("done") };
    const aborted: Value = .{ .err = try vm.heap.newError("DOMException", "AbortError") };
    const name_dup = try host.allocator.dupe(u8, name_s);
    errdefer host.allocator.free(name_dup);
    const open_id = host.next_open_id;
    host.next_open_id +%= 1;
    if (host.next_open_id == 0) host.next_open_id = 1;

    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_idb_open_run", jsIdbRunPendingOpen, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .number = @floatFromInt(open_id) },
    });

    // Last, so that no failure leaves a slot behind that nothing will run.
    slot.* = .{
        .in_use = true,
        .id = open_id,
        .is_delete = false,
        .db_name = name_dup,
        .version = version,
        .req_obj = req,
        .done = done,
        .aborted = aborted,
    };
    return .{ .object = req };
}

fn jsIdbDeleteDatabase(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "indexedDB.deleteDatabase requires a database name");
    const name_s = (try vm.valueToString(args[0])).bytes;

    const req = try makeIdbRequestObj(vm);
    var slot_opt: ?*PendingOpenSlot = null;
    for (&host.pending_opens) |*s| {
        if (!s.in_use) {
            slot_opt = s;
            break;
        }
    }
    const slot = slot_opt orelse return vm.throwJsError("QuotaExceededError", "Too many pending indexedDB requests");
    const done: Value = .{ .string = try vm.heap.newString("done") };
    const aborted: Value = .{ .err = try vm.heap.newError("DOMException", "AbortError") };
    const name_dup = try host.allocator.dupe(u8, name_s);
    errdefer host.allocator.free(name_dup);
    const open_id = host.next_open_id;
    host.next_open_id +%= 1;
    if (host.next_open_id == 0) host.next_open_id = 1;

    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_idb_open_run", jsIdbRunPendingOpen, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .number = @floatFromInt(open_id) },
    });

    // Last, so that no failure leaves a slot behind that nothing will run.
    slot.* = .{
        .in_use = true,
        .id = open_id,
        .is_delete = true,
        .db_name = name_dup,
        .version = 0,
        .req_obj = req,
        .done = done,
        .aborted = aborted,
    };
    return .{ .object = req };
}

fn jsIdbRunPendingOpen(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or args[0] != .number) return .undefined;
    const target_id: u32 = @intFromFloat(args[0].number);

    var found_slot: ?*PendingOpenSlot = null;
    for (&host.pending_opens) |*s| {
        if (s.in_use and s.id == target_id) {
            found_slot = s;
            break;
        }
    }
    const slot = found_slot orelse return .undefined;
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
            _ = try jsIdbRunReqError(vm_p, ctx, .undefined, &.{.{ .object = req }});
            return .undefined;
        };
        try req.set(ha, "result", .{ .bool_val = deleted });
        try req.set(ha, "readyState", pending.done);
        finished = true;
        _ = try jsIdbRunReqSuccess(vm_p, ctx, .undefined, &.{.{ .object = req }});
        return .undefined;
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
        _ = try jsIdbRunReqError(vm_p, ctx, .undefined, &.{.{ .object = req }});
        return .undefined;
    };

    try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .storage, "indexedDB.open", db_name);
    const db_obj = try makeIdbDatabaseObj(vm, host, db_name, final_ver, false);
    try req.set(ha, "result", .{ .object = db_obj });
    try req.set(ha, "readyState", pending.done);
    finished = true;
    _ = try jsIdbRunReqSuccess(vm_p, ctx, .undefined, &.{.{ .object = req }});
    return .undefined;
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
