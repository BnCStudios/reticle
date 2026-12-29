const std = @import("std");
const js_mod = @import("js");
const storage_mod = @import("storage");
const devtools_mod = @import("../devtools.zig");
const guard = @import("../guard.zig");
const timers_mod = @import("../timers.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;

pub const max_open_idb_txs: usize = 256;
pub const max_pending_idb_opens: usize = 32;

/// The number of a transaction, which no other gets, so that an object of one that is over leads nowhere.
pub const TxId = u64;

/// The upgrade in progress.
pub const Upgrade = struct { id: TxId, tx: *storage_mod.IdbTransaction };

pub const OpenTxSlot = struct {
    in_use: bool = false,
    id: TxId = 0,
    tx: storage_mod.IdbTransaction = undefined,
    tx_obj: ?*JsObject = null,
    state: enum {
        active,
        /// While a value for it is copied, which can run script.
        inactive,
        /// Script asked for the commit, which comes after the requests made before.
        committing,
        /// Its requests and the page still have to be told.
        aborted,
    } = .active,
    /// How many of its requests wait in `idb_queue`.
    waiting: usize = 0,
};

pub const PendingOpenSlot = struct {
    in_use: bool = false,
    id: u32 = 0,
    is_delete: bool = false,
    db_name: []u8 = &.{},
    version: u64 = 1,
    req_obj: *JsObject = undefined,
    /// Made beforehand, for when there is no room for them after an engine failure.
    done: Value = .undefined,
    aborted: Value = .undefined,

    /// Ends the request without a result and without running script.
    pub fn abandon(self: *const PendingOpenSlot, ha: std.mem.Allocator) void {
        // `makeIdbRequestObj` created these, so nothing is allocated.
        self.req_obj.set(ha, "result", .undefined) catch {};
        self.req_obj.set(ha, "error", self.aborted) catch {};
        self.req_obj.set(ha, "readyState", self.done) catch {};
    }
};

pub const StorageBindingsHost = struct {
    allocator: std.mem.Allocator,
    js: *js_mod.Engine,
    cache_storage: *storage_mod.CacheStorage,
    idb: *storage_mod.IdbFactory,
    current_origin: *storage_mod.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    timers: *timers_mod.TimerQueue,
    devtools: *devtools_mod.DevToolsBridge,
    /// Whose the timers are.
    window: timers_mod.Owner,
    failures: guard.FailureSink = .{},

    // Shared JS prototypes (reset on navigation)
    cache_proto: ?*JsObject = null,
    cache_resp_proto: ?*JsObject = null,
    cache_headers_proto: ?*JsObject = null,
    idb_db_proto: ?*JsObject = null,
    idb_tx_proto: ?*JsObject = null,
    idb_store_proto: ?*JsObject = null,
    idb_index_proto: ?*JsObject = null,
    idb_key_range_proto: ?*JsObject = null,

    // Active IDB state (bounded, always cleaned up on clearRuntime / deinit)
    upgrade: ?Upgrade = null,
    open_txs: [max_open_idb_txs]OpenTxSlot = @splat(.{}),
    next_tx_id: TxId = 1,
    pending_opens: [max_pending_idb_opens]PendingOpenSlot = @splat(.{}),
    next_open_id: u32 = 1,
    /// `idb_tasks.Queue`.
    idb_queue: ?*JsObject = null,
    /// `microtask_drops` of when the job that goes on with IndexedDB was added; null once it runs.
    idb_turn: ?usize = null,
    /// Things that IndexedDB did since a timer last let it go on.
    idb_steps: usize = 0,
    /// The timer that goes on when a turn was too long.
    idb_timer: ?u32 = null,

    pub fn init(
        allocator: std.mem.Allocator,
        js: *js_mod.Engine,
        cache_storage: *storage_mod.CacheStorage,
        idb: *storage_mod.IdbFactory,
        current_origin: *storage_mod.Origin,
        current_url: *[]u8,
        epoch_s: *i64,
        timers: *timers_mod.TimerQueue,
        devtools: *devtools_mod.DevToolsBridge,
        window: timers_mod.Owner,
    ) StorageBindingsHost {
        return .{
            .allocator = allocator,
            .js = js,
            .cache_storage = cache_storage,
            .idb = idb,
            .current_origin = current_origin,
            .current_url = current_url,
            .epoch_s = epoch_s,
            .timers = timers,
            .devtools = devtools,
            .window = window,
        };
    }

    pub fn clearRuntime(self: *StorageBindingsHost) void {
        self.upgrade = null;
        for (&self.open_txs) |*slot| {
            if (slot.in_use) {
                slot.tx.deinit();
                slot.* = .{};
            }
        }
        for (&self.pending_opens) |*slot| {
            if (slot.in_use) {
                self.allocator.free(slot.db_name);
                slot.* = .{};
            }
        }
        self.cache_proto = null;
        self.cache_resp_proto = null;
        self.cache_headers_proto = null;
        self.idb_db_proto = null;
        self.idb_tx_proto = null;
        self.idb_store_proto = null;
        self.idb_index_proto = null;
        self.idb_key_range_proto = null;
        self.idb_queue = null;
        self.idb_turn = null;
        self.idb_timer = null;
        self.idb_steps = 0;
    }

    pub fn deinit(self: *StorageBindingsHost) void {
        self.clearRuntime();
    }

    pub fn newTxId(self: *StorageBindingsHost) TxId {
        defer self.next_tx_id += 1;
        return self.next_tx_id;
    }

    pub fn allocOpenTx(self: *StorageBindingsHost, tx: storage_mod.IdbTransaction, tx_obj: *JsObject) !TxId {
        for (&self.open_txs) |*slot| {
            if (!slot.in_use) {
                const id = self.newTxId();
                slot.* = .{
                    .in_use = true,
                    .id = id,
                    .tx = tx,
                    .tx_obj = tx_obj,
                };
                return id;
            }
        }
        return error.TransactionLimitExceeded;
    }

    pub fn findOpenTx(self: *StorageBindingsHost, id: TxId) ?*OpenTxSlot {
        for (&self.open_txs) |*slot| {
            if (slot.in_use and slot.id == id) return slot;
        }
        return null;
    }

    /// The transaction of the upgrade with this number, while script can use it.
    pub fn upgradeWith(self: *const StorageBindingsHost, id: ?TxId) ?*storage_mod.IdbTransaction {
        const upgrade = self.upgrade orelse return null;
        return if (upgrade.id == id and upgrade.tx.state == .active) upgrade.tx else null;
    }

    /// The transaction with this number, if it is still open.
    pub fn transaction(self: *StorageBindingsHost, id: TxId) ?*storage_mod.IdbTransaction {
        if (self.upgradeWith(id)) |tx| return tx;
        return &(self.findOpenTx(id) orelse return null).tx;
    }

    pub fn releaseOpenTx(self: *StorageBindingsHost, id: TxId) void {
        for (&self.open_txs) |*slot| {
            if (slot.in_use and slot.id == id) {
                slot.tx.deinit();
                slot.* = .{};
                return;
            }
        }
    }
};

pub fn vmFromOpaque(p: *anyopaque) *Vm {
    return @ptrCast(@alignCast(p));
}

pub fn hostFromCtx(ctx: ?*anyopaque) *StorageBindingsHost {
    return @ptrCast(@alignCast(ctx.?));
}

pub fn addHostMethod(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    host: *StorageBindingsHost,
    comptime func: js_mod.NativeFnPtr,
) !void {
    const fn_obj = try vm.heap.newNativeFn(name, guard.guarded(StorageBindingsHost, func), host);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = fn_obj });
}

pub fn rejectWithDomError(vm: *Vm, p: *js_mod.value.JsPromise, name: []const u8, msg: []const u8) !Value {
    const err_obj = try vm.heap.newError(name, msg);
    try vm.settlePromise(p, false, .{ .err = err_obj });
    return .{ .promise = p };
}
