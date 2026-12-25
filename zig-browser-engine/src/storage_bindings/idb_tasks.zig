//! What IndexedDB does after the script that asked for it: opening databases, requests in the order
//! that their transactions run in, and the end of transactions.
//!
//! A browser does each of these in a task of its own. Here a microtask does them once no other is
//! left, so that a transaction stays usable while its page waits for promises that are settled. Work
//! that does not end goes on in timers, so that the host gets control back.

const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const failures = @import("../bridge/failures.zig");
const host_mod = @import("host.zig");
const idb_factory_mod = @import("idb_factory.zig");
const idb_key_range_mod = @import("idb_key_range.zig");
const idb_request_mod = @import("idb_request.zig");
const json_mod = @import("json.zig");

const Value = js_mod.Value;
const TxId = host_mod.TxId;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const IdbKeyRange = storage_mod.IdbKeyRange;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const fire = idb_request_mod.fire;

pub const Many = struct { range: ?IdbKeyRange, limit: ?usize };

/// The text of keys belongs to strings of script, which the queue keeps alive.
pub const Operation = union(enum) {
    /// `value` is JSON.
    put: struct { value: *JsString, key: ?storage_mod.IdbKey, is_add: bool },
    get: IdbKeyRange,
    get_all: Many,
    get_all_keys: Many,
    delete: IdbKeyRange,
    clear,
    count: ?IdbKeyRange,
};

const Request = struct {
    transaction: TxId,
    store: *JsString,
    /// For the operations that an index has.
    index: ?*JsString,
    operation: Operation,
    object: *JsObject,
    next: ?*Request = null,
};

/// Requests in the order that script made them. In the JavaScript heap, as it holds script values.
const Queue = js_mod.Slot(struct { first: ?*Request = null, last: ?*Request = null }, "IndexedDB requests");

/// Things done before the host gets control back, however little script they run.
const max_steps = 256;
/// The same where no timer can go on: during an upgrade, or when the page has all timers.
const max_steps_without_timer = 1 << 16;

/// What looking at a request that waits costs, in elements of the instruction budget.
const search_cost = 64;

/// Throws when script can make no more requests with this transaction.
fn needActive(vm: *Vm, host: *StorageBindingsHost, transaction: TxId) !*storage_mod.IdbTransaction {
    if (host.upgradeWith(transaction)) |tx| return tx;
    if (host.findOpenTx(transaction)) |slot| {
        if (slot.state == .active) return &slot.tx;
    }
    return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
}

pub fn needWritable(vm: *Vm, host: *StorageBindingsHost, transaction: TxId) !void {
    const tx = try needActive(vm, host, transaction);
    if (tx.mode == .readonly) return vm.throwJsError("ReadOnlyError", "The transaction only reads");
}

/// The structured clone of `val` as JSON. Script that runs meanwhile cannot use the transaction.
pub fn copyValue(vm: *Vm, host: *StorageBindingsHost, transaction: TxId, val: Value) !*JsString {
    const upgrade = host.upgrade;
    defer host.upgrade = upgrade;
    if (host.upgradeWith(transaction) != null) {
        host.upgrade = null;
    } else if (host.findOpenTx(transaction)) |slot| {
        slot.state = .inactive;
    }
    defer if (host.findOpenTx(transaction)) |slot| {
        if (slot.state == .inactive) slot.state = .active;
    };
    const copy = try js_mod.structured_clone.structuredCloneFn(vm, null, .undefined, &.{val});
    return vm.heap.newString(try json_mod.jsonStringifyValue(vm, copy));
}

/// The request object of an operation that is done when its transaction gets to it.
pub fn submit(vm: *Vm, host: *StorageBindingsHost, transaction: TxId, store: *JsString, index: ?*JsString, operation: Operation) !Value {
    const tx = try needActive(vm, host, transaction);
    switch (operation) {
        .put => |put| tx.checkRecord(store.bytes, put.value.bytes, put.key) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return vm.throwJsError(@errorName(err), "The object store cannot take this record");
        },
        .delete, .clear => try needWritable(vm, host, transaction),
        else => {},
    }
    const object = try idb_request_mod.makeIdbRequestObj(vm);
    const holder = host.idb_queue orelse (try Queue.create(vm, vm.object_proto, .{})).object;
    host.idb_queue = holder;
    const queue = Queue.of(.{ .object = holder }).?;
    const added = try vm.heap.alloc().create(Request);
    added.* = .{ .transaction = transaction, .store = store, .index = index, .operation = operation, .object = object };
    if (host.findOpenTx(transaction)) |slot| {
        try wake(vm, host);
        slot.waiting += 1;
    }
    if (queue.last) |last| last.next = added else queue.first = added;
    queue.last = added;
    return .{ .object = object };
}

/// Takes the first request out of the queue whose transaction `isNext`.
fn takeRequest(vm: *Vm, host: *StorageBindingsHost, comptime isNext: fn (*StorageBindingsHost, TxId) bool) ?*Request {
    const queue = Queue.of(.{ .object = host.idb_queue orelse return null }).?;
    var previous: ?*Request = null;
    var at = queue.first;
    while (at) |request| : ({
        previous = request;
        at = request.next;
    }) {
        vm.noteElements(search_cost);
        if (!isNext(host, request.transaction)) continue;
        if (previous) |before| before.next = request.next else queue.first = request.next;
        if (queue.last == request) queue.last = previous;
        return request;
    }
    return null;
}

fn isUpgrade(host: *StorageBindingsHost, transaction: TxId) bool {
    return if (host.upgrade) |upgrade| upgrade.id == transaction else false;
}

fn mayBeAnswered(host: *StorageBindingsHost, transaction: TxId) bool {
    const slot = host.findOpenTx(transaction) orelse return false;
    return slot.state == .aborted or slot.tx.mayStart();
}

/// Answers the requests of an upgrade after its handler, and those that their handlers make.
pub fn answerUpgradeRequests(vm: *Vm, host: *StorageBindingsHost, tx: *storage_mod.IdbTransaction) !void {
    var steps: usize = 0;
    while (takeRequest(vm, host, isUpgrade)) |request| : (steps += 1) {
        if (steps == max_steps_without_timer) return error.InstructionLimitExceeded;
        if (!try run(vm, host, tx, request)) {
            try fire(vm, request.object, "onsuccess", "success");
        } else if (!try idb_request_mod.fireError(vm, host, request.object, null)) return tx.abort();
    }
}

/// Ends what is left of the requests of an upgrade that was aborted, and tells script if `tell`.
pub fn refuseUpgradeRequests(vm: *Vm, host: *StorageBindingsHost, tell: bool) !void {
    var failure: ?anyerror = null;
    while (takeRequest(vm, host, isUpgrade)) |request| {
        if (tell and failure == null) refuse(vm, host, request, null) catch |err| {
            if (err != error.JsException) failure = err;
        };
    }
    return failure orelse {};
}

fn refuse(vm: *Vm, host: *StorageBindingsHost, request: *const Request, transaction: ?*JsObject) !void {
    try request.object.set(vm.heap.alloc(), "error", try domError(vm, error.AbortError));
    try finish(vm, request);
    _ = try idb_request_mod.fireError(vm, host, request.object, transaction);
}

/// Makes sure that `turn` comes. A failure of the engine can have dropped the last one.
pub fn wake(vm: *Vm, host: *StorageBindingsHost) !void {
    if (host.idb_turn == vm.microtask_drops) return;
    const promise = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("", turn, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{ .kind = .then, .on_fulfilled = .{ .native_fn = runner }, .on_rejected = .undefined, .next_promise = promise },
        .fulfilled = true,
        .arg = .undefined,
    });
    host.idb_turn = vm.microtask_drops;
}

fn turn(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = host_mod.vmFromOpaque(vm_p);
    const host = host_mod.hostFromCtx(ctx);
    host.idb_turn = null;
    takeTurn(vm, host) catch |err| {
        goOnAfter(vm, host, err);
        return err;
    };
    return .undefined;
}

fn takeTurn(vm: *Vm, host: *StorageBindingsHost) !void {
    while (vm.isLastMicrotask()) {
        if (host.idb_steps >= max_steps or isLong(vm)) {
            if (try goOnLater(vm, host)) return;
            // The instruction budget still ends this, but every event that script dispatches renews it.
            if (host.idb_steps >= max_steps_without_timer) {
                host.idb_steps = 0;
                return error.InstructionLimitExceeded;
            }
        }
        host.idb_steps += 1;
        if (!try step(vm, host)) return;
        // Memory is collected between microtasks only.
        if (vm.heap.isDue()) break;
    }
    try wake(vm, host);
}

/// Whether script used half of what it may do before the host gets control back.
fn isLong(vm: *const Vm) bool {
    return vm.instruction_count > vm.limits.max_instructions / 2;
}

/// Goes on in a task of its own. A millisecond lets the other timers of the page come up as well.
/// False when the page has all timers.
fn goOnLater(vm: *Vm, host: *StorageBindingsHost) !bool {
    if (host.idb_timer) |id| for (host.timers.entries.items) |timer| {
        if (timer.id == id and !timer.cancelled) return true;
    };
    const callback = try vm.heap.newNativeFn("", wakeFromTimer, host);
    host.idb_timer = host.timers.schedule(.{ .native_fn = callback }, 1) catch |err| switch (err) {
        error.TimerLimitExceeded => return false,
        else => return err,
    };
    return true;
}

fn wakeFromTimer(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const host = host_mod.hostFromCtx(ctx);
    host.idb_timer = null;
    host.idb_steps = 0;
    try wake(host_mod.vmFromOpaque(vm_p), host);
    return .undefined;
}

/// An exception in one handler does not keep the others from being called. A failure of the engine
/// drops all microtasks, so that only a timer can bring the next turn.
fn goOnAfter(vm: *Vm, host: *StorageBindingsHost, err: anyerror) void {
    if (err != error.JsException) {
        _ = goOnLater(vm, host) catch {};
    } else wake(vm, host) catch {};
}

/// Does the next thing and calls its handler. False when there is nothing to do.
fn step(vm: *Vm, host: *StorageBindingsHost) !bool {
    return try idb_factory_mod.runNext(vm, host) or try endTransaction(vm, host) or try answerRequest(vm, host);
}

/// Ends the first transaction that has nothing left to do.
fn endTransaction(vm: *Vm, host: *StorageBindingsHost) !bool {
    var first: ?*host_mod.OpenTxSlot = null;
    for (&host.open_txs) |*slot| {
        if (!slot.in_use or slot.state == .inactive or slot.waiting > 0 or (first != null and first.?.id < slot.id)) continue;
        if (slot.state == .aborted or slot.tx.mayStart()) first = slot;
    }
    const slot = first orelse return false;
    const object = slot.tx_obj.?;
    var refusal: ?anyerror = null;
    if (slot.state != .aborted) slot.tx.commit() catch |err| {
        refusal = err;
    };
    const aborted = slot.state == .aborted or refusal != null;
    host.releaseOpenTx(slot.id);
    if (refusal) |err| try object.set(vm.heap.alloc(), "error", try domError(vm, err));
    if (aborted) try fire(vm, object, "onabort", "abort") else try fire(vm, object, "oncomplete", "complete");
    return true;
}

/// Answers the first request whose transaction may run.
fn answerRequest(vm: *Vm, host: *StorageBindingsHost) !bool {
    const request = takeRequest(vm, host, mayBeAnswered) orelse return false;
    const slot = host.findOpenTx(request.transaction).?;
    slot.waiting -= 1;
    const transaction = slot.tx_obj.?;
    if (slot.state == .aborted) {
        try refuse(vm, host, request, transaction);
        return true;
    }
    // Without its answer the page must not find the rest of the transaction done.
    const failed = run(vm, host, &slot.tx, request) catch |err| {
        _ = abortTransaction(host, request.transaction);
        return err;
    };
    if (!failed) {
        try fire(vm, request.object, "onsuccess", "success");
        return true;
    }
    const prevented = idb_request_mod.fireError(vm, host, request.object, transaction) catch |err| {
        if (abortTransaction(host, request.transaction)) {
            try transaction.set(vm.heap.alloc(), "error", try domError(vm, error.AbortError));
        }
        return err;
    };
    if (!prevented and abortTransaction(host, request.transaction)) {
        try transaction.set(vm.heap.alloc(), "error", request.object.getOwn("error") orelse .null_val);
    }
    return true;
}

/// Whether it was still there to be aborted.
fn abortTransaction(host: *StorageBindingsHost, id: TxId) bool {
    const slot = host.findOpenTx(id) orelse return false;
    if (slot.state == .aborted) return false;
    slot.state = .aborted;
    slot.tx.abort();
    return true;
}

fn finish(vm: *Vm, request: *const Request) !void {
    try request.object.set(vm.heap.alloc(), "readyState", .{ .string = try vm.heap.newString("done") });
}

fn domError(vm: *Vm, err: anyerror) !Value {
    return .{ .err = try vm.heap.newError("DOMException", @errorName(err)) };
}

/// Puts the result or the error into the request object. Returns whether it is an error.
fn run(vm: *Vm, host: *StorageBindingsHost, tx: *storage_mod.IdbTransaction, request: *const Request) !bool {
    const ha = vm.heap.alloc();
    const result = perform(vm, host.allocator, tx, request) catch |err| {
        if (err == error.JsException or failures.isEngineFailure(err)) return err;
        try request.object.set(ha, "error", try domError(vm, err));
        try finish(vm, request);
        return true;
    };
    try request.object.set(ha, "result", result);
    try finish(vm, request);
    return false;
}

fn perform(vm: *Vm, allocator: std.mem.Allocator, tx: *storage_mod.IdbTransaction, request: *const Request) !Value {
    const store = request.store.bytes;
    // Every operation walks the records, and `put` also copies the indexes.
    const records_seen = tx.count(store, null) catch 0;
    vm.noteElements(if (request.operation == .put) records_seen *| 16 else records_seen);
    const index = if (request.index) |name| name.bytes else null;
    switch (request.operation) {
        .put => |put| {
            var key = try if (put.is_add) tx.add(allocator, store, put.value.bytes, put.key) else tx.put(allocator, store, put.value.bytes, put.key);
            defer key.deinit(allocator);
            return idb_key_range_mod.idbKeyToJsValue(vm, key);
        },
        .get => |range| {
            const found = try if (index) |name| tx.indexGet(allocator, store, name, range) else tx.get(allocator, store, range);
            const text = found orelse return .undefined;
            defer allocator.free(text);
            return json_mod.jsonParseValue(vm, text);
        },
        .get_all => |many| {
            const records = try if (index) |name| tx.indexGetAll(allocator, store, name, many.range, many.limit) else tx.getAll(allocator, store, many.range, many.limit);
            defer {
                for (records) |*record| record.deinit(allocator);
                allocator.free(records);
            }
            const out = try vm.heap.newArray();
            for (records) |record| try out.items.append(vm.heap.alloc(), try json_mod.jsonParseValue(vm, record.value));
            return .{ .array = out };
        },
        .get_all_keys => |many| {
            const keys = try tx.getAllKeys(allocator, store, many.range, many.limit);
            defer {
                for (keys) |*key| key.deinit(allocator);
                allocator.free(keys);
            }
            const out = try vm.heap.newArray();
            for (keys) |key| try out.items.append(vm.heap.alloc(), try idb_key_range_mod.idbKeyToJsValue(vm, key));
            return .{ .array = out };
        },
        .delete => |range| _ = try tx.deleteRange(store, range),
        .clear => try tx.clear(store),
        .count => |range| {
            const n = try if (index) |name| tx.indexCount(store, name, range) else tx.count(store, range);
            return .{ .number = @floatFromInt(n) };
        },
    }
    return .undefined;
}
