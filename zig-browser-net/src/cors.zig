const std = @import("std");
const assert = std.debug.assert;
const http_wire = @import("http_wire.zig");

pub const max_preflight_cache_entries: usize = 64;
pub const max_preflight_max_age_sec: u64 = 86_400; // 24 hours cap
pub const max_origin_bytes: usize = 300;
pub const max_url_bytes: usize = 1024;
pub const max_list_bytes: usize = 1024;

pub const CredentialsMode = enum {
    omit,
    same_origin,
    include,
};

pub const CorsError = error{
    InvalidOrigin,
    OriginNotAllowed,
    WildcardWithCredentials,
    CredentialsNotAllowed,
    MethodNotAllowed,
    HeaderNotAllowed,
    PreflightStatusNotOk,
};

pub const CorsRequest = struct {
    request_origin: []const u8,
    target_origin: []const u8,
    method: []const u8,
    headers: []const http_wire.HeaderView = &.{},
    credentials_mode: CredentialsMode = .same_origin,
};

pub const CorsResponseHeaders = struct {
    status: u16 = 200,
    allow_origin: ?[]const u8 = null,
    allow_credentials: ?[]const u8 = null,
    allow_methods: ?[]const u8 = null,
    allow_headers: ?[]const u8 = null,
    expose_headers: ?[]const u8 = null,
    max_age: ?[]const u8 = null,

    pub fn fromHeaderViews(status: u16, headers: []const http_wire.HeaderView) CorsResponseHeaders {
        var out: CorsResponseHeaders = .{ .status = status };
        for (headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, "access-control-allow-origin")) {
                out.allow_origin = h.value;
            } else if (std.ascii.eqlIgnoreCase(h.name, "access-control-allow-credentials")) {
                out.allow_credentials = h.value;
            } else if (std.ascii.eqlIgnoreCase(h.name, "access-control-allow-methods")) {
                out.allow_methods = h.value;
            } else if (std.ascii.eqlIgnoreCase(h.name, "access-control-allow-headers")) {
                out.allow_headers = h.value;
            } else if (std.ascii.eqlIgnoreCase(h.name, "access-control-expose-headers")) {
                out.expose_headers = h.value;
            } else if (std.ascii.eqlIgnoreCase(h.name, "access-control-max-age")) {
                out.max_age = h.value;
            }
        }
        return out;
    }
};

/// Fetch Standard §2.2.1 CORS-safelisted methods.
pub fn isCorsSafelistedMethod(method: []const u8) bool {
    return std.mem.eql(u8, method, "GET") or
        std.mem.eql(u8, method, "HEAD") or
        std.mem.eql(u8, method, "POST");
}

/// Fetch Standard §2.2.2 CORS-safelisted request headers.
pub fn isCorsSafelistedRequestHeader(name: []const u8, value: []const u8) bool {
    if (value.len > 128) return false;
    if (std.ascii.eqlIgnoreCase(name, "accept")) {
        return !containsCorsUnsafeRequestHeaderByte(value);
    }
    if (std.ascii.eqlIgnoreCase(name, "accept-language") or
        std.ascii.eqlIgnoreCase(name, "content-language"))
    {
        for (value) |ch| {
            const ok = std.ascii.isAlphanumeric(ch) or switch (ch) {
                ' ', '*', ',', '-', '.', ';', '=' => true,
                else => false,
            };
            if (!ok) return false;
        }
        return true;
    }
    if (std.ascii.eqlIgnoreCase(name, "content-type")) {
        if (containsCorsUnsafeRequestHeaderByte(value)) return false;
        const semi = std.mem.indexOfScalar(u8, value, ';') orelse value.len;
        const essence = std.mem.trim(u8, value[0..semi], " \t");
        return std.ascii.eqlIgnoreCase(essence, "application/x-www-form-urlencoded") or
            std.ascii.eqlIgnoreCase(essence, "multipart/form-data") or
            std.ascii.eqlIgnoreCase(essence, "text/plain");
    }
    return false;
}

fn containsCorsUnsafeRequestHeaderByte(s: []const u8) bool {
    for (s) |ch| {
        if (ch < 0x20 and ch != 0x09) return true;
        if (ch == 0x7f) return true;
        switch (ch) {
            '"', '(', ')', ':', '<', '>', '?', '@', '[', '\\', ']', '{', '}' => return true,
            else => {},
        }
    }
    return false;
}

/// Returns `true` when the request is cross-origin and requires a CORS OPTIONS preflight.
pub fn needsPreflight(req: CorsRequest) bool {
    if (std.ascii.eqlIgnoreCase(req.request_origin, req.target_origin)) return false;
    if (!isCorsSafelistedMethod(req.method)) return true;
    for (req.headers) |h| {
        if (!isCorsSafelistedRequestHeader(h.name, h.value)) return true;
    }
    return false;
}

/// Validates a CORS preflight (OPTIONS) response per Fetch Standard §4.9.
/// Returns the clamped `Access-Control-Max-Age` duration in seconds (0 if absent/invalid).
pub fn validatePreflightResponse(req: CorsRequest, resp: CorsResponseHeaders) CorsError!u64 {
    if (resp.status < 200 or resp.status > 299) return error.PreflightStatusNotOk;
    try validateOriginAndCredentials(req.request_origin, req.credentials_mode, resp);

    const allow_wildcard = req.credentials_mode != .include;

    // Validate Access-Control-Allow-Methods if method is not safelisted.
    if (!isCorsSafelistedMethod(req.method)) {
        const methods_hdr = resp.allow_methods orelse return error.MethodNotAllowed;
        if (!headerListContainsExact(methods_hdr, req.method, allow_wildcard)) {
            return error.MethodNotAllowed;
        }
    }

    // Validate Access-Control-Allow-Headers for every non-safelisted request header.
    for (req.headers) |h| {
        if (isCorsSafelistedRequestHeader(h.name, h.value)) continue;
        const headers_hdr = resp.allow_headers orelse return error.HeaderNotAllowed;
        // Per Fetch Standard, `Authorization` is never matched by `*`.
        const wildcard_ok = allow_wildcard and !std.ascii.eqlIgnoreCase(h.name, "authorization");
        if (!headerListContainsIgnoreCase(headers_hdr, h.name, wildcard_ok)) {
            return error.HeaderNotAllowed;
        }
    }

    if (resp.max_age) |ma_raw| {
        const trimmed = std.mem.trim(u8, ma_raw, " \t");
        if (trimmed.len > 0) {
            const parsed = std.fmt.parseInt(u64, trimmed, 10) catch return 0;
            return @min(parsed, max_preflight_max_age_sec);
        }
    }
    return 0;
}

/// Validates CORS headers on an actual cross-origin response.
pub fn validateActualResponse(req: CorsRequest, resp: CorsResponseHeaders) CorsError!void {
    if (std.ascii.eqlIgnoreCase(req.request_origin, req.target_origin)) return;
    try validateOriginAndCredentials(req.request_origin, req.credentials_mode, resp);
}

fn validateOriginAndCredentials(
    request_origin: []const u8,
    credentials_mode: CredentialsMode,
    resp: CorsResponseHeaders,
) CorsError!void {
    if (request_origin.len == 0) return error.InvalidOrigin;
    const acao_raw = resp.allow_origin orelse return error.OriginNotAllowed;
    const acao = std.mem.trim(u8, acao_raw, " \t");
    if (acao.len == 0) return error.OriginNotAllowed;

    if (std.mem.eql(u8, acao, "*")) {
        if (credentials_mode == .include) return error.WildcardWithCredentials;
        return;
    }

    if (!std.mem.eql(u8, acao, request_origin)) {
        return error.OriginNotAllowed;
    }

    if (credentials_mode == .include) {
        const acac = resp.allow_credentials orelse return error.CredentialsNotAllowed;
        // Fetch Standard requires exact lowercase "true".
        if (!std.mem.eql(u8, std.mem.trim(u8, acac, " \t"), "true")) {
            return error.CredentialsNotAllowed;
        }
    }
}

/// Returns `true` if a response header may be exposed to cross-origin JS callers.
pub fn isExposedResponseHeader(
    name: []const u8,
    expose_headers_header: ?[]const u8,
    credentials_mode: CredentialsMode,
) bool {
    // Forbidden response headers are never exposed.
    if (std.ascii.eqlIgnoreCase(name, "set-cookie") or
        std.ascii.eqlIgnoreCase(name, "set-cookie2"))
    {
        return false;
    }

    // Fetch Standard CORS-safelisted response-header names.
    if (std.ascii.eqlIgnoreCase(name, "cache-control") or
        std.ascii.eqlIgnoreCase(name, "content-language") or
        std.ascii.eqlIgnoreCase(name, "content-length") or
        std.ascii.eqlIgnoreCase(name, "content-type") or
        std.ascii.eqlIgnoreCase(name, "expires") or
        std.ascii.eqlIgnoreCase(name, "last-modified") or
        std.ascii.eqlIgnoreCase(name, "pragma"))
    {
        return true;
    }

    const expose = expose_headers_header orelse return false;
    return headerListContainsIgnoreCase(expose, name, credentials_mode != .include);
}

fn headerListContainsExact(list_raw: []const u8, target: []const u8, allow_wildcard: bool) bool {
    var it = std.mem.splitScalar(u8, list_raw, ',');
    while (it.next()) |item_raw| {
        const item = std.mem.trim(u8, item_raw, " \t");
        if (item.len == 0) continue;
        if (allow_wildcard and std.mem.eql(u8, item, "*")) return true;
        if (std.mem.eql(u8, item, target)) return true;
    }
    return false;
}

fn headerListContainsIgnoreCase(list_raw: []const u8, target: []const u8, allow_wildcard: bool) bool {
    var it = std.mem.splitScalar(u8, list_raw, ',');
    while (it.next()) |item_raw| {
        const item = std.mem.trim(u8, item_raw, " \t");
        if (item.len == 0) continue;
        if (allow_wildcard and std.mem.eql(u8, item, "*")) return true;
        if (std.ascii.eqlIgnoreCase(item, target)) return true;
    }
    return false;
}

/// Bounded in-memory CORS preflight cache (zero heap allocations, LRU eviction).
pub const PreflightCache = struct {
    const Entry = struct {
        in_use: bool = false,
        origin_buf: [max_origin_bytes]u8 = @splat(0),
        origin_len: usize = 0,
        url_buf: [max_url_bytes]u8 = @splat(0),
        url_len: usize = 0,
        credentials: bool = false,
        methods_buf: [max_list_bytes]u8 = @splat(0),
        methods_len: usize = 0,
        headers_buf: [max_list_bytes]u8 = @splat(0),
        headers_len: usize = 0,
        expires_at_sec: i64 = 0,
        last_used_tick: u64 = 0,
    };

    entries: [max_preflight_cache_entries]Entry = @splat(.{}),
    count: usize = 0,
    tick: u64 = 0,

    pub fn store(
        self: *PreflightCache,
        origin: []const u8,
        url: []const u8,
        credentials: bool,
        allow_methods: []const u8,
        allow_headers: []const u8,
        max_age_sec: u64,
        now_sec: i64,
    ) void {
        if (max_age_sec == 0) return;
        if (origin.len == 0 or origin.len > max_origin_bytes) return;
        if (url.len == 0 or url.len > max_url_bytes) return;
        if (allow_methods.len > max_list_bytes or allow_headers.len > max_list_bytes) return;

        const clamped: i64 = @intCast(@min(max_age_sec, max_preflight_max_age_sec));
        const expires = std.math.add(i64, now_sec, clamped) catch std.math.maxInt(i64);

        // Replace existing entry or pick empty/LRU slot.
        var target_idx: ?usize = null;
        var empty_idx: ?usize = null;
        var lru_idx: usize = 0;
        var lru_tick: u64 = std.math.maxInt(u64);

        for (&self.entries, 0..) |*e, i| {
            if (!e.in_use) {
                if (empty_idx == null) empty_idx = i;
                continue;
            }
            if (e.credentials == credentials and
                std.mem.eql(u8, e.origin_buf[0..e.origin_len], origin) and
                std.mem.eql(u8, e.url_buf[0..e.url_len], url))
            {
                target_idx = i;
                break;
            }
            if (e.last_used_tick < lru_tick) {
                lru_tick = e.last_used_tick;
                lru_idx = i;
            }
        }

        const idx = target_idx orelse empty_idx orelse lru_idx;
        const was_used = self.entries[idx].in_use;
        var entry: Entry = .{
            .in_use = true,
            .credentials = credentials,
            .expires_at_sec = expires,
        };
        @memcpy(entry.origin_buf[0..origin.len], origin);
        entry.origin_len = origin.len;
        @memcpy(entry.url_buf[0..url.len], url);
        entry.url_len = url.len;
        @memcpy(entry.methods_buf[0..allow_methods.len], allow_methods);
        entry.methods_len = allow_methods.len;
        @memcpy(entry.headers_buf[0..allow_headers.len], allow_headers);
        entry.headers_len = allow_headers.len;

        self.tick += 1;
        entry.last_used_tick = self.tick;
        self.entries[idx] = entry;
        if (!was_used) self.count += 1;
        assert(self.count <= max_preflight_cache_entries);
    }

    pub fn allows(
        self: *PreflightCache,
        req: CorsRequest,
        url: []const u8,
        now_sec: i64,
    ) bool {
        const creds = req.credentials_mode == .include;
        const allow_wildcard = !creds;
        for (&self.entries) |*e| {
            if (!e.in_use) continue;
            if (now_sec >= e.expires_at_sec) {
                e.in_use = false;
                self.count -= 1;
                continue;
            }
            if (e.credentials != creds) continue;
            if (!std.mem.eql(u8, e.origin_buf[0..e.origin_len], req.request_origin)) continue;
            if (!std.mem.eql(u8, e.url_buf[0..e.url_len], url)) continue;

            if (!isCorsSafelistedMethod(req.method) and
                !headerListContainsExact(e.methods_buf[0..e.methods_len], req.method, allow_wildcard))
            {
                return false;
            }
            for (req.headers) |h| {
                if (isCorsSafelistedRequestHeader(h.name, h.value)) continue;
                const wc = allow_wildcard and !std.ascii.eqlIgnoreCase(h.name, "authorization");
                if (!headerListContainsIgnoreCase(e.headers_buf[0..e.headers_len], h.name, wc)) {
                    return false;
                }
            }
            self.tick += 1;
            e.last_used_tick = self.tick;
            return true;
        }
        return false;
    }
};

test "cors preflight detection validation and cache enforcement" {
    const simple_req: CorsRequest = .{
        .request_origin = "https://app.example",
        .target_origin = "https://api.example",
        .method = "GET",
        .headers = &.{.{ .name = "Accept", .value = "application/json" }},
    };
    try std.testing.expect(!needsPreflight(simple_req));

    const custom_req: CorsRequest = .{
        .request_origin = "https://app.example",
        .target_origin = "https://api.example",
        .method = "PUT",
        .headers = &.{.{ .name = "Authorization", .value = "Bearer tok" }},
        .credentials_mode = .include,
    };
    try std.testing.expect(needsPreflight(custom_req));

    // Wildcard ACAO forbidden with credentials
    try std.testing.expectError(
        error.WildcardWithCredentials,
        validatePreflightResponse(custom_req, .{
            .status = 204,
            .allow_origin = "*",
            .allow_credentials = "true",
            .allow_methods = "PUT",
            .allow_headers = "Authorization",
        }),
    );

    // Exact match + credentials succeeds
    const max_age = try validatePreflightResponse(custom_req, .{
        .status = 204,
        .allow_origin = "https://app.example",
        .allow_credentials = "true",
        .allow_methods = "GET, PUT",
        .allow_headers = "Content-Type, Authorization",
        .max_age = "600",
    });
    try std.testing.expectEqual(@as(u64, 600), max_age);

    var pc: PreflightCache = .{};
    pc.store("https://app.example", "https://api.example/items", true, "GET, PUT", "Authorization", 600, 1000);
    try std.testing.expect(pc.allows(custom_req, "https://api.example/items", 1500));
    try std.testing.expect(!pc.allows(custom_req, "https://api.example/items", 1600));

    // Set-Cookie is never exposed even with wildcard
    try std.testing.expect(!isExposedResponseHeader("Set-Cookie", "*", .omit));
    try std.testing.expect(isExposedResponseHeader("X-Request-Id", "X-Request-Id", .include));
    try std.testing.expect(!isExposedResponseHeader("X-Request-Id", "*", .include));
}
