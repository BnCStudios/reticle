//! The HTTP cache around one hop: answers from it, and answers for it.

const std = @import("std");
const net = @import("net");
const hop_mod = @import("hop.zig");
const RequestOptions = @import("request.zig").RequestOptions;
const Response = @import("request.zig").Response;
const Method = @import("request.zig").Method;
const request_url = @import("request_url.zig");
const ParsedUrl = request_url.ParsedUrl;

const cache_mod = net.cache;

/// What the cache knows one hop by. Its text lies in the value itself.
pub const Slot = struct {
    cache: *cache_mod.HttpCache,
    origin_buf: [cache_mod.max_origin_bytes]u8 = undefined,
    origin_len: usize = 0,
    url_buf: [request_url.max_url_bytes]u8 = undefined,
    url_len: usize = 0,
    etag_buf: [cache_mod.max_etag_bytes]u8 = undefined,
    vary: cache_mod.VaryRequestHeaders,
    now_sec: i64,

    pub fn init(cache: *cache_mod.HttpCache, url: *const ParsedUrl, opts: *const RequestOptions, now_sec: i64) ?Slot {
        var slot: Slot = .{
            .cache = cache,
            .now_sec = now_sec,
            .vary = .{
                .accept_encoding = hop_mod.acceptEncoding(url.scheme),
                .accept_language = opts.accept_language orelse "",
                .origin = opts.origin_header orelse "",
                .user_agent = opts.user_agent,
                .accept = "",
            },
        };
        slot.origin_len = (url.formatOrigin(&slot.origin_buf) catch return null).len;
        slot.url_len = (url.formatCanonicalUrl(&slot.url_buf) catch return null).len;
        return slot;
    }

    fn origin(self: *const Slot) []const u8 {
        return self.origin_buf[0..self.origin_len];
    }

    fn canonicalUrl(self: *const Slot) []const u8 {
        return self.url_buf[0..self.url_len];
    }

    pub fn invalidate(self: *const Slot) void {
        self.cache.invalidate(self.origin(), self.canonicalUrl());
    }

    pub const Found = union(enum) {
        fresh: Response,
        /// Ask the server whether the entry with this tag still holds.
        stale: []const u8,
        miss,
    };

    pub fn find(self: *Slot, gpa: std.mem.Allocator, url: *const ParsedUrl, method: Method) !Found {
        return switch (self.cache.lookup(self.origin(), self.canonicalUrl(), self.vary, self.now_sec)) {
            .fresh => |entry| .{ .fresh = try respond(gpa, url, method, entry) },
            .stale_revalidate => |entry| blk: {
                if (entry.etag_len == 0) break :blk .miss;
                @memcpy(self.etag_buf[0..entry.etag_len], entry.etag());
                break :blk .{ .stale = self.etag_buf[0..entry.etag_len] };
            },
            .miss => .miss,
        };
    }

    /// The kept response, brought up to date with a 304. Null when it is gone.
    pub fn revalidate(self: *const Slot, gpa: std.mem.Allocator, url: *const ParsedUrl, method: Method, answer: *const hop_mod.Answer) !?Response {
        const headers = &answer.headers;
        var vary_buf: [cache_mod.max_vary_header_bytes]u8 = undefined;
        const merged = self.cache.applyNotModified(.{
            .origin = self.origin(),
            .canonical_url = self.canonicalUrl(),
            .vary_req = self.vary,
            .has_cache_control = headers.get("cache-control") != null,
            .cache_control = headers.cacheControl(),
            .etag = headers.etag(),
            .has_content_type = headers.get("content-type") != null,
            .content_type = .parse(headers.last("content-type") orelse ""),
            .has_vary = headers.get("vary") != null,
            .vary_header = headers.vary(&vary_buf),
            .now_sec = self.now_sec,
        }) orelse return null;
        // The cache has no room for the policy, so a later hit would lose it. The entry
        // is fresh again already, so it has to go even when a copy below fails.
        defer if (hasPolicy(answer)) self.invalidate();
        const csp = try headers.securityPolicy(gpa);
        errdefer if (csp) |text| gpa.free(text);
        var response = try respond(gpa, url, method, merged);
        response.revalidated = true;
        response.content_security_policy = csp;
        return response;
    }

    /// Keeps a response that may be kept. One with a security policy is not,
    /// because a cache entry has no room for it.
    pub fn store(self: *const Slot, answer: *const hop_mod.Answer) void {
        const headers = &answer.headers;
        if (hasPolicy(answer)) return self.invalidate();
        var vary_buf: [cache_mod.max_vary_header_bytes]u8 = undefined;
        // A cache that is out of memory only costs time.
        _ = self.cache.store(.{
            .origin = self.origin(),
            .canonical_url = self.canonicalUrl(),
            .status = answer.status,
            .content_type = .parse(headers.last("content-type") orelse ""),
            .cache_control = headers.cacheControl(),
            .etag = headers.etag(),
            .vary_header = headers.vary(&vary_buf),
            .vary_req = self.vary,
            .body = answer.body,
            .now_sec = self.now_sec,
        }) catch {};
    }
};

fn hasPolicy(answer: *const hop_mod.Answer) bool {
    var all = answer.headers.each("content-security-policy");
    while (all.next()) |value| if (value.len != 0) return true;
    return false;
}

fn respond(gpa: std.mem.Allocator, url: *const ParsedUrl, method: Method, entry: anytype) !Response {
    var response: Response = .{
        .status = entry.status,
        .final_url = url.*,
        .content_type = entry.content_type,
        .from_cache = true,
        .body = try gpa.dupe(u8, if (method == .HEAD) "" else entry.body),
        .allocator = gpa,
    };
    @memcpy(response.etag_buf[0..entry.etag_len], entry.etag());
    response.etag_len = entry.etag_len;
    return response;
}
