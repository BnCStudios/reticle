const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const security_mod = @import("../security.zig");
const host_mod = @import("host.zig");
const json_mod = @import("json.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const StorageBindingsHost = host_mod.StorageBindingsHost;
const addHostMethod = host_mod.addHostMethod;
const hostFromCtx = host_mod.hostFromCtx;
const jsonParseValue = json_mod.jsonParseValue;
const rejectWithDomError = host_mod.rejectWithDomError;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *StorageBindingsHost, win_obj: *JsObject) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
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
}

const OwnedCacheRequest = struct {
    url: []u8,
    method: []const u8,

    fn asRequest(self: *const OwnedCacheRequest) storage_mod.CacheRequest {
        return .{ .url = self.url, .method = self.method };
    }

    pub fn deinit(self: *const OwnedCacheRequest, allocator: std.mem.Allocator) void {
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

fn extractCacheQueryOptions(val_opt: ?Value) storage_mod.CacheQueryOptions {
    var opts: storage_mod.CacheQueryOptions = .{};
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
    matched: *const storage_mod.MatchedResponse,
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
    var headers_list: std.ArrayList(storage_mod.CacheHeader) = .empty;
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
    const req: ?storage_mod.CacheRequest = if (owned_req) |*r| r.asRequest() else null;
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
    const req: ?storage_mod.CacheRequest = if (owned_req) |*r| r.asRequest() else null;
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
