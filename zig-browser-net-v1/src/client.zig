const std = @import("std");
const builtin = @import("builtin");
const policy = @import("policy.zig");
const decode = @import("decode.zig");
const cookies = @import("cookies.zig");
const url_mod = @import("url.zig");
const cache_mod = @import("cache.zig");
const request_url = @import("request_url.zig");
const request = @import("request.zig");
const connection = @import("connection.zig");
const http1_exchange = @import("http1_exchange.zig");

const assert = std.debug.assert;
pub const max_url_bytes = request_url.max_url_bytes;
pub const ParsedUrl = request_url.ParsedUrl;
pub const max_response_bytes_default = request.max_response_bytes_default;
const max_redirects_cap = request.max_redirects_cap;
pub const Method = request.Method;
pub const RequestOptions = request.RequestOptions;
pub const evaluateRedirectTransition = request.evaluateRedirectTransition;
pub const Response = request.Response;
const fetchSingleHopWithDeadline = connection.fetchSingleHopWithDeadline;

fn buildVaryReq(opts: RequestOptions) cache_mod.VaryRequestHeaders {
    return .{
        .accept_encoding = "gzip, deflate",
        .accept_language = opts.accept_language orelse "",
        .origin = opts.origin_header orelse "",
        .user_agent = opts.user_agent,
        .accept = "",
    };
}

fn containsCrLf(s: []const u8) bool {
    for (s) |ch| {
        if (ch == '\r' or ch == '\n') return true;
    }
    return false;
}

pub fn fetch(
    allocator: std.mem.Allocator,
    io: std.Io,
    url_raw: []const u8,
    opts: RequestOptions,
) !Response {
    assert(opts.max_redirects <= max_redirects_cap);
    assert(opts.max_response_bytes > 0);
    assert(opts.max_header_bytes >= 1024);

    if (opts.timeout_ms == 0) return error.Timeout;
    if (opts.referer) |r| if (containsCrLf(r)) return error.InvalidHeaderValue;
    if (opts.accept_language) |al| if (containsCrLf(al)) return error.InvalidHeaderValue;
    if (opts.origin_header) |oh| if (containsCrLf(oh)) return error.InvalidHeaderValue;
    if (opts.authorization) |auth| if (containsCrLf(auth)) return error.InvalidHeaderValue;
    if (opts.proxy_authorization) |pauth| if (containsCrLf(pauth)) return error.InvalidHeaderValue;

    var current_url = try ParsedUrl.parse(url_raw);
    var current_method = opts.method;
    var current_body = opts.body;
    var current_ct = opts.content_type;
    var current_referer_buf: [max_url_bytes]u8 = undefined;
    var current_referer: ?[]const u8 = opts.referer;
    var current_auth: ?[]const u8 = opts.authorization;
    var current_proxy_auth: ?[]const u8 = opts.proxy_authorization;
    var send_cookies = true;
    const origin_host_init = current_url;

    var visited_urls: [max_redirects_cap + 1][max_url_bytes]u8 = undefined;
    var visited_lens: [max_redirects_cap + 1]usize = @splat(0);
    var visited_count: usize = 0;
    if (current_url.formatCanonicalUrl(&visited_urls[0])) |first_canon| {
        visited_lens[0] = first_canon.len;
        visited_count = 1;
    } else |_| {}

    const start_awake = std.Io.Clock.awake.now(io);
    const deadline_awake = start_awake.addDuration(std.Io.Duration.fromMilliseconds(@intCast(opts.timeout_ms)));

    var redirects: u8 = 0;
    while (true) {
        const now_awake = std.Io.Clock.awake.now(io);
        const rem_dur = now_awake.durationTo(deadline_awake);
        if (rem_dur.nanoseconds <= 0) return error.Timeout;

        const effective_now_sec: i64 = opts.now_sec orelse std.Io.Clock.real.now(io).toSeconds();
        const is_same_site = std.ascii.eqlIgnoreCase(current_url.host(), origin_host_init.host());

        var origin_buf: [cache_mod.max_origin_bytes]u8 = undefined;
        var canon_buf: [max_url_bytes]u8 = undefined;
        const vary_req = buildVaryReq(opts);

        var if_none_match_buf: [cache_mod.max_etag_bytes]u8 = undefined;
        var if_none_match: ?[]const u8 = null;

        // Consult opt-in HTTP cache on GET/HEAD; invalidate on unsafe methods (RFC 9111 §4.4).
        if (opts.cache) |http_cache| {
            const orig_slice = current_url.formatOrigin(&origin_buf) catch "";
            const canon_slice = current_url.formatCanonicalUrl(&canon_buf) catch "";
            if (orig_slice.len > 0 and canon_slice.len > 0) {
                if (!current_method.isSafe()) {
                    http_cache.invalidate(orig_slice, canon_slice);
                } else {
                    switch (http_cache.lookup(orig_slice, canon_slice, vary_req, effective_now_sec)) {
                        .fresh => |entry| {
                            const body_copy: []u8 = if (current_method == .HEAD or entry.body.len == 0) &.{} else blk: {
                                const c = try allocator.alloc(u8, entry.body.len);
                                @memcpy(c, entry.body);
                                break :blk c;
                            };
                            var resp: Response = .{
                                .status = entry.status,
                                .redirects_followed = redirects,
                                .final_url = current_url,
                                .content_type = entry.content_type,
                                .content_encoding = .identity,
                                .was_chunked = false,
                                .from_cache = true,
                                .revalidated = false,
                                .body = body_copy,
                                .allocator = allocator,
                            };
                            @memcpy(resp.etag_buf[0..entry.etag_len], entry.etag());
                            resp.etag_len = entry.etag_len;
                            return resp;
                        },
                        .stale_revalidate => |entry| {
                            if (entry.etag_len > 0 and entry.etag_len <= if_none_match_buf.len) {
                                @memcpy(if_none_match_buf[0..entry.etag_len], entry.etag());
                                if_none_match = if_none_match_buf[0..entry.etag_len];
                            }
                        },
                        .miss => {},
                    }
                }
            }
        }

        const hop = try fetchSingleHopWithDeadline(
            allocator,
            io,
            &current_url,
            current_method,
            current_body,
            current_ct,
            current_referer,
            current_auth,
            current_proxy_auth,
            send_cookies,
            if_none_match,
            is_same_site,
            effective_now_sec,
            deadline_awake,
            rem_dur,
            opts,
        );

        if (isRedirectStatus(hop.status) and hop.location_len > 0) {
            hop.deinit(allocator);
            if (redirects >= opts.max_redirects) return error.TooManyRedirects;
            const transition = try evaluateRedirectTransition(
                &current_url,
                hop.status,
                hop.location[0..hop.location_len],
                current_method,
                opts.block_scheme_downgrade,
            );
            const next_url = transition.next_url;

            // Detect redirect loops (revisiting an earlier canonical URL in the chain).
            var next_canon_buf: [max_url_bytes]u8 = undefined;
            if (next_url.formatCanonicalUrl(&next_canon_buf)) |next_canon| {
                for (0..visited_count) |vi| {
                    if (std.mem.eql(u8, visited_urls[vi][0..visited_lens[vi]], next_canon)) {
                        return error.RedirectLoop;
                    }
                }
                if (visited_count < visited_urls.len) {
                    @memcpy(visited_urls[visited_count][0..next_canon.len], next_canon);
                    visited_lens[visited_count] = next_canon.len;
                    visited_count += 1;
                }
            } else |_| {}

            // Strip Authorization, Proxy-Authorization, and cross-origin cookies on origin change.
            if (transition.strip_authorization) {
                current_auth = null;
                current_proxy_auth = null;
            }
            if (transition.strip_cookie) {
                send_cookies = false;
            }

            // Downgrade or strip Referer on redirect per strict-origin-when-cross-origin.
            if (current_referer) |ref_str| {
                if (url_mod.Url.parse(ref_str)) |ref_u| {
                    var next_href_buf: [max_url_bytes]u8 = undefined;
                    if (next_url.formatCanonicalUrl(&next_href_buf)) |nh| {
                        if (url_mod.Url.parse(nh)) |next_u| {
                            if (url_mod.computeReferer(&ref_u, &next_u, &current_referer_buf)) |maybe_ref| {
                                current_referer = maybe_ref;
                            } else |_| {
                                current_referer = null;
                            }
                        } else |_| {
                            current_referer = null;
                        }
                    } else |_| {
                        current_referer = null;
                    }
                } else |_| {
                    current_referer = null;
                }
            }

            current_method = transition.next_method;
            if (!transition.keep_body) {
                current_body = "";
                current_ct = null;
            }

            current_url = next_url;
            redirects += 1;
            continue;
        }

        // Handle 304 Not Modified conditional revalidation merge against cache.
        if (hop.status == 304 and if_none_match != null and opts.cache != null) {
            const http_cache = opts.cache.?;
            const orig_slice = current_url.formatOrigin(&origin_buf) catch "";
            const canon_slice = current_url.formatCanonicalUrl(&canon_buf) catch "";
            if (orig_slice.len > 0 and canon_slice.len > 0) {
                if (http_cache.applyNotModified(.{
                    .origin = orig_slice,
                    .canonical_url = canon_slice,
                    .vary_req = vary_req,
                    .has_cache_control = hop.has_cache_control,
                    .cache_control = hop.cache_control,
                    .etag = hop.etag[0..hop.etag_len],
                    .has_content_type = hop.has_content_type,
                    .content_type = hop.content_type,
                    .has_vary = hop.has_vary,
                    .vary_header = hop.vary[0..hop.vary_len],
                    .now_sec = effective_now_sec,
                })) |merged| {
                    if (hop.body.len > 0) allocator.free(hop.body);
                    // The cache has no room for the policy, so a later hit would lose it. The entry
                    // is fresh again already, so it has to go even when the copy below fails.
                    defer if (hop.content_security_policy != null) http_cache.invalidate(orig_slice, canon_slice);
                    errdefer if (hop.content_security_policy) |csp| allocator.free(csp);
                    const body_copy: []u8 = if (current_method == .HEAD or merged.body.len == 0) &.{} else blk: {
                        const c = try allocator.alloc(u8, merged.body.len);
                        @memcpy(c, merged.body);
                        break :blk c;
                    };
                    var resp: Response = .{
                        .status = merged.status,
                        .redirects_followed = redirects,
                        .final_url = current_url,
                        .content_type = merged.content_type,
                        .content_encoding = .identity,
                        .was_chunked = false,
                        .from_cache = true,
                        .revalidated = true,
                        .content_security_policy = hop.content_security_policy,
                        .body = body_copy,
                        .allocator = allocator,
                    };
                    @memcpy(resp.etag_buf[0..merged.etag_len], merged.etag());
                    resp.etag_len = merged.etag_len;
                    return resp;
                }
            }
        }

        // Populate cache on cacheable GET responses (or invalidate on no-store). A cache entry
        // has no room for a security policy, so a response with one is not kept.
        if (opts.cache) |http_cache| {
            if (current_method == .GET) {
                const orig_slice = current_url.formatOrigin(&origin_buf) catch "";
                const canon_slice = current_url.formatCanonicalUrl(&canon_buf) catch "";
                if (hop.content_security_policy != null) {
                    http_cache.invalidate(orig_slice, canon_slice);
                } else if (orig_slice.len > 0 and canon_slice.len > 0) {
                    _ = http_cache.store(.{
                        .origin = orig_slice,
                        .canonical_url = canon_slice,
                        .status = hop.status,
                        .content_type = hop.content_type,
                        .cache_control = hop.cache_control,
                        .etag = hop.etag[0..hop.etag_len],
                        .vary_header = hop.vary[0..hop.vary_len],
                        .vary_req = vary_req,
                        .body = hop.body,
                        .now_sec = effective_now_sec,
                    }) catch {};
                }
            }
        }

        var resp: Response = .{
            .status = hop.status,
            .redirects_followed = redirects,
            .final_url = current_url,
            .content_type = hop.content_type,
            .content_encoding = hop.content_encoding,
            .was_chunked = hop.was_chunked,
            .from_cache = false,
            .revalidated = false,
            .content_security_policy = hop.content_security_policy,
            .body = hop.body,
            .allocator = allocator,
        };
        @memcpy(resp.etag_buf[0..hop.etag_len], hop.etag[0..hop.etag_len]);
        resp.etag_len = hop.etag_len;
        return resp;
    }
}

fn isRedirectStatus(status: u16) bool {
    return status == 301 or status == 302 or status == 303 or status == 307 or status == 308;
}

comptime {
    if (builtin.is_test) _ = @import("client_tests.zig");
}
