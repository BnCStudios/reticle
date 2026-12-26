const std = @import("std");
const assert = std.debug.assert;
const decode = @import("decode.zig");

pub const max_cache_entries: usize = 128;
/// What has a longer URL is not kept.
pub const max_cached_url_bytes: usize = 1024;
pub const max_etag_bytes: usize = 128;
pub const max_vary_header_bytes: usize = 128;
pub const max_vary_value_bytes: usize = 128;
pub const max_origin_bytes: usize = 300;
pub const default_max_entries: usize = 64;
pub const default_max_total_bytes: usize = 4 * 1024 * 1024;
pub const default_max_entry_body_bytes: usize = 512 * 1024;

pub const CacheConfig = struct {
    max_entries: usize = default_max_entries,
    max_total_bytes: usize = default_max_total_bytes,
    max_entry_body_bytes: usize = default_max_entry_body_bytes,
};

pub const CacheControl = struct {
    no_store: bool = false,
    no_cache: bool = false,
    is_private: bool = false,
    is_public: bool = false,
    must_revalidate: bool = false,
    immutable: bool = false,
    max_age: ?u64 = null,
    s_maxage: ?u64 = null,
    stale_while_revalidate: ?u64 = null,

    pub fn parse(raw: []const u8) CacheControl {
        var out: CacheControl = .{};
        out.merge(raw);
        return out;
    }

    pub fn merge(self: *CacheControl, raw: []const u8) void {
        var it = std.mem.splitScalar(u8, raw, ',');
        while (it.next()) |token_raw| {
            const token = std.mem.trim(u8, token_raw, " \t\r\n");
            if (token.len == 0) continue;

            if (std.mem.indexOfScalar(u8, token, '=')) |eq| {
                const k = std.mem.trim(u8, token[0..eq], " \t");
                var v = std.mem.trim(u8, token[eq + 1 ..], " \t");
                if (v.len >= 2 and v[0] == '"' and v[v.len - 1] == '"') {
                    v = v[1 .. v.len - 1];
                }
                if (std.ascii.eqlIgnoreCase(k, "max-age")) {
                    if (parseMaxAgeU64(v)) |secs| {
                        self.max_age = secs;
                    }
                } else if (std.ascii.eqlIgnoreCase(k, "s-maxage")) {
                    if (parseMaxAgeU64(v)) |secs| {
                        self.s_maxage = secs;
                    }
                } else if (std.ascii.eqlIgnoreCase(k, "stale-while-revalidate")) {
                    if (parseMaxAgeU64(v)) |secs| {
                        self.stale_while_revalidate = secs;
                    }
                } else if (std.ascii.eqlIgnoreCase(k, "no-cache")) {
                    self.no_cache = true;
                } else if (std.ascii.eqlIgnoreCase(k, "private")) {
                    self.is_private = true;
                }
            } else {
                if (std.ascii.eqlIgnoreCase(token, "no-store")) {
                    self.no_store = true;
                } else if (std.ascii.eqlIgnoreCase(token, "no-cache")) {
                    self.no_cache = true;
                } else if (std.ascii.eqlIgnoreCase(token, "private")) {
                    self.is_private = true;
                } else if (std.ascii.eqlIgnoreCase(token, "public")) {
                    self.is_public = true;
                } else if (std.ascii.eqlIgnoreCase(token, "must-revalidate")) {
                    self.must_revalidate = true;
                } else if (std.ascii.eqlIgnoreCase(token, "immutable")) {
                    self.immutable = true;
                }
            }
        }
    }
};

/// RFC 9110 §8.8.3.2 entity-tag comparison (strong or weak).
pub fn etagMatches(a_raw: []const u8, b_raw: []const u8, strong_only: bool) bool {
    const a = std.mem.trim(u8, a_raw, " \t");
    const b = std.mem.trim(u8, b_raw, " \t");
    if (a.len < 2 or b.len < 2) return false;

    const a_weak = std.mem.startsWith(u8, a, "W/");
    const b_weak = std.mem.startsWith(u8, b, "W/");
    if (strong_only and (a_weak or b_weak)) return false;

    const a_opaque = if (a_weak) a[2..] else a;
    const b_opaque = if (b_weak) b[2..] else b;
    if (a_opaque.len < 2 or b_opaque.len < 2) return false;
    if (a_opaque[0] != '"' or a_opaque[a_opaque.len - 1] != '"') return false;
    if (b_opaque[0] != '"' or b_opaque[b_opaque.len - 1] != '"') return false;
    return std.mem.eql(u8, a_opaque, b_opaque);
}

/// Evaluates an `If-None-Match` header value (supports `*` and comma-separated ETag lists)
/// against a candidate response `ETag` using RFC 9110 weak comparison.
pub fn ifNoneMatchMatches(if_none_match_raw: []const u8, response_etag: []const u8) bool {
    const trimmed = std.mem.trim(u8, if_none_match_raw, " \t");
    if (trimmed.len == 0) return false;
    if (std.mem.eql(u8, trimmed, "*")) return response_etag.len > 0;

    var pos: usize = 0;
    while (pos < trimmed.len) {
        while (pos < trimmed.len and (trimmed[pos] == ' ' or trimmed[pos] == '\t' or trimmed[pos] == ',')) {
            pos += 1;
        }
        if (pos >= trimmed.len) break;
        const start = pos;
        var in_quotes = false;
        while (pos < trimmed.len) : (pos += 1) {
            if (trimmed[pos] == '"') {
                in_quotes = !in_quotes;
            } else if (trimmed[pos] == ',' and !in_quotes) {
                break;
            }
        }
        const tag = std.mem.trim(u8, trimmed[start..pos], " \t");
        if (etagMatches(tag, response_etag, false)) return true;
    }
    return false;
}

fn parseMaxAgeU64(raw: []const u8) ?u64 {
    if (raw.len == 0) return null;
    for (raw) |ch| {
        if (!std.ascii.isDigit(ch)) return null;
    }
    return std.fmt.parseInt(u64, raw, 10) catch |err| switch (err) {
        error.Overflow => std.math.maxInt(u64),
        error.InvalidCharacter => null,
    };
}

/// Request headers that may participate in `Vary` matching.
pub const VaryRequestHeaders = struct {
    accept_encoding: []const u8 = "gzip, deflate",
    accept_language: []const u8 = "",
    origin: []const u8 = "",
    user_agent: []const u8 = "",
    accept: []const u8 = "",

    pub fn valueFor(self: *const VaryRequestHeaders, header_name: []const u8) ?[]const u8 {
        if (std.ascii.eqlIgnoreCase(header_name, "accept-encoding")) return self.accept_encoding;
        if (std.ascii.eqlIgnoreCase(header_name, "accept-language")) return self.accept_language;
        if (std.ascii.eqlIgnoreCase(header_name, "origin")) return self.origin;
        if (std.ascii.eqlIgnoreCase(header_name, "user-agent")) return self.user_agent;
        if (std.ascii.eqlIgnoreCase(header_name, "accept")) return self.accept;
        return null;
    }
};

pub const VarySpec = struct {
    is_star: bool = false,
    raw_buf: [max_vary_header_bytes]u8 = @splat(0),
    raw_len: usize = 0,
    /// Snapshot of request header values for each tracked Vary field.
    accept_encoding_buf: [max_vary_value_bytes]u8 = @splat(0),
    accept_encoding_len: usize = 0,
    accept_language_buf: [max_vary_value_bytes]u8 = @splat(0),
    accept_language_len: usize = 0,
    origin_buf: [max_vary_value_bytes]u8 = @splat(0),
    origin_len: usize = 0,
    user_agent_buf: [max_vary_value_bytes]u8 = @splat(0),
    user_agent_len: usize = 0,
    accept_buf: [max_vary_value_bytes]u8 = @splat(0),
    accept_len: usize = 0,
    has_unknown_field: bool = false,

    pub fn raw(self: *const VarySpec) []const u8 {
        return self.raw_buf[0..self.raw_len];
    }

    pub fn init(vary_header: []const u8, req: VaryRequestHeaders) VarySpec {
        var spec: VarySpec = .{};
        const trimmed = std.mem.trim(u8, vary_header, " \t\r\n");
        if (trimmed.len == 0) return spec;

        const n = @min(trimmed.len, max_vary_header_bytes);
        @memcpy(spec.raw_buf[0..n], trimmed[0..n]);
        spec.raw_len = n;

        var it = std.mem.splitScalar(u8, trimmed, ',');
        while (it.next()) |field_raw| {
            const field = std.mem.trim(u8, field_raw, " \t\r\n");
            if (field.len == 0) continue;
            if (std.mem.eql(u8, field, "*")) {
                spec.is_star = true;
                return spec;
            }
            if (std.ascii.eqlIgnoreCase(field, "accept-encoding")) {
                copyBounded(&spec.accept_encoding_buf, &spec.accept_encoding_len, req.accept_encoding);
            } else if (std.ascii.eqlIgnoreCase(field, "accept-language")) {
                copyBounded(&spec.accept_language_buf, &spec.accept_language_len, req.accept_language);
            } else if (std.ascii.eqlIgnoreCase(field, "origin")) {
                copyBounded(&spec.origin_buf, &spec.origin_len, req.origin);
            } else if (std.ascii.eqlIgnoreCase(field, "user-agent")) {
                copyBounded(&spec.user_agent_buf, &spec.user_agent_len, req.user_agent);
            } else if (std.ascii.eqlIgnoreCase(field, "accept")) {
                copyBounded(&spec.accept_buf, &spec.accept_len, req.accept);
            } else {
                // Unknown Vary header cannot be safely matched -> treat as non-matching fail-closed.
                spec.has_unknown_field = true;
            }
        }
        return spec;
    }

    pub fn matches(self: *const VarySpec, req: VaryRequestHeaders) bool {
        if (self.is_star or self.has_unknown_field) return false;
        if (self.raw_len == 0) return true;

        var it = std.mem.splitScalar(u8, self.raw(), ',');
        while (it.next()) |field_raw| {
            const field = std.mem.trim(u8, field_raw, " \t\r\n");
            if (field.len == 0) continue;
            if (std.ascii.eqlIgnoreCase(field, "accept-encoding")) {
                if (!std.mem.eql(u8, self.accept_encoding_buf[0..self.accept_encoding_len], req.accept_encoding)) return false;
            } else if (std.ascii.eqlIgnoreCase(field, "accept-language")) {
                if (!std.mem.eql(u8, self.accept_language_buf[0..self.accept_language_len], req.accept_language)) return false;
            } else if (std.ascii.eqlIgnoreCase(field, "origin")) {
                if (!std.mem.eql(u8, self.origin_buf[0..self.origin_len], req.origin)) return false;
            } else if (std.ascii.eqlIgnoreCase(field, "user-agent")) {
                if (!std.mem.eql(u8, self.user_agent_buf[0..self.user_agent_len], req.user_agent)) return false;
            } else if (std.ascii.eqlIgnoreCase(field, "accept")) {
                if (!std.mem.eql(u8, self.accept_buf[0..self.accept_len], req.accept)) return false;
            } else {
                return false;
            }
        }
        return true;
    }
};

fn copyBounded(dst: *[max_vary_value_bytes]u8, dst_len: *usize, src: []const u8) void {
    const n = @min(src.len, max_vary_value_bytes);
    @memcpy(dst[0..n], src[0..n]);
    dst_len.* = n;
}

pub const CacheEntry = struct {
    in_use: bool = false,
    origin_buf: [max_origin_bytes]u8 = @splat(0),
    origin_len: usize = 0,
    url_buf: [max_cached_url_bytes]u8 = @splat(0),
    url_len: usize = 0,
    status: u16 = 200,
    content_type: decode.ContentType = .{},
    cache_control: CacheControl = .{},
    etag_buf: [max_etag_bytes]u8 = @splat(0),
    etag_len: usize = 0,
    vary: VarySpec = .{},
    stored_at_sec: i64 = 0,
    fresh_until_sec: i64 = 0,
    last_used_tick: u64 = 0,
    body: []u8 = &.{},

    pub fn origin(self: *const CacheEntry) []const u8 {
        return self.origin_buf[0..self.origin_len];
    }

    pub fn url(self: *const CacheEntry) []const u8 {
        return self.url_buf[0..self.url_len];
    }

    pub fn etag(self: *const CacheEntry) []const u8 {
        return self.etag_buf[0..self.etag_len];
    }

    pub fn isFresh(self: *const CacheEntry, now_sec: i64) bool {
        if (self.cache_control.no_cache or self.cache_control.no_store) return false;
        return now_sec < self.fresh_until_sec;
    }
};

pub const LookupResult = union(enum) {
    miss,
    fresh: *const CacheEntry,
    stale_revalidate: *const CacheEntry,
};

pub const StoreInput = struct {
    origin: []const u8,
    canonical_url: []const u8,
    status: u16 = 200,
    content_type: decode.ContentType = .{},
    cache_control: CacheControl = .{},
    etag: []const u8 = "",
    vary_header: []const u8 = "",
    vary_req: VaryRequestHeaders = .{},
    body: []const u8 = "",
    now_sec: i64 = 0,
};

pub const NotModifiedUpdate = struct {
    origin: []const u8,
    canonical_url: []const u8,
    vary_req: VaryRequestHeaders = .{},
    has_cache_control: bool = false,
    cache_control: CacheControl = .{},
    etag: []const u8 = "",
    has_content_type: bool = false,
    content_type: decode.ContentType = .{},
    has_vary: bool = false,
    vary_header: []const u8 = "",
    now_sec: i64 = 0,
};

pub const HttpCache = struct {
    allocator: std.mem.Allocator,
    config: CacheConfig,
    entries: [max_cache_entries]CacheEntry = @splat(.{}),
    count: usize = 0,
    total_bytes: usize = 0,
    tick: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, config: CacheConfig) HttpCache {
        var cfg = config;
        if (cfg.max_entries == 0 or cfg.max_entries > max_cache_entries) {
            cfg.max_entries = max_cache_entries;
        }
        return .{
            .allocator = allocator,
            .config = cfg,
        };
    }

    pub fn deinit(self: *HttpCache) void {
        for (&self.entries) |*e| {
            if (e.in_use) {
                self.freeSlot(e);
            }
        }
        assert(self.count == 0);
        assert(self.total_bytes == 0);
    }

    fn freeSlot(self: *HttpCache, e: *CacheEntry) void {
        if (!e.in_use) return;
        if (e.body.len > 0) {
            self.total_bytes -= e.body.len;
            self.allocator.free(e.body);
            e.body = &.{};
        }
        e.in_use = false;
        self.count -= 1;
    }

    /// Invalidates all entries matching `origin` and `canonical_url`.
    pub fn invalidate(self: *HttpCache, origin: []const u8, canonical_url: []const u8) void {
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (std.mem.eql(u8, e.origin(), origin) and std.mem.eql(u8, e.url(), canonical_url)) {
                self.freeSlot(e);
            }
        }
    }

    /// Looks up a cached entry for `(origin, canonical_url, vary_req)` at `now_sec`.
    pub fn lookup(
        self: *HttpCache,
        origin: []const u8,
        canonical_url: []const u8,
        vary_req: VaryRequestHeaders,
        now_sec: i64,
    ) LookupResult {
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (!std.mem.eql(u8, e.origin(), origin)) continue;
            if (!std.mem.eql(u8, e.url(), canonical_url)) continue;
            if (!e.vary.matches(vary_req)) continue;

            self.tick += 1;
            e.last_used_tick = self.tick;

            if (e.isFresh(now_sec)) {
                return .{ .fresh = e };
            }
            if (e.etag_len > 0) {
                return .{ .stale_revalidate = e };
            }
            return .miss;
        }
        return .miss;
    }

    /// Stores a cacheable response into the bounded per-origin cache.
    /// Returns `true` if stored, `false` if skipped (e.g. `no-store`, `Vary: *`, or exceeds budget).
    pub fn store(self: *HttpCache, input: StoreInput) !bool {
        if (input.origin.len == 0 or input.origin.len > max_origin_bytes) return false;
        if (input.canonical_url.len == 0 or input.canonical_url.len > max_cached_url_bytes) return false;

        // `no-store` must never be cached and invalidates any stale copy for this URL.
        if (input.cache_control.no_store) {
            self.invalidate(input.origin, input.canonical_url);
            return false;
        }

        // Only cache 200 OK responses (RFC 9111 heuristically cacheable baseline).
        if (input.status != 200) return false;

        // Must have either a positive max-age or an ETag validator (or explicit no-cache with ETag).
        const has_freshness = (input.cache_control.max_age orelse 0) > 0 and !input.cache_control.no_cache;
        const has_etag = input.etag.len > 0 and input.etag.len <= max_etag_bytes;
        if (!has_freshness and !has_etag) return false;

        const vary = VarySpec.init(input.vary_header, input.vary_req);
        if (vary.is_star or vary.has_unknown_field) return false;

        if (input.body.len > self.config.max_entry_body_bytes or input.body.len > self.config.max_total_bytes) {
            return false;
        }

        // Replace existing matching variant if present.
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (std.mem.eql(u8, e.origin(), input.origin) and
                std.mem.eql(u8, e.url(), input.canonical_url) and
                e.vary.matches(input.vary_req))
            {
                self.freeSlot(e);
                break;
            }
        }

        // Enforce entry-count and byte budgets: prune expired without validators first, then LRU.
        self.evictForBudget(input.body.len, input.now_sec);

        var slot_idx: ?usize = null;
        for (&self.entries, 0..) |*e, idx| {
            if (!e.in_use) {
                slot_idx = idx;
                break;
            }
        }
        const idx = slot_idx orelse return false;

        const body_copy: []u8 = if (input.body.len > 0) blk: {
            const copy = try self.allocator.alloc(u8, input.body.len);
            @memcpy(copy, input.body);
            break :blk copy;
        } else &.{};

        var entry: CacheEntry = .{
            .in_use = true,
            .status = input.status,
            .content_type = input.content_type,
            .cache_control = input.cache_control,
            .vary = vary,
            .stored_at_sec = input.now_sec,
            .fresh_until_sec = computeFreshUntil(input.now_sec, input.cache_control),
            .body = body_copy,
        };
        @memcpy(entry.origin_buf[0..input.origin.len], input.origin);
        entry.origin_len = input.origin.len;
        @memcpy(entry.url_buf[0..input.canonical_url.len], input.canonical_url);
        entry.url_len = input.canonical_url.len;
        if (has_etag) {
            @memcpy(entry.etag_buf[0..input.etag.len], input.etag);
            entry.etag_len = input.etag.len;
        }

        self.tick += 1;
        entry.last_used_tick = self.tick;

        self.entries[idx] = entry;
        self.count += 1;
        self.total_bytes += body_copy.len;
        assert(self.count <= self.config.max_entries);
        assert(self.total_bytes <= self.config.max_total_bytes);
        return true;
    }

    /// Applies a `304 Not Modified` response to an existing cached entry:
    /// merges updated headers (`Cache-Control`, `ETag`, `Content-Type`, `Vary`),
    /// refreshes freshness window, and returns the updated entry (or `null` if invalidated/missing).
    pub fn applyNotModified(self: *HttpCache, upd: NotModifiedUpdate) ?*const CacheEntry {
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (!std.mem.eql(u8, e.origin(), upd.origin)) continue;
            if (!std.mem.eql(u8, e.url(), upd.canonical_url)) continue;
            if (!e.vary.matches(upd.vary_req)) continue;

            if (upd.has_cache_control) {
                if (upd.cache_control.no_store) {
                    self.freeSlot(e);
                    return null;
                }
                e.cache_control = upd.cache_control;
            }
            if (upd.etag.len > 0 and upd.etag.len <= max_etag_bytes) {
                @memcpy(e.etag_buf[0..upd.etag.len], upd.etag);
                e.etag_len = upd.etag.len;
            }
            if (upd.has_content_type and upd.content_type.mime_len > 0) {
                e.content_type = upd.content_type;
            }
            if (upd.has_vary) {
                const next_vary = VarySpec.init(upd.vary_header, upd.vary_req);
                if (next_vary.is_star or next_vary.has_unknown_field) {
                    self.freeSlot(e);
                    return null;
                }
                e.vary = next_vary;
            }

            e.stored_at_sec = upd.now_sec;
            e.fresh_until_sec = computeFreshUntil(upd.now_sec, e.cache_control);
            self.tick += 1;
            e.last_used_tick = self.tick;
            return e;
        }
        return null;
    }

    fn evictForBudget(self: *HttpCache, incoming_bytes: usize, now_sec: i64) void {
        // First pass: reclaim stale entries without validators.
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (!e.isFresh(now_sec) and e.etag_len == 0) {
                self.freeSlot(e);
            }
        }

        // Second pass: evict least-recently-used entries until count and byte budgets fit.
        while (self.count >= self.config.max_entries or self.total_bytes + incoming_bytes > self.config.max_total_bytes) {
            var oldest_idx: ?usize = null;
            var oldest_tick: u64 = std.math.maxInt(u64);
            for (&self.entries, 0..) |*e, idx| {
                if (!e.in_use) continue;
                if (e.last_used_tick < oldest_tick) {
                    oldest_tick = e.last_used_tick;
                    oldest_idx = idx;
                }
            }
            if (oldest_idx) |idx| {
                self.freeSlot(&self.entries[idx]);
            } else {
                break;
            }
        }
    }
};

fn computeFreshUntil(now_sec: i64, cc: CacheControl) i64 {
    if (cc.no_cache or cc.no_store) return now_sec;
    const max_age = cc.max_age orelse return now_sec;
    const clamped: i64 = if (max_age > @as(u64, std.math.maxInt(i64)))
        std.math.maxInt(i64)
    else
        @intCast(max_age);
    return now_sec +| clamped;
}

test "cache control parses directives and saturates extreme max-age" {
    const cc1 = CacheControl.parse("public, max-age=300, must-revalidate");
    try std.testing.expect(cc1.is_public);
    try std.testing.expect(cc1.must_revalidate);
    try std.testing.expect(!cc1.no_store);
    try std.testing.expect(!cc1.no_cache);
    try std.testing.expectEqual(@as(?u64, 300), cc1.max_age);

    const cc2 = CacheControl.parse("private, no-cache, no-store");
    try std.testing.expect(cc2.is_private);
    try std.testing.expect(cc2.no_cache);
    try std.testing.expect(cc2.no_store);

    const cc3 = CacheControl.parse("max-age=99999999999999999999999999999");
    try std.testing.expectEqual(@as(?u64, std.math.maxInt(u64)), cc3.max_age);
    try std.testing.expectEqual(std.math.maxInt(i64), computeFreshUntil(1_700_000_000, cc3));
}

test "http cache enforces per-origin isolation lru byte budget no-store vary and 304 merge" {
    var cache = HttpCache.init(std.testing.allocator, .{
        .max_entries = 2,
        .max_total_bytes = 20,
        .max_entry_body_bytes = 16,
    });
    defer cache.deinit();

    // 1. Store cacheable entry with max-age=60 and ETag
    try std.testing.expect(try cache.store(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/a.css",
        .content_type = decode.ContentType.parse("text/css"),
        .cache_control = CacheControl.parse("public, max-age=60"),
        .etag = "\"v1\"",
        .vary_header = "Accept-Language",
        .vary_req = .{ .accept_language = "en-US" },
        .body = "body{color:red}",
        .now_sec = 1000,
    }));

    // Fresh hit with matching origin + Vary
    switch (cache.lookup("http://127.0.0.1:8080", "http://127.0.0.1:8080/a.css", .{ .accept_language = "en-US" }, 1030)) {
        .fresh => |e| try std.testing.expectEqualStrings("body{color:red}", e.body),
        else => return error.TestUnexpectedResult,
    }

    // Mismatched Vary header -> miss
    try std.testing.expectEqual(LookupResult.miss, cache.lookup("http://127.0.0.1:8080", "http://127.0.0.1:8080/a.css", .{ .accept_language = "fr-FR" }, 1030));

    // Mismatched origin -> miss
    try std.testing.expectEqual(LookupResult.miss, cache.lookup("http://127.0.0.1:9090", "http://127.0.0.1:8080/a.css", .{ .accept_language = "en-US" }, 1030));

    // After max-age expires -> stale_revalidate with ETag
    switch (cache.lookup("http://127.0.0.1:8080", "http://127.0.0.1:8080/a.css", .{ .accept_language = "en-US" }, 1070)) {
        .stale_revalidate => |e| try std.testing.expectEqualStrings("\"v1\"", e.etag()),
        else => return error.TestUnexpectedResult,
    }

    // 304 Not Modified merges headers & refreshes freshness
    const merged = cache.applyNotModified(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/a.css",
        .vary_req = .{ .accept_language = "en-US" },
        .has_cache_control = true,
        .cache_control = CacheControl.parse("max-age=120"),
        .etag = "\"v1-refreshed\"",
        .now_sec = 1070,
    }).?;
    try std.testing.expectEqualStrings("\"v1-refreshed\"", merged.etag());
    try std.testing.expect(merged.isFresh(1150));

    // Vary: * is never cached
    try std.testing.expect(!try cache.store(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/star",
        .cache_control = CacheControl.parse("max-age=60"),
        .vary_header = "*",
        .body = "abc",
        .now_sec = 1070,
    }));

    // no-store is never cached and invalidates prior entry
    try std.testing.expect(!try cache.store(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/a.css",
        .cache_control = CacheControl.parse("no-store"),
        .body = "secret",
        .now_sec = 1080,
    }));
    try std.testing.expectEqual(@as(usize, 0), cache.count);
    try std.testing.expectEqual(@as(usize, 0), cache.total_bytes);

    // Byte budget + LRU eviction: 10 + 10 = 20 fits, adding 8 more evicts oldest
    try std.testing.expect(try cache.store(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/1",
        .cache_control = CacheControl.parse("max-age=60"),
        .body = "0123456789",
        .now_sec = 2000,
    }));
    try std.testing.expect(try cache.store(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/2",
        .cache_control = CacheControl.parse("max-age=60"),
        .body = "abcdefghij",
        .now_sec = 2000,
    }));
    try std.testing.expectEqual(@as(usize, 2), cache.count);
    try std.testing.expectEqual(@as(usize, 20), cache.total_bytes);

    // Touch /1 so /2 becomes LRU
    _ = cache.lookup("http://127.0.0.1:8080", "http://127.0.0.1:8080/1", .{}, 2005);

    try std.testing.expect(try cache.store(.{
        .origin = "http://127.0.0.1:8080",
        .canonical_url = "http://127.0.0.1:8080/3",
        .cache_control = CacheControl.parse("max-age=60"),
        .body = "12345678",
        .now_sec = 2006,
    }));
    try std.testing.expectEqual(@as(usize, 2), cache.count);
    try std.testing.expectEqual(@as(usize, 18), cache.total_bytes);
    // /2 was evicted, /1 and /3 remain
    try std.testing.expectEqual(LookupResult.miss, cache.lookup("http://127.0.0.1:8080", "http://127.0.0.1:8080/2", .{}, 2007));
    switch (cache.lookup("http://127.0.0.1:8080", "http://127.0.0.1:8080/1", .{}, 2007)) {
        .fresh => {},
        else => return error.TestUnexpectedResult,
    }
}
