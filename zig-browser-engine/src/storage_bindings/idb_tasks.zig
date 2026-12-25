//! What IndexedDB does after the script that asked for it: opening databases, requests in the order
//! that their transactions run in, and the end of transactions.
//!
//! A browser does each of these in a task of its own. Here a microtask does them once no other is
//! left, so that a transaction stays usable while its page waits for promises that are settled.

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
    transaction: u32,
    store: *JsString,
    /// For the operations that an index has.
    index: ?*JsString,
    operation: Operation,
    object: *JsObject,
    next: ?*Request = null,
};

/// Requests in the order that script made them. In the JavaScript heap, as it holds script values.
const Queue = js_mod.Slot(struct { first: ?*Request = null, last: ?*Request = null }, "IndexedDB requests");

/// Throws when script can make no more requests with this transaction. 0 is that of an upgrade.
pub fn needActive(vm: *Vm, host: *StorageBindingsHost, transaction: u32) !void {
    if (transaction == 0) {
        if (host.active_upgrade_tx != null) return;
    } else if (host.findOpenTx(transaction)) |slot| {
        if (slot.state == .active) return;
    }
    return vm.throwJsError("TransactionInactiveError", "Transaction is not active");
}

/// The request object of an operation that is done when its transaction gets to it.
pub fn submit(vm: *Vm, host: *StorageBindingsHost, transaction: u32, store: *JsString, index: ?*JsString, operation: Operation) !Value {
    try needActive(vm, host, transaction);
    const object = try idb_request_mod.makeIdbRequestObj(vm);
    const request: Request = .{ .transaction = transaction, .store = store, .index = index, .operation = operation, .object = object };
    if (transaction == 0) {
        const failed = try run(vm, host, host.active_upgrade_tx.?, &request);
        try idb_request_mod.scheduleIdbRequestFire(vm, host, object, failed);
        return .{ .object = object };
    }

    const holder = host.idb_queue orelse (try Queue.create(vm, vm.object_proto, .{})).object;
    host.idb_queue = holder;
    const queue = Queue.of(.{ .object = holder }).?;
    const added = try vm.heap.alloc().create(Request);
    added.* = request;
    try wake(vm, host);
    if (queue.last) |last| last.next = added else queue.first = added;
    queue.last = added;
    host.findOpenTx(transaction).?.waiting += 1;
    return .{ .object = object };
}

/// Makes sure that `turn` comes. A failure of the engine can have dropped the last one.
pub fn wake(vm: *Vm, host: *StorageBindingsHost) !void {
    if (isAwake(vm, host)) return;
    const promise = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("", turn, host);
    // As a task of its own it does not count as nested in what script did before.
    const depth = vm.current_microtask_depth;
    vm.current_microtask_depth = 0;
    defer vm.current_microtask_depth = depth;
    const index = vm.microtasks.items.len;
    try vm.enqueueMicrotask(.{
        .reaction = .{ .kind = .then, .on_fulfilled = .{ .native_fn = runner }, .on_rejected = .undefined, .next_promise = promise },
        .fulfilled = true,
        .arg = .undefined,
    });
    host.idb_turn = index;
}

fn isAwake(vm: *const Vm, host: *const StorageBindingsHost) bool {
    const index = host.idb_turn orelse return false;
    if (index >= vm.microtasks.items.len) return false;
    const callback = vm.microtasks.items[index].reaction.on_fulfilled;
    return callback == .native_fn and callback.native_fn.func == &turn;
}

fn turn(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = host_mod.vmFromOpaque(vm_p);
    const host = host_mod.hostFromCtx(ctx);
    const index = host.idb_turn orelse return .undefined;
    host.idb_turn = null;
    takeTurn(vm, host, index) catch |err| {
        goOnAfter(vm, host, err);
        return err;
    };
    return .undefined;
}

fn takeTurn(vm: *Vm, host: *StorageBindingsHost, index: usize) !void {
    while (vm.microtasks.items.len == index + 1) {
        if (!try step(vm, host)) return;
        // Memory is collected between microtasks only.
        if (vm.heap.isDue()) break;
    }
    try wake(vm, host);
}

/// An exception in one handler does not keep the others from being called. A failure of the engine
/// drops all microtasks, so that a timer has to bring the next turn.
fn goOnAfter(vm: *Vm, host: *StorageBindingsHost, err: anyerror) void {
    if (err == error.JsException) return wake(vm, host) catch {};
    const callback = vm.heap.newNativeFn("", wakeLater, host) catch return;
    _ = host.timers.schedule(.{ .native_fn = callback }, 0) catch {};
}

fn wakeLater(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    try wake(host_mod.vmFromOpaque(vm_p), host_mod.hostFromCtx(ctx));
    return .undefined;
}

/// Does the next thing and calls its handler. False when there is nothing to do.
fn step(vm: *Vm, host: *StorageBindingsHost) !bool {
    return try idb_factory_mod.runNext(vm, host) or try endTransaction(vm, host) or try answerRequest(vm, host);
}

/// Ends the first transaction that has nothing left to do.
fn endTransaction(vm: *Vm, host: *StorageBindingsHost) !bool {
    var first: ?*host_mod.OpenTxSlot = null;
    for (&host.open_txs) |*slot| {
        if (!slot.in_use or slot.waiting > 0 or (first != null and first.?.id < slot.id)) continue;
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
    const queue = Queue.of(.{ .object = host.idb_queue orelse return false }).?;
    var previous: ?*Request = null;
    var at = queue.first;
    while (at) |request| : ({
        previous = request;
        at = request.next;
    }) {
        const slot = host.findOpenTx(request.transaction).?;
        if (slot.state != .aborted and !slot.tx.mayStart()) continue;

        if (previous) |before| before.next = request.next else queue.first = request.next;
        if (queue.last == request) queue.last = previous;
        slot.waiting -= 1;
        const failed = answer(vm, host, slot, request) catch |err| {
            // Without its answer the page must not find the rest of the transaction done.
            slot.state = .aborted;
            slot.tx.abort();
            return err;
        };
        if (failed) try fire(vm, request.object, "onerror", "error") else try fire(vm, request.object, "onsuccess", "success");
        return true;
    }
    return false;
}

fn answer(vm: *Vm, host: *StorageBindingsHost, slot: *host_mod.OpenTxSlot, request: *const Request) !bool {
    const ha = vm.heap.alloc();
    const failed = if (slot.state == .aborted) blk: {
        try request.object.set(ha, "error", try domError(vm, error.AbortError));
        break :blk true;
    } else try run(vm, host, &slot.tx, request);
    try request.object.set(ha, "readyState", .{ .string = try vm.heap.newString("done") });
    return failed;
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
        return true;
    };
    try request.object.set(ha, "result", result);
    return false;
}

fn perform(vm: *Vm, allocator: std.mem.Allocator, tx: *storage_mod.IdbTransaction, request: *const Request) !Value {
    const store = request.store.bytes;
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
