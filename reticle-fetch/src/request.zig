//! What a caller asks for and what it gets.

const std = @import("std");
const net = @import("net");
const storage = @import("storage");
const Network = @import("network.zig").Network;
const HeaderBlock = @import("headers.zig").HeaderBlock;
const Header = @import("headers.zig").Header;
const Approval = @import("redirect.zig").Approval;
const ParsedUrl = @import("request_url.zig").ParsedUrl;

/// The transport reads no larger head and no more headers than these.
pub const max_header_bytes_cap: usize = 16 * 1024;
pub const max_header_count_cap: usize = 128;
pub const max_response_bytes_default: usize = 512 * 1024;
pub const max_redirects_cap: u8 = 10;

pub const Method = enum {
    GET,
    HEAD,
    POST,
    PUT,
    DELETE,
    PATCH,
    OPTIONS,

    pub fn name(self: Method) []const u8 {
        return @tagName(self);
    }

    pub fn isSafe(self: Method) bool {
        return self == .GET or self == .HEAD or self == .OPTIONS;
    }
};

pub const RequestOptions = struct {
    /// Fail-closed default: loopback_only. Caller must explicitly opt into .public_web.
    policy: net.policy.Policy = .loopback_only,
    /// Trusted roots and idle connections to share with other requests.
    network: ?*Network = null,
    method: Method = .GET,
    body: []const u8 = "",
    content_type: ?[]const u8 = null,
    /// Sent as they are, after those that the other options make. `Host`,
    /// `Connection`, `Content-Length` and `Transfer-Encoding` are refused.
    headers: []const Header = &.{},
    max_redirects: u8 = 5,
    /// Whether an answer that redirects is the response, for a caller that decides on every step itself.
    keep_redirects: bool = false,
    /// Asked before each redirect is followed.
    approve_redirect: ?Approval = null,
    /// Largest body, before and after its content coding is removed.
    max_response_bytes: usize = max_response_bytes_default,
    /// Where bodies go that do not belong into memory.
    body_target: ?BodyTarget = null,
    max_header_bytes: usize = max_header_bytes_cap,
    /// Bounds the whole request with all its redirects.
    timeout_ms: u32 = 10_000,
    /// Bounds name lookup, TCP connect and TLS handshake of each hop. Zero sets no limit of its own, here and below.
    connect_timeout_ms: u32 = 0,
    /// Longest wait for the peer to take or send the next bytes.
    idle_timeout_ms: u32 = 0,
    /// Gives the cookies of every hop and takes those of every answer.
    cookies: ?*storage.CookieJar = null,
    /// Optional bounded in-memory HTTP cache for GET/HEAD caching & ETag/304 revalidation.
    cache: ?*net.cache.HttpCache = null,
    user_agent: []const u8 = "reticle-net/0.1",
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
    max_header_count: usize = max_header_count_cap,
    /// Optional anti-zip-bomb decompression ratio cap (0 disables ratio check, keeping max_response_bytes cap).
    max_decompression_ratio: u32 = 0,
    /// Optional explicit wall-clock seconds override for deterministic callers.
    /// When null (default), reads `std.Io.Clock.real.now(io).toSeconds()` per hop.
    now_sec: ?i64 = null,
};

/// Asked for each answer once its head is there, on the thread of the request.
pub const BodyTarget = struct {
    ctx: *anyopaque,
    /// Null for an answer that keeps its body. A writer has to stay until the end of the request; nobody flushes it.
    choose: *const fn (ctx: *anyopaque, status: u16, headers: *const HeaderBlock) anyerror!?*std.Io.Writer,
    /// Largest body for a writer. `max_response_bytes` is for the others.
    max_bytes: usize,
};

/// What was removed from the body. `several` is a body with more than one coding.
pub const ContentEncoding = enum { identity, gzip, deflate, br, zstd, several };

pub const Response = struct {
    status: u16 = 0,
    redirects_followed: u8 = 0,
    final_url: ParsedUrl = .{},
    content_type: net.content_type.ContentType = .{},
    content_encoding: ContentEncoding = .identity,
    was_chunked: bool = false,
    from_cache: bool = false,
    revalidated: bool = false,
    etag_buf: [net.cache.max_etag_bytes]u8 = @splat(0),
    etag_len: usize = 0,
    /// The enforced `Content-Security-Policy`, or null. Repeated headers are joined with ", ",
    /// so a comma separates policies that all apply.
    content_security_policy: ?[]u8 = null,
    /// All headers of the answer, in its order. None come with an answer out of the cache.
    headers: HeaderBlock = .{},
    /// The address that answered. An answer out of the cache does not say.
    peer: ?std.Io.net.IpAddress = null,
    body: []u8 = &.{},
    allocator: std.mem.Allocator,

    pub fn etag(self: *const Response) []const u8 {
        return self.etag_buf[0..self.etag_len];
    }

    pub fn deinit(self: *Response) void {
        if (self.content_security_policy) |csp| self.allocator.free(csp);
        self.content_security_policy = null;
        self.headers.deinit(self.allocator);
        self.allocator.free(self.final_url.target);
        self.final_url.target = "";
        self.allocator.free(self.body);
        self.body = &.{};
    }
};
