const std = @import("std");
const policy = @import("policy.zig");
const decode = @import("decode.zig");
const cookies = @import("cookies.zig");
const cache_mod = @import("cache.zig");
const request_url = @import("request_url.zig");

const ParsedUrl = request_url.ParsedUrl;

pub const max_header_bytes_default: usize = 16 * 1024;
pub const max_response_bytes_default: usize = 512 * 1024;
pub const max_redirects_cap: u8 = 10;

pub const Method = enum {
    GET,
    HEAD,
    POST,
    PUT,
    DELETE,

    pub fn name(self: Method) []const u8 {
        return @tagName(self);
    }

    pub fn isSafe(self: Method) bool {
        return self == .GET or self == .HEAD;
    }
};

pub const RequestOptions = struct {
    /// Fail-closed default: loopback_only. Caller must explicitly opt into .public_web.
    policy: policy.Policy = .loopback_only,
    method: Method = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
    max_redirects: u8 = 5,
    max_response_bytes: usize = max_response_bytes_default,
    max_header_bytes: usize = max_header_bytes_default,
    timeout_ms: u32 = 10_000,
    cookies: ?*cookies.CookieJar = null,
    /// Optional bounded in-memory HTTP cache for GET/HEAD caching & ETag/304 revalidation.
    cache: ?*cache_mod.HttpCache = null,
    user_agent: []const u8 = "zig-browser-net/0.1",
    /// Optional Referer header value (stripped automatically on HTTPS->HTTP redirect downgrade).
    referer: ?[]const u8 = null,
    /// Optional Accept-Language header value (also tracked for Vary matching).
    accept_language: ?[]const u8 = null,
    /// Optional Origin header value (also tracked for Vary matching).
    origin_header: ?[]const u8 = null,
    /// Optional Authorization header value (stripped automatically on cross-origin redirect).
    authorization: ?[]const u8 = null,
    /// Optional Proxy-Authorization header value (stripped automatically on cross-origin redirect).
    proxy_authorization: ?[]const u8 = null,
    /// When true, blocks HTTPS -> HTTP redirects with `error.SchemeDowngradeBlocked`.
    block_scheme_downgrade: bool = false,
    /// When true, rejects responses that send both `Transfer-Encoding` and `Content-Length`.
    strict_framing: bool = false,
    /// Maximum number of response headers accepted per hop.
    max_header_count: usize = 128,
    /// Optional anti-zip-bomb decompression ratio cap (0 disables ratio check, keeping max_response_bytes cap).
    max_decompression_ratio: usize = 0,
    /// Optional explicit wall-clock seconds override for deterministic callers.
    /// When null (default), reads `std.Io.Clock.real.now(io).toSeconds()` per hop.
    now_sec: ?i64 = null,
    tls_ca_bundle: ?*std.crypto.Certificate.Bundle = null,
};

pub const RedirectTransition = struct {
    next_url: ParsedUrl,
    next_method: Method,
    keep_body: bool,
    cross_origin: bool,
    strip_authorization: bool,
    strip_cookie: bool,
};

/// Evaluates a single HTTP redirect transition with RFC 9110 method/body rules,
/// scheme-downgrade protection, and cross-origin credential stripping.
pub fn evaluateRedirectTransition(
    current_url: *const ParsedUrl,
    status: u16,
    location: []const u8,
    current_method: Method,
    block_scheme_downgrade: bool,
) !RedirectTransition {
    const next_url = try ParsedUrl.resolveLocation(current_url, location);
    if (block_scheme_downgrade and current_url.scheme == .https and next_url.scheme == .http) {
        return error.SchemeDowngradeBlocked;
    }

    const cross_origin = !current_url.sameOrigin(&next_url);
    var next_method = current_method;
    var keep_body = true;

    switch (status) {
        301, 302 => {
            if (current_method == .POST) {
                next_method = .GET;
                keep_body = false;
            }
        },
        303 => {
            if (current_method != .GET and current_method != .HEAD) {
                next_method = .GET;
                keep_body = false;
            }
        },
        307, 308 => {},
        else => {},
    }

    return .{
        .next_url = next_url,
        .next_method = next_method,
        .keep_body = keep_body,
        .cross_origin = cross_origin,
        .strip_authorization = cross_origin,
        .strip_cookie = cross_origin,
    };
}

pub const Response = struct {
    status: u16 = 0,
    redirects_followed: u8 = 0,
    final_url: ParsedUrl = .{},
    content_type: decode.ContentType = .{},
    content_encoding: decode.ContentEncoding = .identity,
    was_chunked: bool = false,
    from_cache: bool = false,
    revalidated: bool = false,
    etag_buf: [cache_mod.max_etag_bytes]u8 = @splat(0),
    etag_len: usize = 0,
    /// The enforced `Content-Security-Policy`, or null. Repeated headers are joined with ", ",
    /// so a comma separates policies that all apply.
    content_security_policy: ?[]u8 = null,
    body: []u8 = &.{},
    allocator: std.mem.Allocator,

    pub fn etag(self: *const Response) []const u8 {
        return self.etag_buf[0..self.etag_len];
    }

    pub fn deinit(self: *Response) void {
        if (self.content_security_policy) |csp| {
            self.allocator.free(csp);
            self.content_security_policy = null;
        }
        if (self.body.len > 0) {
            self.allocator.free(self.body);
            self.body = &.{};
        }
    }
};
