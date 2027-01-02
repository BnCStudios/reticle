//! `fetch`: redirects, credentials and the cache around single hops.

const std = @import("std");
const net = @import("net");
const cached = @import("cached.zig");
const headers_mod = @import("headers.zig");
const hop_mod = @import("hop.zig");
const redirect = @import("redirect.zig");
const request = @import("request.zig");
const request_url = @import("request_url.zig");
const Network = @import("network.zig").Network;

const assert = std.debug.assert;
const ParsedUrl = request_url.ParsedUrl;
const RequestOptions = request.RequestOptions;
const Response = request.Response;

pub fn fetch(gpa: std.mem.Allocator, io: std.Io, url: []const u8, opts: RequestOptions) !Response {
    assert(opts.max_redirects <= request.max_redirects_cap);
    assert(opts.max_response_bytes > 0);
    assert(opts.max_header_bytes >= 1024);
    if (opts.timeout_ms == 0) return error.Timeout;
    // Checked once more for each hop. Here it comes before any other work.
    for ([_]?[]const u8{ opts.referer, opts.accept_language, opts.origin_header, opts.authorization, opts.proxy_authorization, opts.content_type, opts.user_agent }) |value| {
        if (!headers_mod.isValue(value orelse continue)) return error.InvalidHeaderValue;
    }
    for (opts.headers) |header| if (!headers_mod.isOwn(header)) return error.InvalidHeaderValue;

    var own: Network = .init(gpa);
    defer own.deinit(io);
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const arena = scratch.allocator();
    var chain: Chain = .{
        .arena = arena,
        .opts = &opts,
        .deadline = std.Io.Clock.awake.now(io).addDuration(.fromMilliseconds(opts.timeout_ms)),
        .url = try .parse(arena, url),
        .first = undefined,
        .method = opts.method,
        .body = opts.body,
        .content_type = opts.content_type,
        .referer = opts.referer,
        .authorization = opts.authorization,
        .proxy_authorization = opts.proxy_authorization,
    };
    chain.first = chain.url;
    var response = try chain.run(gpa, io, opts.network orelse &own);
    errdefer response.deinit();
    const target = try gpa.dupe(u8, chain.url.path());
    response.final_url = chain.url;
    response.final_url.target = target;
    return response;
}

/// A request and the redirects that it leads to.
const Chain = struct {
    arena: std.mem.Allocator,
    opts: *const RequestOptions,
    deadline: std.Io.Timestamp,
    /// Where the chain began.
    first: ParsedUrl,
    url: ParsedUrl,
    method: request.Method,
    body: []const u8,
    content_type: ?[]const u8,
    referer: ?[]const u8,
    referer_buf: [net.url.max_referer_bytes]u8 = undefined,
    authorization: ?[]const u8,
    proxy_authorization: ?[]const u8,
    send_cookies: bool = true,
    followed: u8 = 0,
    /// Every URL before the current one.
    visited: std.ArrayList(ParsedUrl) = .empty,

    fn run(self: *Chain, gpa: std.mem.Allocator, io: std.Io, network: *Network) !Response {
        while (true) {
            var answer = switch (try self.ask(gpa, io, network)) {
                .response => |response| return response,
                .redirect => |answer| answer,
            };
            defer answer.deinit(gpa);
            try self.follow(answer.status, answer.location().?);
        }
    }

    const Step = union(enum) { response: Response, redirect: hop_mod.Answer };

    fn ask(self: *Chain, gpa: std.mem.Allocator, io: std.Io, network: *Network) !Step {
        const opts = self.opts;
        const now_sec: i64 = opts.now_sec orelse std.Io.Clock.real.now(io).toSeconds();

        const canonical = try self.url.canonicalAlloc(gpa);
        defer gpa.free(canonical);
        var slot: ?cached.Slot = if (opts.cache) |cache| .init(cache, canonical, &self.url, opts, now_sec) else null;
        // The cache does not know what a caller's own headers ask for, such as a range.
        const may_use = opts.headers.len == 0;
        var if_none_match: ?[]const u8 = null;
        if (slot) |*known| if (!self.method.isSafe()) {
            known.invalidate();
        } else if (may_use and self.method != .OPTIONS) switch (try known.find(gpa, self.method)) {
            .fresh => |response| return .{ .response = self.numbered(response) },
            .stale => |tag| if_none_match = tag,
            .miss => {},
        };

        var answer = try hop_mod.run(gpa, io, network, canonical, &.{
            .url = &self.url,
            .method = self.method,
            .body = self.body,
            .content_type = self.content_type,
            .referer = self.referer,
            .authorization = self.authorization,
            .proxy_authorization = self.proxy_authorization,
            .if_none_match = if_none_match,
            .send_cookies = self.send_cookies,
            .is_same_site = std.ascii.eqlIgnoreCase(self.url.host(), self.first.host()),
            .now_sec = now_sec,
            .deadline = self.deadline,
        }, opts);
        errdefer answer.deinit(gpa);

        if (!opts.keep_redirects and redirect.isRedirectStatus(answer.status) and answer.location() != null) return .{ .redirect = answer };
        if (slot) |*known| if (may_use) {
            if (answer.status == 304 and if_none_match != null) {
                if (try known.revalidate(gpa, self.method, &answer)) |response| {
                    answer.deinit(gpa);
                    return .{ .response = self.numbered(response) };
                }
            }
            if (self.method == .GET) known.store(&answer);
        };

        var response: Response = .{
            .status = answer.status,
            .content_type = .parse(answer.headers.last("content-type") orelse ""),
            .content_encoding = answer.content_encoding,
            .was_chunked = answer.was_chunked,
            .content_security_policy = try answer.headers.securityPolicy(gpa),
            .headers = answer.headers,
            .peer = answer.peer,
            .body = answer.body,
            .allocator = gpa,
        };
        const tag = answer.headers.etag();
        @memcpy(response.etag_buf[0..tag.len], tag);
        response.etag_len = tag.len;
        return .{ .response = self.numbered(response) };
    }

    fn numbered(self: *const Chain, response: Response) Response {
        var out = response;
        out.redirects_followed = self.followed;
        return out;
    }

    /// Turns to the next URL, or says why not. Nothing has been looked up or sent for it.
    fn follow(self: *Chain, status: u16, location: []const u8) !void {
        if (self.followed >= self.opts.max_redirects) return error.TooManyRedirects;
        const transition = try redirect.evaluateRedirectTransition(self.arena, &self.url, status, location, self.method, self.opts.block_scheme_downgrade);
        const next = &transition.next_url;
        try self.visited.append(self.arena, self.url);
        for (self.visited.items) |*earlier| {
            if (earlier.sameOrigin(next) and std.mem.eql(u8, earlier.path(), next.path())) return error.RedirectLoop;
        }
        if (self.opts.approve_redirect) |approval| try approval.approve(approval.ctx, &.{
            .status = status,
            .from = &self.url,
            .to = next,
            .method = transition.next_method,
            .cross_origin = transition.cross_origin,
            .followed = self.followed,
        });

        if (transition.strip_authorization) {
            self.authorization = null;
            self.proxy_authorization = null;
        }
        if (transition.strip_cookie) self.send_cookies = false;
        if (self.referer) |referer| self.referer = refererFor(self.arena, referer, next, &self.referer_buf) catch null;
        self.method = transition.next_method;
        if (!transition.keep_body) {
            self.body = "";
            self.content_type = null;
        }
        self.url = next.*;
        self.followed += 1;
    }
};

/// Shortened or left out as `strict-origin-when-cross-origin` asks.
fn refererFor(arena: std.mem.Allocator, referer: []const u8, next: *const ParsedUrl, out: []u8) !?[]const u8 {
    const from: net.url.Url = try .parse(referer);
    const to: net.url.Url = try .parse(try next.canonicalAlloc(arena));
    return net.url.computeReferer(&from, &to, out);
}
