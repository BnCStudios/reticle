const std = @import("std");
const js_v2 = @import("js_v2");
const storage_v2 = @import("storage_v2");
const guard = @import("guard.zig");
const timers_mod = @import("timers.zig");
const devtools_mod = @import("devtools.zig");
const security_mod = @import("security.zig");

const Value = js_v2.Value;
const Vm = js_v2.vm.Vm;
const JsObject = js_v2.value.JsObject;

pub const max_open_idb_txs: usize = 32;
pub const max_pending_idb_opens: usize = 32;

const OpenTxSlot = struct {
    in_use: bool = false,
    id: u32 = 0,
    tx: storage_v2.IdbTransaction = undefined,
    tx_obj: ?*JsObject = null,
};

const PendingOpenSlot = struct {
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
    fn abandon(self: *const PendingOpenSlot, ha: std.mem.Allocator) void {
        // `makeIdbRequestObj` created these, so nothing is allocated.
        self.req_obj.set(ha, "result", .undefined) catch {};
        self.req_obj.set(ha, "error", self.aborted) catch {};
        self.req_obj.set(ha, "readyState", self.done) catch {};
    }
};

pub const StorageBindingsHost = struct {
    allocator: std.mem.Allocator,
    js: *js_v2.Engine,
    cache_storage: *storage_v2.CacheStorage,
    idb: *storage_v2.IdbFactory,
    current_origin: *storage_v2.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    timers: *timers_mod.TimerQueue,
    devtools: *devtools_mod.DevToolsBridge,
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
    active_upgrade_tx: ?*storage_v2.IdbTransaction = null,
    open_txs: [max_open_idb_txs]OpenTxSlot = @splat(.{}),
    next_tx_id: u32 = 1,
    pending_opens: [max_pending_idb_opens]PendingOpenSlot = @splat(.{}),
    next_open_id: u32 = 1,

    pub fn init(
        allocator: std.mem.Allocator,
        js: *js_v2.Engine,
        cache_storage: *storage_v2.CacheStorage,
        idb: *storage_v2.IdbFactory,
        current_origin: *storage_v2.Origin,
        current_url: *[]u8,
        epoch_s: *i64,
        timers: *timers_mod.TimerQueue,
        devtools: *devtools_mod.DevToolsBridge,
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
        };
    }

    pub fn clearRuntime(self: *StorageBindingsHost) void {
        self.active_upgrade_tx = null;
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
    }

    pub fn deinit(self: *StorageBindingsHost) void {
        self.clearRuntime();
    }

    fn allocOpenTx(self: *StorageBindingsHost, tx: storage_v2.IdbTransaction, tx_obj: *JsObject) !u32 {
        for (&self.open_txs) |*slot| {
            if (!slot.in_use) {
                const id = self.next_tx_id;
                self.next_tx_id +%= 1;
                if (self.next_tx_id == 0) self.next_tx_id = 1;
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

    fn findOpenTx(self: *StorageBindingsHost, id: u32) ?*OpenTxSlot {
        for (&self.open_txs) |*slot| {
            if (slot.in_use and slot.id == id) return slot;
        }
        return null;
    }

    fn releaseOpenTx(self: *StorageBindingsHost, id: u32) void {
        for (&self.open_txs) |*slot| {
            if (slot.in_use and slot.id == id) {
                slot.tx.deinit();
                slot.* = .{};
                return;
            }
        }
    }
};

fn vmFromOpaque(p: *anyopaque) *Vm {
    return @ptrCast(@alignCast(p));
}

fn hostFromCtx(ctx: ?*anyopaque) *StorageBindingsHost {
    return @ptrCast(@alignCast(ctx.?));
}

fn addHostMethod(
    vm: *Vm,
    obj: *JsObject,
    name: []const u8,
    host: *StorageBindingsHost,
    comptime func: js_v2.NativeFnPtr,
) !void {
    const fn_obj = try vm.heap.newNativeFn(name, guard.guarded(StorageBindingsHost, func), host);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = fn_obj });
}

fn enqueueSimpleMicrotask(vm: *Vm, callback: Value) !void {
    const p = try vm.heap.newPromise();
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = callback,
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .undefined,
    });
}

fn jsonStringifyValue(vm: *Vm, val: Value) ![]const u8 {
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("stringify")) |str_fn| {
                const res = try vm.callValue(str_fn, json_val, &.{val});
                if (res == .string) return res.string.bytes;
                if (res == .undefined) return "null";
                return (try vm.valueToString(res)).bytes;
            }
        }
    }
    return (try vm.valueToString(val)).bytes;
}

fn jsonParseValue(vm: *Vm, raw_json: []const u8) !Value {
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("parse")) |parse_fn| {
                const js_str = try vm.heap.newString(raw_json);
                return try vm.callValue(parse_fn, json_val, &.{.{ .string = js_str }});
            }
        }
    }
    return .{ .string = try vm.heap.newString(raw_json) };
}

pub fn installApis(host: *StorageBindingsHost, win_obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();

    // 1. CacheStorage (`caches`)
    const cache_headers_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, cache_headers_proto, "get", host, jsCacheHeadersGet);
    try addHostMethod(vm, cache_headers_proto, "has", host, jsCacheHeadersHas);
    host.cache_headers_proto = cache_headers_proto;

    const cache_resp_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, cache_resp_proto, "text", host, jsCacheRespText);
    try addHostMethod(vm, cache_resp_proto, "json", host, jsCacheRespJson);
    try addHostMethod(vm, cache_resp_proto, "clone", host, jsCacheRespClone);
    host.cache_resp_proto = cache_resp_proto;

    const cache_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, cache_proto, "put", host, jsCachePut);
    try addHostMethod(vm, cache_proto, "match", host, jsCacheMatch);
    try addHostMethod(vm, cache_proto, "matchAll", host, jsCacheMatchAll);
    try addHostMethod(vm, cache_proto, "delete", host, jsCacheDelete);
    try addHostMethod(vm, cache_proto, "keys", host, jsCacheKeys);
    host.cache_proto = cache_proto;

    const caches_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, caches_obj, "open", host, jsCachesOpen);
    try addHostMethod(vm, caches_obj, "has", host, jsCachesHas);
    try addHostMethod(vm, caches_obj, "delete", host, jsCachesDelete);
    try addHostMethod(vm, caches_obj, "keys", host, jsCachesKeys);
    try addHostMethod(vm, caches_obj, "match", host, jsCachesMatch);
    try vm.setGlobal("caches", .{ .object = caches_obj });
    try win_obj.set(ha, "caches", .{ .object = caches_obj });

    // 2. IndexedDB-lite (`indexedDB` and `IDBKeyRange`)
    const kr_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, kr_proto, "includes", host, jsIdbKeyRangeIncludes);
    host.idb_key_range_proto = kr_proto;

    const kr_ctor = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, kr_ctor, "only", host, jsIdbKeyRangeOnly);
    try addHostMethod(vm, kr_ctor, "lowerBound", host, jsIdbKeyRangeLowerBound);
    try addHostMethod(vm, kr_ctor, "upperBound", host, jsIdbKeyRangeUpperBound);
    try addHostMethod(vm, kr_ctor, "bound", host, jsIdbKeyRangeBound);
    try vm.setGlobal("IDBKeyRange", .{ .object = kr_ctor });
    try win_obj.set(ha, "IDBKeyRange", .{ .object = kr_ctor });

    const idb_index_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_index_proto, "get", host, jsIdbIndexGet);
    try addHostMethod(vm, idb_index_proto, "getAll", host, jsIdbIndexGetAll);
    try addHostMethod(vm, idb_index_proto, "count", host, jsIdbIndexCount);
    host.idb_index_proto = idb_index_proto;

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

    const idb_tx_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_tx_proto, "objectStore", host, jsIdbTxObjectStore);
    try addHostMethod(vm, idb_tx_proto, "commit", host, jsIdbTxCommit);
    try addHostMethod(vm, idb_tx_proto, "abort", host, jsIdbTxAbort);
    host.idb_tx_proto = idb_tx_proto;

    const idb_db_proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_db_proto, "createObjectStore", host, jsIdbDbCreateObjectStore);
    try addHostMethod(vm, idb_db_proto, "deleteObjectStore", host, jsIdbDbDeleteObjectStore);
    try addHostMethod(vm, idb_db_proto, "transaction", host, jsIdbDbTransaction);
    try addHostMethod(vm, idb_db_proto, "close", host, jsIdbDbClose);
    host.idb_db_proto = idb_db_proto;

    const idb_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, idb_obj, "open", host, jsIdbOpen);
    try addHostMethod(vm, idb_obj, "deleteDatabase", host, jsIdbDeleteDatabase);
    try addHostMethod(vm, idb_obj, "databases", host, jsIdbDatabases);
    try vm.setGlobal("indexedDB", .{ .object = idb_obj });
    try win_obj.set(ha, "indexedDB", .{ .object = idb_obj });
}

// ===========================================================================
// CacheStorage (`caches`) JS Bindings
// ===========================================================================

const OwnedCacheRequest = struct {
    url: []u8,
    method: []const u8,

    fn asRequest(self: *const OwnedCacheRequest) storage_v2.CacheRequest {
        return .{ .url = self.url, .method = self.method };
    }

    fn deinit(self: *const OwnedCacheRequest, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
    }
};

fn extractCacheRequest(vm: *Vm, host: *StorageBindingsHost, val: Value) !OwnedCacheRequest {
    var raw_url: []const u8 = "";
    var method_s: []const u8 = "GET";
    if (val == .object) {
        raw_url = if (val.object.get("url")) |uv| (try vm.valueToString(uv)).bytes else "";
        method_s = if (val.object.get("method")) |mv|
            if (mv != .undefined and mv != .null_val) (try vm.valueToString(mv)).bytes else "GET"
        else
            "GET";
    } else {
        raw_url = (try vm.valueToString(val)).bytes;
    }
    const resolved = try security_mod.resolveUrlAlloc(host.allocator, host.current_url.*, raw_url);
    return .{ .url = resolved, .method = method_s };
}

fn extractCacheQueryOptions(val_opt: ?Value) storage_v2.CacheQueryOptions {
    var opts: storage_v2.CacheQueryOptions = .{};
    const val = val_opt orelse return opts;
    if (val != .object) return opts;
    if (val.object.get("ignoreSearch")) |v| opts.ignore_search = v.isTruthy();
    if (val.object.get("ignoreMethod")) |v| opts.ignore_method = v.isTruthy();
    if (val.object.get("ignoreVary")) |v| opts.ignore_vary = v.isTruthy();
    return opts;
}

fn makeMatchedResponseJs(
    vm: *Vm,
    host: *StorageBindingsHost,
    matched: *const storage_v2.MatchedResponse,
) !Value {
    const ha = vm.heap.alloc();
    const resp = try vm.heap.newObject(host.cache_resp_proto orelse vm.object_proto);
    try resp.set(ha, "status", .{ .number = @floatFromInt(matched.status) });
    try resp.set(ha, "statusText", .{ .string = try vm.heap.newString(matched.status_text) });
    try resp.set(ha, "ok", .{ .bool_val = matched.status >= 200 and matched.status <= 299 });
    try resp.set(ha, "url", .{ .string = try vm.heap.newString(matched.url) });
    try resp.set(ha, "__zbe_body", .{ .string = try vm.heap.newString(matched.body) });

    const hdr_obj = try vm.heap.newObject(host.cache_headers_proto orelse vm.object_proto);
    const hdr_map = try vm.heap.newObject(vm.object_proto);
    for (matched.headers) |h| {
        const lower = try host.allocator.alloc(u8, h.name.len);
        defer host.allocator.free(lower);
        for (h.name, 0..) |c, i| lower[i] = std.ascii.toLower(c);
        try hdr_map.set(ha, lower, .{ .string = try vm.heap.newString(h.value) });
    }
    try hdr_obj.set(ha, "__zbe_hdrs", .{ .object = hdr_map });
    try resp.set(ha, "headers", .{ .object = hdr_obj });
    return .{ .object = resp };
}

fn jsCacheHeadersGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return .null_val;
    const raw = (try vm.valueToString(args[0])).bytes;
    const lower = try host.allocator.alloc(u8, raw.len);
    defer host.allocator.free(lower);
    for (raw, 0..) |c, i| lower[i] = std.ascii.toLower(c);
    if (this_val.object.getOwn("__zbe_hdrs")) |hm| {
        if (hm == .object) {
            if (hm.object.getOwn(lower)) |v| return v;
        }
    }
    return .null_val;
}

fn jsCacheHeadersHas(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const res = try jsCacheHeadersGet(vm_p, ctx, this_val, args);
    return .{ .bool_val = res != .null_val and res != .undefined };
}

fn jsCacheRespText(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const p = try vm.heap.newPromise();
    const body_val: Value = if (this_val == .object)
        this_val.object.getOwn("__zbe_body") orelse .{ .string = try vm.heap.newString("") }
    else
        .{ .string = try vm.heap.newString("") };
    try vm.resolvePromise(p, body_val);
    return .{ .promise = p };
}

fn jsCacheRespJson(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const p = try vm.heap.newPromise();
    const body_bytes = if (this_val == .object)
        if (this_val.object.getOwn("__zbe_body")) |bv| (try vm.valueToString(bv)).bytes else ""
    else
        "";
    const parsed = jsonParseValue(vm, body_bytes) catch |err| {
        if (err != error.JsException) return err;
        const err_obj = try vm.heap.newError("SyntaxError", "Invalid JSON in cached response");
        try vm.settlePromise(p, false, .{ .err = err_obj });
        return .{ .promise = p };
    };
    try vm.resolvePromise(p, parsed);
    return .{ .promise = p };
}

fn jsCacheRespClone(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const ha = vm.heap.alloc();
    const clone = try vm.heap.newObject(host.cache_resp_proto orelse vm.object_proto);
    if (this_val.object.getOwn("status")) |v| try clone.set(ha, "status", v);
    if (this_val.object.getOwn("statusText")) |v| try clone.set(ha, "statusText", v);
    if (this_val.object.getOwn("ok")) |v| try clone.set(ha, "ok", v);
    if (this_val.object.getOwn("url")) |v| try clone.set(ha, "url", v);
    if (this_val.object.getOwn("__zbe_body")) |v| try clone.set(ha, "__zbe_body", v);
    if (this_val.object.getOwn("headers")) |v| try clone.set(ha, "headers", v);
    return .{ .object = clone };
}

fn rejectWithDomError(vm: *Vm, p: *js_v2.value.JsPromise, name: []const u8, msg: []const u8) !Value {
    const err_obj = try vm.heap.newError(name, msg);
    try vm.settlePromise(p, false, .{ .err = err_obj });
    return .{ .promise = p };
}

fn jsCachesOpen(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const name_s = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";

    _ = host.cache_storage.open(host.current_origin, name_s) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };

    const ha = vm.heap.alloc();
    const cache_obj = try vm.heap.newObject(host.cache_proto orelse vm.object_proto);
    try cache_obj.set(ha, "__zbe_cache_name", .{ .string = try vm.heap.newString(name_s) });
    try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .storage, "caches.open", name_s);
    try vm.resolvePromise(p, .{ .object = cache_obj });
    return .{ .promise = p };
}

fn jsCachesHas(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const name_s = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";
    const found = host.cache_storage.has(host.current_origin, name_s) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    try vm.resolvePromise(p, .{ .bool_val = found });
    return .{ .promise = p };
}

fn jsCachesDelete(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const name_s = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";
    const deleted = host.cache_storage.deleteCache(host.current_origin, name_s) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    try vm.resolvePromise(p, .{ .bool_val = deleted });
    return .{ .promise = p };
}

fn jsCachesKeys(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const names = host.cache_storage.keys(host.allocator, host.current_origin) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    defer {
        for (names) |n| host.allocator.free(n);
        host.allocator.free(names);
    }

    const arr = try vm.heap.newArray();
    const ha = vm.heap.alloc();
    for (names) |n| {
        try arr.items.append(ha, .{ .string = try vm.heap.newString(n) });
    }
    try vm.resolvePromise(p, .{ .array = arr });
    return .{ .promise = p };
}

fn jsCachesMatch(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    if (args.len == 0) {
        try vm.resolvePromise(p, .undefined);
        return .{ .promise = p };
    }
    const owned_req = try extractCacheRequest(vm, host, args[0]);
    defer owned_req.deinit(host.allocator);
    const req = owned_req.asRequest();
    const opts = extractCacheQueryOptions(if (args.len > 1) args[1] else null);
    var matched_opt = host.cache_storage.match(host.allocator, host.current_origin, req, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    if (matched_opt) |*matched| {
        defer matched.deinit(host.allocator);
        const resp_val = try makeMatchedResponseJs(vm, host, matched);
        try vm.resolvePromise(p, resp_val);
    } else {
        try vm.resolvePromise(p, .undefined);
    }
    return .{ .promise = p };
}

fn extractCacheName(this_val: Value) ?[]const u8 {
    if (this_val != .object) return null;
    if (this_val.object.getOwn("__zbe_cache_name")) |v| {
        if (v == .string) return v.string.bytes;
    }
    return null;
}

fn jsCachePut(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const cache_name = extractCacheName(this_val) orelse {
        return rejectWithDomError(vm, p, "TypeError", "Invalid Cache receiver");
    };
    if (args.len < 2) {
        return rejectWithDomError(vm, p, "TypeError", "Cache.put requires request and response");
    }

    const owned_req = try extractCacheRequest(vm, host, args[0]);
    defer owned_req.deinit(host.allocator);
    const req = owned_req.asRequest();
    var status: u16 = 200;
    var status_text: []const u8 = "OK";
    var body_bytes: []const u8 = "";
    var headers_list: std.ArrayList(storage_v2.CacheHeader) = .empty;
    defer headers_list.deinit(host.allocator);

    if (args[1] == .object) {
        const ro = args[1].object;
        if (ro.get("status")) |sv| {
            const sf = sv.toNumber();
            if (std.math.isFinite(sf) and sf >= 100 and sf <= 599) {
                status = @intFromFloat(sf);
            }
        }
        if (ro.get("statusText")) |stv| {
            if (stv == .string) status_text = stv.string.bytes;
        }
        if (ro.getOwn("__zbe_body")) |bv| {
            if (bv == .string) body_bytes = bv.string.bytes;
        } else if (ro.getOwn("__zbe_resp_body")) |bv| {
            if (bv == .string) body_bytes = bv.string.bytes;
        } else if (ro.getOwn("_body")) |bv| {
            if (bv == .string) body_bytes = bv.string.bytes;
        } else if (ro.get("body")) |bv| {
            if (bv == .string) body_bytes = bv.string.bytes;
        }
        if (ro.get("headers")) |hv| {
            if (hv == .object) {
                if (hv.object.getOwn("__zbe_hdrs")) |hm| {
                    if (hm == .object) {
                        // Converting a value can call script that changes the properties.
                        var i: usize = 0;
                        while (i < hm.object.props.items.len) : (i += 1) {
                            const entry = hm.object.props.items[i];
                            const val_s = (try vm.valueToString(entry.val)).bytes;
                            try headers_list.append(host.allocator, .{
                                .name = entry.key,
                                .value = val_s,
                            });
                        }
                    }
                } else if (hv.object.getOwn("__zbe_headers_map")) |hm| {
                    if (hm == .object) {
                        // Converting a value can call script that changes the properties.
                        var i: usize = 0;
                        while (i < hm.object.props.items.len) : (i += 1) {
                            const entry = hm.object.props.items[i];
                            const val_s = (try vm.valueToString(entry.val)).bytes;
                            try headers_list.append(host.allocator, .{
                                .name = entry.key,
                                .value = val_s,
                            });
                        }
                    }
                } else {
                    for (hv.object.props.items) |entry| {
                        if (std.mem.startsWith(u8, entry.key, "__zbe")) continue;
                        if (entry.val == .string) {
                            try headers_list.append(host.allocator, .{
                                .name = entry.key,
                                .value = entry.val.string.bytes,
                            });
                        }
                    }
                }
            }
        }
    } else {
        body_bytes = (try vm.valueToString(args[1])).bytes;
    }

    host.cache_storage.put(host.current_origin, cache_name, req, .{
        .status = status,
        .status_text = status_text,
        .headers = headers_list.items,
        .body = body_bytes,
    }) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };

    try host.devtools.trace.record(host.epoch_s.*, host.timers.now_ms, .storage, "cache.put", req.url);
    try vm.resolvePromise(p, .undefined);
    return .{ .promise = p };
}

fn jsCacheMatch(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const cache_name = extractCacheName(this_val) orelse {
        return rejectWithDomError(vm, p, "TypeError", "Invalid Cache receiver");
    };
    if (args.len == 0) {
        try vm.resolvePromise(p, .undefined);
        return .{ .promise = p };
    }
    const owned_req = try extractCacheRequest(vm, host, args[0]);
    defer owned_req.deinit(host.allocator);
    const req = owned_req.asRequest();
    const opts = extractCacheQueryOptions(if (args.len > 1) args[1] else null);
    var matched_opt = host.cache_storage.matchInCache(host.allocator, host.current_origin, cache_name, req, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    if (matched_opt) |*matched| {
        defer matched.deinit(host.allocator);
        const resp_val = try makeMatchedResponseJs(vm, host, matched);
        try vm.resolvePromise(p, resp_val);
    } else {
        try vm.resolvePromise(p, .undefined);
    }
    return .{ .promise = p };
}

fn jsCacheMatchAll(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const cache_name = extractCacheName(this_val) orelse {
        return rejectWithDomError(vm, p, "TypeError", "Invalid Cache receiver");
    };
    var owned_req: ?OwnedCacheRequest = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
        try extractCacheRequest(vm, host, args[0])
    else
        null;
    defer if (owned_req) |*r| r.deinit(host.allocator);
    const req: ?storage_v2.CacheRequest = if (owned_req) |*r| r.asRequest() else null;
    const opts = extractCacheQueryOptions(if (args.len > 1) args[1] else null);
    const list = host.cache_storage.matchAllInCache(host.allocator, host.current_origin, cache_name, req, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    defer {
        for (list) |*m| m.deinit(host.allocator);
        host.allocator.free(list);
    }
    const arr = try vm.heap.newArray();
    const ha = vm.heap.alloc();
    for (list) |*m| {
        const rv = try makeMatchedResponseJs(vm, host, m);
        try arr.items.append(ha, rv);
    }
    try vm.resolvePromise(p, .{ .array = arr });
    return .{ .promise = p };
}

fn jsCacheDelete(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const cache_name = extractCacheName(this_val) orelse {
        return rejectWithDomError(vm, p, "TypeError", "Invalid Cache receiver");
    };
    if (args.len == 0) {
        try vm.resolvePromise(p, .{ .bool_val = false });
        return .{ .promise = p };
    }
    const owned_req = try extractCacheRequest(vm, host, args[0]);
    defer owned_req.deinit(host.allocator);
    const req = owned_req.asRequest();
    const opts = extractCacheQueryOptions(if (args.len > 1) args[1] else null);
    const deleted = host.cache_storage.deleteEntry(host.current_origin, cache_name, req, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    try vm.resolvePromise(p, .{ .bool_val = deleted });
    return .{ .promise = p };
}

fn jsCacheKeys(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const p = try vm.heap.newPromise();
    const cache_name = extractCacheName(this_val) orelse {
        return rejectWithDomError(vm, p, "TypeError", "Invalid Cache receiver");
    };
    var owned_req: ?OwnedCacheRequest = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
        try extractCacheRequest(vm, host, args[0])
    else
        null;
    defer if (owned_req) |*r| r.deinit(host.allocator);
    const req: ?storage_v2.CacheRequest = if (owned_req) |*r| r.asRequest() else null;
    const opts = extractCacheQueryOptions(if (args.len > 1) args[1] else null);
    const urls = host.cache_storage.cacheKeys(host.allocator, host.current_origin, cache_name, req, opts) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return rejectWithDomError(vm, p, "DOMException", @errorName(err));
    };
    defer {
        for (urls) |u| host.allocator.free(u);
        host.allocator.free(urls);
    }
    const arr = try vm.heap.newArray();
    const ha = vm.heap.alloc();
    for (urls) |u| {
        const req_obj = try vm.heap.newObject(vm.object_proto);
        try req_obj.set(ha, "url", .{ .string = try vm.heap.newString(u) });
        try req_obj.set(ha, "method", .{ .string = try vm.heap.newString("GET") });
        try arr.items.append(ha, .{ .object = req_obj });
    }
    try vm.resolvePromise(p, .{ .array = arr });
    return .{ .promise = p };
}

// ===========================================================================
// IndexedDB-lite (`indexedDB` / `IDBKeyRange`) JS Bindings
// ===========================================================================

fn jsValueToIdbKey(val: Value) ?storage_v2.IdbKey {
    return switch (val) {
        .number => |n| if (std.math.isFinite(n)) .{ .number = n } else null,
        .string => |s| .{ .string = s.bytes },
        else => null,
    };
}

fn idbKeyToJsValue(vm: *Vm, key: storage_v2.IdbKey) !Value {
    return switch (key) {
        .number => |n| .{ .number = n },
        .string => |s| .{ .string = try vm.heap.newString(s) },
        .binary => |b| .{ .string = try vm.heap.newString(b) },
        .array => |items| blk: {
            const arr = try vm.heap.newArray();
            const ha = vm.heap.alloc();
            for (items) |it| {
                try arr.items.append(ha, try idbKeyToJsValue(vm, it));
            }
            break :blk .{ .array = arr };
        },
    };
}

fn extractIdbKeyRange(val: Value) ?storage_v2.IdbKeyRange {
    if (val == .object) {
        if (val.object.getOwn("__zbe_idb_kr")) |tag| {
            if (tag == .bool_val and tag.bool_val) {
                const lower = if (val.object.getOwn("lower")) |lv| jsValueToIdbKey(lv) else null;
                const upper = if (val.object.getOwn("upper")) |uv| jsValueToIdbKey(uv) else null;
                const lower_open = if (val.object.getOwn("lowerOpen")) |v| v.isTruthy() else false;
                const upper_open = if (val.object.getOwn("upperOpen")) |v| v.isTruthy() else false;
                return .{
                    .lower = lower,
                    .upper = upper,
                    .lower_open = lower_open,
                    .upper_open = upper_open,
                };
            }
        }
    }
    if (jsValueToIdbKey(val)) |k| {
        return storage_v2.IdbKeyRange.only(k) catch null;
    }
    return null;
}

fn makeJsKeyRange(
    vm: *Vm,
    host: *StorageBindingsHost,
    lower: Value,
    upper: Value,
    lower_open: bool,
    upper_open: bool,
) !Value {
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.idb_key_range_proto orelse vm.object_proto);
    try obj.set(ha, "__zbe_idb_kr", .{ .bool_val = true });
    try obj.set(ha, "lower", lower);
    try obj.set(ha, "upper", upper);
    try obj.set(ha, "lowerOpen", .{ .bool_val = lower_open });
    try obj.set(ha, "upperOpen", .{ .bool_val = upper_open });
    return .{ .object = obj };
}

fn jsIdbKeyRangeOnly(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.only key");
    }
    return makeJsKeyRange(vm, host, args[0], args[0], false, false);
}

fn jsIdbKeyRangeLowerBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.lowerBound key");
    }
    const open = if (args.len > 1) args[1].isTruthy() else false;
    return makeJsKeyRange(vm, host, args[0], .undefined, open, true);
}

fn jsIdbKeyRangeUpperBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0 or jsValueToIdbKey(args[0]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.upperBound key");
    }
    const open = if (args.len > 1) args[1].isTruthy() else false;
    return makeJsKeyRange(vm, host, .undefined, args[0], true, open);
}

fn jsIdbKeyRangeBound(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len < 2 or jsValueToIdbKey(args[0]) == null or jsValueToIdbKey(args[1]) == null) {
        return vm.throwJsError("DataError", "Invalid IDBKeyRange.bound keys");
    }
    const lo = if (args.len > 2) args[2].isTruthy() else false;
    const uo = if (args.len > 3) args[3].isTruthy() else false;
    return makeJsKeyRange(vm, host, args[0], args[1], lo, uo);
}

fn jsIdbKeyRangeIncludes(_: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    const range = extractIdbKeyRange(this_val) orelse return .{ .bool_val = false };
    const key = jsValueToIdbKey(args[0]) orelse return .{ .bool_val = false };
    return .{ .bool_val = range.includes(key) };
}

fn makeIdbRequestObj(vm: *Vm) !*JsObject {
    const ha = vm.heap.alloc();
    const req = try vm.heap.newObject(vm.object_proto);
    try req.set(ha, "readyState", .{ .string = try vm.heap.newString("pending") });
    try req.set(ha, "result", .undefined);
    try req.set(ha, "error", .null_val);
    try req.set(ha, "onsuccess", .null_val);
    try req.set(ha, "onerror", .null_val);
    return req;
}

fn scheduleIdbRequestFire(vm: *Vm, host: *StorageBindingsHost, req: *JsObject, is_error: bool) !void {
    const ha = vm.heap.alloc();
    // Set readyState done and schedule microtask to invoke onsuccess/onerror.
    try req.set(ha, "readyState", .{ .string = try vm.heap.newString("done") });
    const p = try vm.heap.newPromise();
    const runner = try vm.heap.newNativeFn("__zbe_idb_req_cb", if (is_error) jsIdbRunReqError else jsIdbRunReqSuccess, host);
    try vm.enqueueMicrotask(.{
        .reaction = .{
            .kind = .then,
            .on_fulfilled = .{ .native_fn = runner },
            .on_rejected = .undefined,
            .next_promise = p,
        },
        .fulfilled = true,
        .arg = .{ .object = req },
    });
}

fn jsIdbRunReqSuccess(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0 or args[0] != .object) return .undefined;
    const req = args[0].object;
    if (req.getOwn("onsuccess")) |cb| {
        if (cb == .function or cb == .native_fn) {
            const ha = vm.heap.alloc();
            const evt = try vm.heap.newObject(vm.object_proto);
            try evt.set(ha, "type", .{ .string = try vm.heap.newString("success") });
            try evt.set(ha, "target", .{ .object = req });
            _ = try vm.callValue(cb, .{ .object = req }, &.{.{ .object = evt }});
        }
    }
    return .undefined;
}

fn jsIdbRunReqError(vm_p: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0 or args[0] != .object) return .undefined;
    const req = args[0].object;
    if (req.getOwn("onerror")) |cb| {
        if (cb == .function or cb == .native_fn) {
            const ha = vm.heap.alloc();
            const evt = try vm.heap.newObject(vm.object_proto);
            try evt.set(ha, "type", .{ .string = try vm.heap.newString("error") });
            try evt.set(ha, "target", .{ .object = req });
            _ = try vm.callValue(cb, .{ .object = req }, &.{.{ .object = evt }});
        }
    }
    return .undefined;
}

fn makeIdbDatabaseObj(vm: *Vm, host: *StorageBindingsHost, db_name: []const u8, version: u64, is_upgrade: bool) !*JsObject {
    const ha = vm.heap.alloc();
    const db = try vm.heap.newObject(host.idb_db_proto orelse vm.object_proto);
    try db.set(ha, "name", .{ .string = try vm.heap.newString(db_name) });
    try db.set(ha, "version", .{ .number = @floatFromInt(version) });
    try db.set(ha, "__zbe_idb_upgrade", .{ .bool_val = is_upgrade });
    try db.set(ha, "__zbe_idb_closed", .{ .bool_val = false });
    return db;
}

const UpgradeBridgeCtx = struct {
    vm: *Vm,
    host: *StorageBindingsHost,
    req_obj: *JsObject,
    db_name: []const u8,
    /// Why the engine could not run the callback. `IdbError` has no room for it.
    failure: ?anyerror = null,
};

fn idbUpgradeCallback(ctx: *UpgradeBridgeCtx, tx: *storage_v2.IdbTransaction, old_ver: u64, new_ver: u64) storage_v2.indexeddb.IdbError!void {
    runUpgradeCallback(ctx, tx, old_ver, new_ver) catch |err| {
        if (err != error.JsException) ctx.failure = err;
        tx.abort();
        return error.AbortError;
    };
}

fn runUpgradeCallback(ctx: *UpgradeBridgeCtx, tx: *storage_v2.IdbTransaction, old_ver: u64, new_ver: u64) !void {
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

fn jsIdbDbCreateObjectStore(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    _ = this_val;
    const tx = host.active_upgrade_tx orelse {
        return vm.throwJsError("InvalidStateError", "createObjectStore is only allowed during onupgradeneeded");
    };
    if (args.len == 0) return vm.throwJsError("TypeError", "createObjectStore requires store name");
    const store_name = (try vm.valueToString(args[0])).bytes;
    var opts: storage_v2.ObjectStoreOptions = .{};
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

    var mode: storage_v2.TransactionMode = .readonly;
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

fn jsIdbAutoCommitTx(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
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

fn resolveStoreTx(host: *StorageBindingsHost, this_val: Value) ?struct { tx: *storage_v2.IdbTransaction, store_name: []const u8 } {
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
    const explicit_key: ?storage_v2.IdbKey = if (args.len > 1 and args[1] != .undefined and args[1] != .null_val)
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
    const range_opt: ?storage_v2.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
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
    const range_opt: ?storage_v2.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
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
    const range_opt: ?storage_v2.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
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
    var opts: storage_v2.IndexOptions = .{};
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

fn resolveIndexTx(host: *StorageBindingsHost, this_val: Value) ?struct { tx: *storage_v2.IdbTransaction, store_name: []const u8, index_name: []const u8 } {
    if (this_val != .object) return null;
    const idx_v = this_val.object.getOwn("name") orelse return null;
    const store_v = this_val.object.getOwn("__zbe_store_name") orelse return null;
    const tx_id_v = this_val.object.getOwn("__zbe_tx_id") orelse return null;
    if (idx_v != .string or store_v != .string or tx_id_v != .number) return null;
    const tx_id: u32 = @intFromFloat(tx_id_v.number);
    const tx_ptr: *storage_v2.IdbTransaction = if (tx_id == 0)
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
    const range_opt: ?storage_v2.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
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
    const range_opt: ?storage_v2.IdbKeyRange = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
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
