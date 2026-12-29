const std = @import("std");
const origin_mod = @import("origin.zig");

pub const default_cache_quota_bytes: usize = 16 * 1024 * 1024;

pub const CacheLimits = struct {
    max_origins: usize = 64,
    max_caches_per_origin: usize = 32,
    max_entries_per_cache: usize = 256,
    max_bytes_per_origin: usize = default_cache_quota_bytes,
    max_headers_per_entry: usize = 64,
    max_header_bytes: usize = 8 * 1024,
};

pub const CacheError = error{
    SecurityError,
    QuotaExceededError,
    UnsupportedMethod,
    UnsupportedScheme,
    PartialResponseNotAllowed,
    InvalidHeader,
    CacheNotFound,
    NetworkError,
    OutOfMemory,
};

pub const CacheHeader = struct {
    name: []const u8,
    value: []const u8,
};

const OwnedHeader = struct {
    name: []u8,
    value: []u8,

    fn cloneFrom(allocator: std.mem.Allocator, h: CacheHeader) std.mem.Allocator.Error!OwnedHeader {
        const n = try allocator.dupe(u8, h.name);
        errdefer allocator.free(n);
        const v = try allocator.dupe(u8, h.value);
        return .{ .name = n, .value = v };
    }

    fn deinit(self: *OwnedHeader, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.value);
    }

    fn byteSize(self: *const OwnedHeader) usize {
        return self.name.len + self.value.len;
    }
};

pub const CacheRequest = struct {
    url: []const u8,
    method: []const u8 = "GET",
    headers: []const CacheHeader = &.{},
};

pub const CacheResponse = struct {
    status: u16 = 200,
    status_text: []const u8 = "OK",
    headers: []const CacheHeader = &.{},
    body: []const u8 = "",

    pub fn isOk(self: *const CacheResponse) bool {
        return self.status >= 200 and self.status < 300;
    }
};

pub const CacheQueryOptions = struct {
    ignore_search: bool = false,
    ignore_method: bool = false,
    ignore_vary: bool = false,
    cache_name: ?[]const u8 = null,
};

pub const MatchedResponse = struct {
    url: []u8,
    method: []u8,
    status: u16,
    status_text: []u8,
    headers: []CacheHeader,
    body: []u8,

    pub fn deinit(self: *MatchedResponse, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.method);
        allocator.free(self.status_text);
        for (self.headers) |h| {
            allocator.free(h.name);
            allocator.free(h.value);
        }
        allocator.free(self.headers);
        allocator.free(self.body);
    }

    pub fn getHeader(self: *const MatchedResponse, name: []const u8) ?[]const u8 {
        for (self.headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        }
        return null;
    }
};

const CacheEntry = struct {
    url: []u8,
    method: []u8,
    req_headers: std.ArrayList(OwnedHeader) = .empty,
    status: u16,
    status_text: []u8,
    resp_headers: std.ArrayList(OwnedHeader) = .empty,
    body: []u8,
    byte_size: usize,

    fn deinit(self: *CacheEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.method);
        for (self.req_headers.items) |*h| h.deinit(allocator);
        self.req_headers.deinit(allocator);
        allocator.free(self.status_text);
        for (self.resp_headers.items) |*h| h.deinit(allocator);
        self.resp_headers.deinit(allocator);
        allocator.free(self.body);
    }

    fn toMatchedResponse(self: *const CacheEntry, allocator: std.mem.Allocator) std.mem.Allocator.Error!MatchedResponse {
        const url = try allocator.dupe(u8, self.url);
        errdefer allocator.free(url);
        const method = try allocator.dupe(u8, self.method);
        errdefer allocator.free(method);
        const status_text = try allocator.dupe(u8, self.status_text);
        errdefer allocator.free(status_text);
        const body = try allocator.dupe(u8, self.body);
        errdefer allocator.free(body);

        const hdrs = try allocator.alloc(CacheHeader, self.resp_headers.items.len);
        var built: usize = 0;
        errdefer {
            for (hdrs[0..built]) |h| {
                allocator.free(h.name);
                allocator.free(h.value);
            }
            allocator.free(hdrs);
        }
        for (self.resp_headers.items, 0..) |h, i| {
            const n = try allocator.dupe(u8, h.name);
            errdefer allocator.free(n);
            const v = try allocator.dupe(u8, h.value);
            hdrs[i] = .{ .name = n, .value = v };
            built += 1;
        }

        return .{
            .url = url,
            .method = method,
            .status = self.status,
            .status_text = status_text,
            .headers = hdrs,
            .body = body,
        };
    }
};

const NamedCache = struct {
    name: []u8,
    entries: std.ArrayList(CacheEntry) = .empty,
    used_bytes: usize = 0,

    fn deinit(self: *NamedCache, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        for (self.entries.items) |*e| e.deinit(allocator);
        self.entries.deinit(allocator);
    }
};

const OriginCacheBucket = struct {
    origin_key: []u8,
    caches: std.ArrayList(NamedCache) = .empty,
    used_bytes: usize = 0,

    fn deinit(self: *OriginCacheBucket, allocator: std.mem.Allocator) void {
        allocator.free(self.origin_key);
        for (self.caches.items) |*c| c.deinit(allocator);
        self.caches.deinit(allocator);
    }

    fn findCacheMut(self: *OriginCacheBucket, name: []const u8) ?*NamedCache {
        for (self.caches.items) |*c| {
            if (std.mem.eql(u8, c.name, name)) return c;
        }
        return null;
    }

    fn findCacheConst(self: *const OriginCacheBucket, name: []const u8) ?*const NamedCache {
        for (self.caches.items) |*c| {
            if (std.mem.eql(u8, c.name, name)) return c;
        }
        return null;
    }
};

/// Lightweight non-owning handle returned by `CacheStorage.open`.
pub const CacheHandle = struct {
    storage: *CacheStorage,
    origin: *const origin_mod.Origin,
    name: []const u8,

    pub fn put(self: CacheHandle, req: CacheRequest, resp: CacheResponse) CacheError!void {
        return self.storage.put(self.origin, self.name, req, resp);
    }

    pub fn add(
        self: CacheHandle,
        req: CacheRequest,
        ctx: anytype,
        comptime fetcher: fn (@TypeOf(ctx), CacheRequest) CacheError!CacheResponse,
    ) CacheError!void {
        return self.storage.add(self.origin, self.name, req, ctx, fetcher);
    }

    pub fn match(self: CacheHandle, allocator: std.mem.Allocator, req: CacheRequest, opts: CacheQueryOptions) CacheError!?MatchedResponse {
        return self.storage.matchInCache(allocator, self.origin, self.name, req, opts);
    }

    pub fn matchAll(self: CacheHandle, allocator: std.mem.Allocator, req: ?CacheRequest, opts: CacheQueryOptions) CacheError![]MatchedResponse {
        return self.storage.matchAllInCache(allocator, self.origin, self.name, req, opts);
    }

    pub fn delete(self: CacheHandle, req: CacheRequest, opts: CacheQueryOptions) CacheError!bool {
        return self.storage.deleteEntry(self.origin, self.name, req, opts);
    }

    pub fn keys(self: CacheHandle, allocator: std.mem.Allocator, req: ?CacheRequest, opts: CacheQueryOptions) CacheError![][]u8 {
        return self.storage.cacheKeys(allocator, self.origin, self.name, req, opts);
    }
};

/// Origin-partitioned, bounded W3C Service Workers `CacheStorage` implementation.
pub const CacheStorage = struct {
    allocator: std.mem.Allocator,
    limits: CacheLimits,
    origins: std.ArrayList(OriginCacheBucket) = .empty,

    pub fn init(allocator: std.mem.Allocator, limits: CacheLimits) CacheStorage {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *CacheStorage) void {
        for (self.origins.items) |*b| b.deinit(self.allocator);
        self.origins.deinit(self.allocator);
    }

    fn findOriginConst(self: *const CacheStorage, origin_key: []const u8) ?*const OriginCacheBucket {
        for (self.origins.items) |*b| {
            if (std.mem.eql(u8, b.origin_key, origin_key)) return b;
        }
        return null;
    }

    fn findOriginMut(self: *CacheStorage, origin_key: []const u8) ?*OriginCacheBucket {
        for (self.origins.items) |*b| {
            if (std.mem.eql(u8, b.origin_key, origin_key)) return b;
        }
        return null;
    }

    /// `caches.open(cacheName)`: opens or creates a named cache for `origin`.
    pub fn open(self: *CacheStorage, origin: *const origin_mod.Origin, cache_name: []const u8) CacheError!CacheHandle {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);

        if (self.findOriginMut(okey)) |bucket| {
            if (bucket.findCacheMut(cache_name) != null) {
                return .{ .storage = self, .origin = origin, .name = cache_name };
            }
            if (bucket.caches.items.len >= self.limits.max_caches_per_origin) {
                return error.QuotaExceededError;
            }
            const name_dup = try self.allocator.dupe(u8, cache_name);
            errdefer self.allocator.free(name_dup);
            try bucket.caches.append(self.allocator, .{ .name = name_dup });
            return .{ .storage = self, .origin = origin, .name = cache_name };
        }

        if (self.origins.items.len >= self.limits.max_origins) return error.QuotaExceededError;
        if (self.limits.max_caches_per_origin == 0) return error.QuotaExceededError;

        const okey_dup = try self.allocator.dupe(u8, okey);
        errdefer self.allocator.free(okey_dup);
        const name_dup = try self.allocator.dupe(u8, cache_name);
        errdefer self.allocator.free(name_dup);

        var caches: std.ArrayList(NamedCache) = .empty;
        errdefer caches.deinit(self.allocator);
        try caches.ensureUnusedCapacity(self.allocator, 1);
        try self.origins.ensureUnusedCapacity(self.allocator, 1);

        caches.appendAssumeCapacity(.{ .name = name_dup });
        self.origins.appendAssumeCapacity(.{
            .origin_key = okey_dup,
            .caches = caches,
        });
        return .{ .storage = self, .origin = origin, .name = cache_name };
    }

    /// `caches.has(cacheName)`: returns true if `cache_name` exists for `origin`.
    pub fn has(self: *const CacheStorage, origin: *const origin_mod.Origin, cache_name: []const u8) CacheError!bool {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return false;
        return bucket.findCacheConst(cache_name) != null;
    }

    /// `caches.keys()`: returns all cache names for `origin` in deterministic open order.
    pub fn keys(self: *const CacheStorage, allocator: std.mem.Allocator, origin: *const origin_mod.Origin) CacheError![][]u8 {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return allocator.alloc([]u8, 0);

        const out = try allocator.alloc([]u8, bucket.caches.items.len);
        var built: usize = 0;
        errdefer {
            for (out[0..built]) |s| allocator.free(s);
            allocator.free(out);
        }
        for (bucket.caches.items, 0..) |c, i| {
            out[i] = try allocator.dupe(u8, c.name);
            built += 1;
        }
        return out;
    }

    /// `caches.delete(cacheName)`: deletes a named cache and reclaims its byte budget.
    pub fn deleteCache(self: *CacheStorage, origin: *const origin_mod.Origin, cache_name: []const u8) CacheError!bool {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginMut(okey) orelse return false;

        for (bucket.caches.items, 0..) |*c, idx| {
            if (std.mem.eql(u8, c.name, cache_name)) {
                bucket.used_bytes -= c.used_bytes;
                c.deinit(self.allocator);
                _ = bucket.caches.orderedRemove(idx);
                return true;
            }
        }
        return false;
    }

    /// `caches.match(request, options)`: searches `opts.cache_name` (if set) or all caches
    /// in `origin` in deterministic open order and returns the first matching response.
    pub fn match(
        self: *const CacheStorage,
        allocator: std.mem.Allocator,
        origin: *const origin_mod.Origin,
        req: CacheRequest,
        opts: CacheQueryOptions,
    ) CacheError!?MatchedResponse {
        if (origin.is_opaque) return error.SecurityError;
        if (!opts.ignore_method and !std.ascii.eqlIgnoreCase(req.method, "GET")) return null;

        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return null;

        if (opts.cache_name) |cname| {
            const c = bucket.findCacheConst(cname) orelse return null;
            return matchInNamedCache(allocator, c, req, opts);
        }

        for (bucket.caches.items) |*c| {
            if (try matchInNamedCache(allocator, c, req, opts)) |resp| {
                return resp;
            }
        }
        return null;
    }

    /// `cache.put(request, response)`: validates method, scheme, status, headers, and origin
    /// byte budget, then atomically inserts or replaces matching entries.
    pub fn put(
        self: *CacheStorage,
        origin: *const origin_mod.Origin,
        cache_name: []const u8,
        req: CacheRequest,
        resp: CacheResponse,
    ) CacheError!void {
        if (origin.is_opaque) return error.SecurityError;
        if (!std.ascii.eqlIgnoreCase(req.method, "GET")) return error.UnsupportedMethod;
        if (resp.status == 206) return error.PartialResponseNotAllowed;

        var parsed_url = origin_mod.ParsedUrl.parse(self.allocator, req.url) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.UnsupportedScheme,
        };
        defer parsed_url.deinit(self.allocator);
        if (!std.mem.eql(u8, parsed_url.scheme, "http") and !std.mem.eql(u8, parsed_url.scheme, "https")) {
            return error.UnsupportedScheme;
        }

        try validateHeaders(req.headers, self.limits);
        try validateHeaders(resp.headers, self.limits);

        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginMut(okey) orelse return error.CacheNotFound;
        const c = bucket.findCacheMut(cache_name) orelse return error.CacheNotFound;

        const new_cost = computeEntryBytes(req, resp) catch return error.QuotaExceededError;

        // Identify existing entries that this put will replace (same URL + method + matching Vary).
        var replace_indices: std.ArrayList(usize) = .empty;
        defer replace_indices.deinit(self.allocator);
        var replaced_bytes: usize = 0;
        for (c.entries.items, 0..) |*existing, idx| {
            if (entryMatchesRequest(existing, req, .{ .ignore_search = false, .ignore_method = false, .ignore_vary = false })) {
                try replace_indices.append(self.allocator, idx);
                replaced_bytes += existing.byte_size;
            }
        }

        const next_entry_count = c.entries.items.len - replace_indices.items.len + 1;
        if (next_entry_count > self.limits.max_entries_per_cache) return error.QuotaExceededError;

        const next_origin_bytes = std.math.add(usize, bucket.used_bytes - replaced_bytes, new_cost) catch return error.QuotaExceededError;
        if (next_origin_bytes > self.limits.max_bytes_per_origin) return error.QuotaExceededError;

        // Allocate the full new CacheEntry and reserve slice capacity BEFORE mutating state.
        var entry = try buildCacheEntry(self.allocator, req, resp, new_cost);
        errdefer entry.deinit(self.allocator);
        try c.entries.ensureUnusedCapacity(self.allocator, 1);

        // Infallible commit phase: remove replaced entries in reverse order and append new entry.
        var ri = replace_indices.items.len;
        while (ri > 0) {
            ri -= 1;
            const idx = replace_indices.items[ri];
            const sz = c.entries.items[idx].byte_size;
            c.entries.items[idx].deinit(self.allocator);
            _ = c.entries.orderedRemove(idx);
            c.used_bytes -= sz;
            bucket.used_bytes -= sz;
        }

        c.entries.appendAssumeCapacity(entry);
        c.used_bytes += new_cost;
        bucket.used_bytes += new_cost;
    }

    /// `cache.add(request)`: fetches via `fetcher`, requires 2xx (`response.ok`), and `put`s it.
    pub fn add(
        self: *CacheStorage,
        origin: *const origin_mod.Origin,
        cache_name: []const u8,
        req: CacheRequest,
        ctx: anytype,
        comptime fetcher: fn (@TypeOf(ctx), CacheRequest) CacheError!CacheResponse,
    ) CacheError!void {
        if (origin.is_opaque) return error.SecurityError;
        const resp = try fetcher(ctx, req);
        if (!resp.isOk()) return error.NetworkError;
        try self.put(origin, cache_name, req, resp);
    }

    /// `cache.match(request, options)` within a specific named cache.
    pub fn matchInCache(
        self: *const CacheStorage,
        allocator: std.mem.Allocator,
        origin: *const origin_mod.Origin,
        cache_name: []const u8,
        req: CacheRequest,
        opts: CacheQueryOptions,
    ) CacheError!?MatchedResponse {
        if (origin.is_opaque) return error.SecurityError;
        if (!opts.ignore_method and !std.ascii.eqlIgnoreCase(req.method, "GET")) return null;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return null;
        const c = bucket.findCacheConst(cache_name) orelse return null;
        return matchInNamedCache(allocator, c, req, opts);
    }

    /// `cache.matchAll(request?, options)` within a specific named cache.
    pub fn matchAllInCache(
        self: *const CacheStorage,
        allocator: std.mem.Allocator,
        origin: *const origin_mod.Origin,
        cache_name: []const u8,
        req_opt: ?CacheRequest,
        opts: CacheQueryOptions,
    ) CacheError![]MatchedResponse {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return allocator.alloc(MatchedResponse, 0);
        const c = bucket.findCacheConst(cache_name) orelse return allocator.alloc(MatchedResponse, 0);

        var out: std.ArrayList(MatchedResponse) = .empty;
        errdefer {
            for (out.items) |*r| r.deinit(allocator);
            out.deinit(allocator);
        }

        for (c.entries.items) |*e| {
            if (req_opt) |req| {
                if (!opts.ignore_method and !std.ascii.eqlIgnoreCase(req.method, "GET")) continue;
                if (!entryMatchesRequest(e, req, opts)) continue;
            }
            const cloned = try e.toMatchedResponse(allocator);
            errdefer {
                var tmp = cloned;
                tmp.deinit(allocator);
            }
            try out.append(allocator, cloned);
        }
        return out.toOwnedSlice(allocator);
    }

    /// `cache.delete(request, options)`: removes matching entries and reclaims byte budget.
    pub fn deleteEntry(
        self: *CacheStorage,
        origin: *const origin_mod.Origin,
        cache_name: []const u8,
        req: CacheRequest,
        opts: CacheQueryOptions,
    ) CacheError!bool {
        if (origin.is_opaque) return error.SecurityError;
        if (!opts.ignore_method and !std.ascii.eqlIgnoreCase(req.method, "GET")) return false;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginMut(okey) orelse return false;
        const c = bucket.findCacheMut(cache_name) orelse return false;

        var deleted_any = false;
        var i: usize = 0;
        while (i < c.entries.items.len) {
            if (entryMatchesRequest(&c.entries.items[i], req, opts)) {
                const sz = c.entries.items[i].byte_size;
                c.entries.items[i].deinit(self.allocator);
                _ = c.entries.orderedRemove(i);
                c.used_bytes -= sz;
                bucket.used_bytes -= sz;
                deleted_any = true;
            } else {
                i += 1;
            }
        }
        return deleted_any;
    }

    /// `cache.keys(request?, options)`: returns matching (or all) request URLs in insertion order.
    pub fn cacheKeys(
        self: *const CacheStorage,
        allocator: std.mem.Allocator,
        origin: *const origin_mod.Origin,
        cache_name: []const u8,
        req_opt: ?CacheRequest,
        opts: CacheQueryOptions,
    ) CacheError![][]u8 {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return allocator.alloc([]u8, 0);
        const c = bucket.findCacheConst(cache_name) orelse return allocator.alloc([]u8, 0);

        var out: std.ArrayList([]u8) = .empty;
        errdefer {
            for (out.items) |u| allocator.free(u);
            out.deinit(allocator);
        }
        for (c.entries.items) |*e| {
            if (req_opt) |req| {
                if (!opts.ignore_method and !std.ascii.eqlIgnoreCase(req.method, "GET")) continue;
                if (!entryMatchesRequest(e, req, opts)) continue;
            }
            const u = try allocator.dupe(u8, e.url);
            errdefer allocator.free(u);
            try out.append(allocator, u);
        }
        return out.toOwnedSlice(allocator);
    }

    pub fn usedBytes(self: *const CacheStorage, origin: *const origin_mod.Origin) CacheError!usize {
        if (origin.is_opaque) return error.SecurityError;
        const okey = try origin.serialize(self.allocator);
        defer self.allocator.free(okey);
        const bucket = self.findOriginConst(okey) orelse return 0;
        return bucket.used_bytes;
    }

    pub fn remainingBytes(self: *const CacheStorage, origin: *const origin_mod.Origin) CacheError!usize {
        const used = try self.usedBytes(origin);
        return self.limits.max_bytes_per_origin -| used;
    }
};

fn matchInNamedCache(
    allocator: std.mem.Allocator,
    c: *const NamedCache,
    req: CacheRequest,
    opts: CacheQueryOptions,
) CacheError!?MatchedResponse {
    for (c.entries.items) |*e| {
        if (entryMatchesRequest(e, req, opts)) {
            return try e.toMatchedResponse(allocator);
        }
    }
    return null;
}

fn validateHeaders(headers: []const CacheHeader, limits: CacheLimits) CacheError!void {
    if (headers.len > limits.max_headers_per_entry) return error.QuotaExceededError;
    var total_bytes: usize = 0;
    for (headers) |h| {
        if (h.name.len == 0) return error.InvalidHeader;
        for (h.name) |ch| {
            if (ch <= 0x20 or ch >= 0x7f or ch == ':') return error.InvalidHeader;
        }
        for (h.value) |ch| {
            if ((ch < 0x20 and ch != 0x09) or ch == 0x7f) return error.InvalidHeader;
        }
        total_bytes = std.math.add(usize, total_bytes, h.name.len + h.value.len) catch return error.QuotaExceededError;
        if (total_bytes > limits.max_header_bytes) return error.QuotaExceededError;
    }
}

fn computeEntryBytes(req: CacheRequest, resp: CacheResponse) error{Overflow}!usize {
    var total: usize = 0;
    total = try std.math.add(usize, total, req.url.len);
    total = try std.math.add(usize, total, req.method.len);
    for (req.headers) |h| {
        total = try std.math.add(usize, total, h.name.len);
        total = try std.math.add(usize, total, h.value.len);
    }
    total = try std.math.add(usize, total, resp.status_text.len);
    for (resp.headers) |h| {
        total = try std.math.add(usize, total, h.name.len);
        total = try std.math.add(usize, total, h.value.len);
    }
    total = try std.math.add(usize, total, resp.body.len);
    return total;
}

fn buildCacheEntry(
    allocator: std.mem.Allocator,
    req: CacheRequest,
    resp: CacheResponse,
    byte_size: usize,
) std.mem.Allocator.Error!CacheEntry {
    const url = try allocator.dupe(u8, req.url);
    errdefer allocator.free(url);
    const method = try allocator.alloc(u8, req.method.len);
    errdefer allocator.free(method);
    for (req.method, 0..) |ch, i| method[i] = std.ascii.toUpper(ch);

    var req_hdrs: std.ArrayList(OwnedHeader) = .empty;
    errdefer {
        for (req_hdrs.items) |*h| h.deinit(allocator);
        req_hdrs.deinit(allocator);
    }
    try req_hdrs.ensureTotalCapacity(allocator, req.headers.len);
    for (req.headers) |h| {
        const owned = try OwnedHeader.cloneFrom(allocator, h);
        req_hdrs.appendAssumeCapacity(owned);
    }

    const status_text = try allocator.dupe(u8, resp.status_text);
    errdefer allocator.free(status_text);

    var resp_hdrs: std.ArrayList(OwnedHeader) = .empty;
    errdefer {
        for (resp_hdrs.items) |*h| h.deinit(allocator);
        resp_hdrs.deinit(allocator);
    }
    try resp_hdrs.ensureTotalCapacity(allocator, resp.headers.len);
    for (resp.headers) |h| {
        const owned = try OwnedHeader.cloneFrom(allocator, h);
        resp_hdrs.appendAssumeCapacity(owned);
    }

    const body = try allocator.dupe(u8, resp.body);
    return .{
        .url = url,
        .method = method,
        .req_headers = req_hdrs,
        .status = resp.status,
        .status_text = status_text,
        .resp_headers = resp_hdrs,
        .body = body,
        .byte_size = byte_size,
    };
}

fn stripFragment(url: []const u8) []const u8 {
    return if (std.mem.indexOfScalar(u8, url, '#')) |h| url[0..h] else url;
}

fn stripQueryAndFragment(url: []const u8) []const u8 {
    const no_frag = stripFragment(url);
    return if (std.mem.indexOfScalar(u8, no_frag, '?')) |q| no_frag[0..q] else no_frag;
}

fn entryMatchesRequest(entry: *const CacheEntry, req: CacheRequest, opts: CacheQueryOptions) bool {
    if (!opts.ignore_method and !std.ascii.eqlIgnoreCase(entry.method, req.method)) {
        return false;
    }

    const e_url = if (opts.ignore_search) stripQueryAndFragment(entry.url) else stripFragment(entry.url);
    const r_url = if (opts.ignore_search) stripQueryAndFragment(req.url) else stripFragment(req.url);
    if (!std.mem.eql(u8, e_url, r_url)) return false;

    if (!opts.ignore_vary) {
        if (!varyHeadersMatch(entry, req.headers)) return false;
    }
    return true;
}

/// RFC 7234 §4.1 / Service Workers Cache API `Vary` matching.
fn varyHeadersMatch(entry: *const CacheEntry, incoming_req_headers: []const CacheHeader) bool {
    for (entry.resp_headers.items) |rh| {
        if (!std.ascii.eqlIgnoreCase(rh.name, "vary")) continue;
        var it = std.mem.splitScalar(u8, rh.value, ',');
        while (it.next()) |raw_tok| {
            const field_name = std.mem.trim(u8, raw_tok, " \t");
            if (field_name.len == 0) continue;
            if (std.mem.eql(u8, field_name, "*")) return false;
            if (!requestHeaderValuesEqual(entry.req_headers.items, incoming_req_headers, field_name)) {
                return false;
            }
        }
    }
    return true;
}

fn requestHeaderValuesEqual(
    stored: []const OwnedHeader,
    incoming: []const CacheHeader,
    field_name: []const u8,
) bool {
    // Compare all matching header occurrences in order (trimmed), treating absence != presence.
    var s_idx: usize = 0;
    var i_idx: usize = 0;
    while (true) {
        const s_val = nextOwnedHeaderValue(stored, &s_idx, field_name);
        const i_val = nextSliceHeaderValue(incoming, &i_idx, field_name);
        if (s_val == null and i_val == null) return true;
        if (s_val == null or i_val == null) return false;
        if (!std.mem.eql(u8, s_val.?, i_val.?)) return false;
    }
}

fn nextOwnedHeaderValue(headers: []const OwnedHeader, idx: *usize, field_name: []const u8) ?[]const u8 {
    while (idx.* < headers.len) {
        const h = headers[idx.*];
        idx.* += 1;
        if (std.ascii.eqlIgnoreCase(h.name, field_name)) {
            return std.mem.trim(u8, h.value, " \t");
        }
    }
    return null;
}

fn nextSliceHeaderValue(headers: []const CacheHeader, idx: *usize, field_name: []const u8) ?[]const u8 {
    while (idx.* < headers.len) {
        const h = headers[idx.*];
        idx.* += 1;
        if (std.ascii.eqlIgnoreCase(h.name, field_name)) {
            return std.mem.trim(u8, h.value, " \t");
        }
    }
    return null;
}
