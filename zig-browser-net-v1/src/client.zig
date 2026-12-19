const std = @import("std");
const assert = std.debug.assert;
const policy = @import("policy.zig");
const decode = @import("decode.zig");
const cookies = @import("cookies.zig");

pub const max_url_bytes: usize = 1024;
pub const max_host_bytes: usize = 256;
pub const max_path_bytes: usize = 512;
pub const max_header_bytes_default: usize = 16 * 1024;
pub const max_response_bytes_default: usize = 512 * 1024;
pub const max_redirects_cap: u8 = 10;
pub const max_info_responses: u8 = 8;

pub const Scheme = enum {
    http,
    https,

    pub fn defaultPort(self: Scheme) u16 {
        return switch (self) {
            .http => 80,
            .https => 443,
        };
    }
};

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

pub const ParsedUrl = struct {
    scheme: Scheme = .http,
    host_buf: [max_host_bytes]u8 = @splat(0),
    host_len: usize = 0,
    port: u16 = 80,
    path_buf: [max_path_bytes]u8 = @splat(0),
    path_len: usize = 0,

    pub fn host(self: *const ParsedUrl) []const u8 {
        return self.host_buf[0..self.host_len];
    }

    pub fn path(self: *const ParsedUrl) []const u8 {
        return self.path_buf[0..self.path_len];
    }

    /// Returns only the path component without any `?query` suffix.
    pub fn pathWithoutQuery(self: *const ParsedUrl) []const u8 {
        const p = self.path();
        return if (std.mem.indexOfScalar(u8, p, '?')) |q| p[0..q] else p;
    }

    pub fn isIpv6Literal(self: *const ParsedUrl) bool {
        return std.mem.indexOfScalar(u8, self.host(), ':') != null;
    }

    pub fn parse(raw: []const u8) !ParsedUrl {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        var out: ParsedUrl = .{};
        var rest: []const u8 = undefined;
        if (std.mem.startsWith(u8, s, "https://")) {
            out.scheme = .https;
            out.port = 443;
            rest = s["https://".len..];
        } else if (std.mem.startsWith(u8, s, "http://")) {
            out.scheme = .http;
            out.port = 80;
            rest = s["http://".len..];
        } else {
            return error.UnsupportedScheme;
        }

        // Strip fragment
        if (std.mem.indexOfScalar(u8, rest, '#')) |hash| {
            rest = rest[0..hash];
        }

        // Authority ends at the earliest of '/' or '?'.
        const slash = std.mem.indexOfScalar(u8, rest, '/');
        const qmark = std.mem.indexOfScalar(u8, rest, '?');
        const auth_end: usize = blk: {
            if (slash) |si| {
                if (qmark) |qi| break :blk @min(si, qi);
                break :blk si;
            }
            if (qmark) |qi| break :blk qi;
            break :blk rest.len;
        };

        const authority = rest[0..auth_end];
        if (authority.len == 0) return error.InvalidUrl;

        const tail = rest[auth_end..];
        if (tail.len == 0) {
            out.path_buf[0] = '/';
            out.path_len = 1;
        } else if (tail[0] == '?') {
            // Query with no explicit path -> implicit '/' prefix.
            if (1 + tail.len > max_path_bytes) return error.UrlTooLong;
            out.path_buf[0] = '/';
            @memcpy(out.path_buf[1 .. 1 + tail.len], tail);
            out.path_len = 1 + tail.len;
        } else {
            if (tail.len > max_path_bytes) return error.UrlTooLong;
            @memcpy(out.path_buf[0..tail.len], tail);
            out.path_len = tail.len;
        }

        // Parse host[:port], supporting bracketed IPv6 [::1]:8080
        var h_slice: []const u8 = authority;
        if (authority[0] == '[') {
            const close = std.mem.indexOfScalar(u8, authority, ']') orelse return error.InvalidUrl;
            h_slice = authority[1..close];
            if (close + 1 < authority.len) {
                if (authority[close + 1] != ':') return error.InvalidUrl;
                out.port = std.fmt.parseInt(u16, authority[close + 2 ..], 10) catch return error.InvalidUrl;
            }
        } else if (std.mem.lastIndexOfScalar(u8, authority, ':')) |colon| {
            h_slice = authority[0..colon];
            out.port = std.fmt.parseInt(u16, authority[colon + 1 ..], 10) catch return error.InvalidUrl;
        }

        if (h_slice.len == 0 or h_slice.len > max_host_bytes or out.port == 0) return error.InvalidUrl;
        @memcpy(out.host_buf[0..h_slice.len], h_slice);
        out.host_len = h_slice.len;
        return out;
    }

    pub fn resolveLocation(base: *const ParsedUrl, loc_raw: []const u8) !ParsedUrl {
        const loc = std.mem.trim(u8, loc_raw, " \t\r\n");
        if (loc.len == 0) return error.InvalidRedirectLocation;
        if (std.mem.startsWith(u8, loc, "http://") or std.mem.startsWith(u8, loc, "https://")) {
            return ParsedUrl.parse(loc);
        }
        if (std.mem.startsWith(u8, loc, "//")) {
            var tmp: [max_url_bytes]u8 = undefined;
            const prefix = if (base.scheme == .https) "https:" else "http:";
            if (prefix.len + loc.len > tmp.len) return error.UrlTooLong;
            @memcpy(tmp[0..prefix.len], prefix);
            @memcpy(tmp[prefix.len .. prefix.len + loc.len], loc);
            return ParsedUrl.parse(tmp[0 .. prefix.len + loc.len]);
        }
        var next = base.*;
        const clean = if (std.mem.indexOfScalar(u8, loc, '#')) |h| loc[0..h] else loc;
        if (clean.len == 0) return next;

        // Query-only reference: preserve base path without old query, append new query.
        if (clean[0] == '?') {
            const base_path_only = base.pathWithoutQuery();
            if (base_path_only.len + clean.len > max_path_bytes) return error.UrlTooLong;
            @memcpy(next.path_buf[0..base_path_only.len], base_path_only);
            @memcpy(next.path_buf[base_path_only.len .. base_path_only.len + clean.len], clean);
            next.path_len = base_path_only.len + clean.len;
            return next;
        }

        // Split relative reference into path part and optional ?query part.
        const q_idx = std.mem.indexOfScalar(u8, clean, '?');
        const ref_path = if (q_idx) |qi| clean[0..qi] else clean;
        const ref_query = if (q_idx) |qi| clean[qi..] else "";

        var merged: [max_path_bytes]u8 = undefined;
        var merged_len: usize = 0;

        if (ref_path[0] == '/') {
            if (ref_path.len > merged.len) return error.UrlTooLong;
            @memcpy(merged[0..ref_path.len], ref_path);
            merged_len = ref_path.len;
        } else {
            const base_path_only = base.pathWithoutQuery();
            const dir_end = if (std.mem.lastIndexOfScalar(u8, base_path_only, '/')) |s| s + 1 else 1;
            if (dir_end + ref_path.len > merged.len) return error.UrlTooLong;
            @memcpy(merged[0..dir_end], base_path_only[0..dir_end]);
            @memcpy(merged[dir_end .. dir_end + ref_path.len], ref_path);
            merged_len = dir_end + ref_path.len;
        }

        var norm_buf: [max_path_bytes]u8 = undefined;
        const norm_path = try normalizeDotSegments(merged[0..merged_len], &norm_buf);
        if (norm_path.len + ref_query.len > max_path_bytes) return error.UrlTooLong;
        @memcpy(next.path_buf[0..norm_path.len], norm_path);
        @memcpy(next.path_buf[norm_path.len .. norm_path.len + ref_query.len], ref_query);
        next.path_len = norm_path.len + ref_query.len;
        return next;
    }
};

/// RFC 3986 §5.2.4 dot-segment normalization on a rooted path.
fn normalizeDotSegments(input: []const u8, out: []u8) ![]const u8 {
    var seg_starts: [128]usize = undefined;
    var seg_lens: [128]usize = undefined;
    var seg_count: usize = 0;

    const trailing_slash = input.len > 1 and input[input.len - 1] == '/';
    var it = std.mem.splitScalar(u8, input, '/');
    var last_was_dot = false;
    while (it.next()) |seg| {
        if (seg.len == 0) continue;
        if (std.mem.eql(u8, seg, ".")) {
            last_was_dot = true;
            continue;
        }
        if (std.mem.eql(u8, seg, "..")) {
            if (seg_count > 0) seg_count -= 1;
            last_was_dot = true;
            continue;
        }
        last_was_dot = false;
        if (seg_count >= seg_starts.len) return error.UrlTooLong;
        const offset = @intFromPtr(seg.ptr) - @intFromPtr(input.ptr);
        seg_starts[seg_count] = offset;
        seg_lens[seg_count] = seg.len;
        seg_count += 1;
    }

    var pos: usize = 0;
    if (seg_count == 0) {
        if (out.len < 1) return error.UrlTooLong;
        out[0] = '/';
        return out[0..1];
    }

    var i: usize = 0;
    while (i < seg_count) : (i += 1) {
        const s = input[seg_starts[i] .. seg_starts[i] + seg_lens[i]];
        if (pos + 1 + s.len > out.len) return error.UrlTooLong;
        out[pos] = '/';
        pos += 1;
        @memcpy(out[pos .. pos + s.len], s);
        pos += s.len;
    }
    if (trailing_slash or last_was_dot) {
        if (pos + 1 > out.len) return error.UrlTooLong;
        out[pos] = '/';
        pos += 1;
    }
    return out[0..pos];
}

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
    user_agent: []const u8 = "zig-browser-net/0.1",
    /// Optional explicit wall-clock seconds override for deterministic callers.
    /// When null (default), reads `std.Io.Clock.real.now(io).toSeconds()` per hop.
    now_sec: ?i64 = null,
    tls_ca_bundle: ?*std.crypto.Certificate.Bundle = null,
};

pub const Response = struct {
    status: u16 = 0,
    redirects_followed: u8 = 0,
    final_url: ParsedUrl = .{},
    content_type: decode.ContentType = .{},
    content_encoding: decode.ContentEncoding = .identity,
    was_chunked: bool = false,
    body: []u8 = &.{},
    allocator: std.mem.Allocator,

    pub fn deinit(self: *Response) void {
        if (self.body.len > 0) {
            self.allocator.free(self.body);
            self.body = &.{};
        }
    }
};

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

    var current_url = try ParsedUrl.parse(url_raw);
    var current_method = opts.method;
    var current_body = opts.body;
    var current_ct = opts.content_type;
    const origin_host_init = current_url;

    const start_awake = std.Io.Clock.awake.now(io);
    const deadline_awake = start_awake.addDuration(std.Io.Duration.fromMilliseconds(@intCast(opts.timeout_ms)));

    var redirects: u8 = 0;
    while (true) {
        const now_awake = std.Io.Clock.awake.now(io);
        const rem_dur = now_awake.durationTo(deadline_awake);
        if (rem_dur.nanoseconds <= 0) return error.Timeout;

        const effective_now_sec: i64 = opts.now_sec orelse std.Io.Clock.real.now(io).toSeconds();
        const is_same_site = std.ascii.eqlIgnoreCase(current_url.host(), origin_host_init.host());

        const hop = try fetchSingleHopWithDeadline(
            allocator,
            io,
            &current_url,
            current_method,
            current_body,
            current_ct,
            is_same_site,
            effective_now_sec,
            deadline_awake,
            rem_dur,
            opts,
        );

        if (isRedirectStatus(hop.status) and hop.location_len > 0) {
            if (hop.body.len > 0) allocator.free(hop.body);
            if (redirects >= opts.max_redirects) return error.TooManyRedirects;
            const next_url = try ParsedUrl.resolveLocation(&current_url, hop.location[0..hop.location_len]);

            // RFC 9110 redirect method downgrade rules:
            // 301/302: POST -> GET; 303: non-GET/HEAD -> GET; 307/308: preserve method & body.
            switch (hop.status) {
                301, 302 => {
                    if (current_method == .POST) {
                        current_method = .GET;
                        current_body = "";
                        current_ct = null;
                    }
                },
                303 => {
                    if (current_method != .GET and current_method != .HEAD) {
                        current_method = .GET;
                        current_body = "";
                        current_ct = null;
                    }
                },
                307, 308 => {},
                else => {},
            }

            current_url = next_url;
            redirects += 1;
            continue;
        }

        return .{
            .status = hop.status,
            .redirects_followed = redirects,
            .final_url = current_url,
            .content_type = hop.content_type,
            .content_encoding = hop.content_encoding,
            .was_chunked = hop.was_chunked,
            .body = hop.body,
            .allocator = allocator,
        };
    }
}

const HopResult = struct {
    status: u16 = 0,
    location: [max_url_bytes]u8 = @splat(0),
    location_len: usize = 0,
    content_type: decode.ContentType = .{},
    content_encoding: decode.ContentEncoding = .identity,
    was_chunked: bool = false,
    body: []u8 = &.{},
};

fn isRedirectStatus(status: u16) bool {
    return status == 301 or status == 302 or status == 303 or status == 307 or status == 308;
}

fn fetchSingleHopWithDeadline(
    allocator: std.mem.Allocator,
    io: std.Io,
    target: *const ParsedUrl,
    method: Method,
    req_body: []const u8,
    req_ct: ?[]const u8,
    is_same_site: bool,
    effective_now_sec: i64,
    deadline_awake: std.Io.Timestamp,
    rem_dur: std.Io.Duration,
    opts: RequestOptions,
) !HopResult {
    const Race = union(enum) {
        work: anyerror!HopResult,
        timer: std.Io.Cancelable!void,
    };
    var sel_buf: [2]Race = undefined;
    var sel: std.Io.Select(Race) = .init(io, &sel_buf);
    defer {
        while (sel.cancel()) |elem| {
            switch (elem) {
                .work => |res| {
                    if (res) |hop| {
                        if (hop.body.len > 0) allocator.free(hop.body);
                    } else |_| {}
                },
                .timer => {},
            }
        }
    }

    try sel.concurrent(.work, fetchSingleHop, .{
        allocator,
        io,
        target,
        method,
        req_body,
        req_ct,
        is_same_site,
        effective_now_sec,
        deadline_awake,
        opts,
    });
    try sel.concurrent(.timer, std.Io.sleep, .{ io, rem_dur, .awake });

    return switch (try sel.await()) {
        .work => |res| res,
        .timer => |res| {
            res catch {};
            return error.Timeout;
        },
    };
}

fn dnsLookupWorker(
    hn: std.Io.net.HostName,
    io: std.Io,
    queue: *std.Io.Queue(std.Io.net.HostName.LookupResult),
    port: u16,
    lookup_err: *?anyerror,
) std.Io.Cancelable!void {
    defer queue.close(io);
    hn.lookup(io, queue, .{ .port = port }) catch |err| {
        if (err == error.Canceled) return error.Canceled;
        lookup_err.* = err;
    };
}

fn resolveAndValidateAddress(
    io: std.Io,
    net_policy: policy.Policy,
    host: []const u8,
    port: u16,
) !std.Io.net.IpAddress {
    if (std.Io.net.Ip4Address.parse(host, port)) |v4| {
        const addr: std.Io.net.IpAddress = .{ .ip4 = v4 };
        try policy.checkAddress(net_policy, addr);
        return addr;
    } else |_| {}

    if (std.Io.net.Ip6Address.parse(host, port)) |v6| {
        const addr: std.Io.net.IpAddress = .{ .ip6 = v6 };
        try policy.checkAddress(net_policy, addr);
        return addr;
    } else |_| {}

    // Run DNS lookup concurrently while draining results so >16 records never block the producer.
    const hn = std.Io.net.HostName.init(host) catch return error.InvalidHostName;
    var results_buf: [16]std.Io.net.HostName.LookupResult = undefined;
    var queue: std.Io.Queue(std.Io.net.HostName.LookupResult) = .init(&results_buf);
    var lookup_err: ?anyerror = null;

    var grp: std.Io.Group = .init;
    defer grp.cancel(io);
    try grp.concurrent(io, dnsLookupWorker, .{ hn, io, &queue, port, &lookup_err });

    var chosen: ?std.Io.net.IpAddress = null;
    var policy_err: ?policy.PolicyError = null;
    while (queue.getOne(io)) |item| {
        switch (item) {
            .address => |addr| {
                if (policy_err == null) {
                    policy.checkAddress(net_policy, addr) catch |err| {
                        policy_err = err;
                        queue.close(io);
                        continue;
                    };
                    if (chosen == null) chosen = addr;
                }
            },
            .canonical_name => {},
        }
    } else |err| switch (err) {
        error.Closed => {},
        error.Canceled => return error.Canceled,
    }

    grp.await(io) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
    };

    if (policy_err) |pe| return pe;
    if (lookup_err) |le| return le;
    return chosen orelse error.HostResolutionFailed;
}

fn fetchSingleHop(
    allocator: std.mem.Allocator,
    io: std.Io,
    target: *const ParsedUrl,
    method: Method,
    req_body: []const u8,
    req_ct: ?[]const u8,
    is_same_site: bool,
    effective_now_sec: i64,
    deadline_awake: std.Io.Timestamp,
    opts: RequestOptions,
) !HopResult {
    const addr = try resolveAndValidateAddress(io, opts.policy, target.host(), target.port);
    _ = deadline_awake;
    var stream = try addr.connect(io, .{ .mode = .stream });
    defer stream.close(io);

    var net_rbuf: [std.crypto.tls.Client.min_buffer_len]u8 = undefined;
    var net_wbuf: [std.crypto.tls.Client.min_buffer_len]u8 = undefined;
    var net_reader = stream.reader(io, &net_rbuf);
    var net_writer = stream.writer(io, &net_wbuf);

    if (target.scheme == .https) {
        var owned_bundle: std.crypto.Certificate.Bundle = .empty;
        defer owned_bundle.deinit(allocator);
        const now = std.Io.Clock.real.now(io);
        const ca_ptr: *std.crypto.Certificate.Bundle = if (opts.tls_ca_bundle) |b| b else blk: {
            try owned_bundle.rescan(allocator, io, now);
            break :blk &owned_bundle;
        };
        var ca_lock: std.Io.RwLock = .init;
        var entropy: [std.crypto.tls.Client.Options.entropy_len]u8 = undefined;
        io.random(&entropy);

        var tls_rbuf: [std.crypto.tls.Client.min_buffer_len]u8 = undefined;
        var tls_wbuf: [std.crypto.tls.Client.min_buffer_len]u8 = undefined;
        var tls_client = try std.crypto.tls.Client.init(
            &net_reader.interface,
            &net_writer.interface,
            .{
                .host = .{ .explicit = target.host() },
                .ca = .{ .bundle = .{
                    .gpa = allocator,
                    .io = io,
                    .lock = &ca_lock,
                    .bundle = ca_ptr,
                } },
                .write_buffer = &tls_wbuf,
                .read_buffer = &tls_rbuf,
                .entropy = &entropy,
                .realtime_now = now,
                .allow_truncation_attacks = false,
            },
        );
        return executeHttp1Exchange(
            allocator,
            &tls_client.reader,
            &tls_client.writer,
            &net_writer.interface,
            target,
            method,
            req_body,
            req_ct,
            is_same_site,
            effective_now_sec,
            opts,
        );
    }

    return executeHttp1Exchange(
        allocator,
        &net_reader.interface,
        &net_writer.interface,
        null,
        target,
        method,
        req_body,
        req_ct,
        is_same_site,
        effective_now_sec,
        opts,
    );
}

fn writeHostHeader(writer: *std.Io.Writer, target: *const ParsedUrl) !void {
    const is_v6 = target.isIpv6Literal();
    if (target.port == target.scheme.defaultPort()) {
        if (is_v6) {
            try writer.print("Host: [{s}]\r\n", .{target.host()});
        } else {
            try writer.print("Host: {s}\r\n", .{target.host()});
        }
    } else {
        if (is_v6) {
            try writer.print("Host: [{s}]:{d}\r\n", .{ target.host(), target.port });
        } else {
            try writer.print("Host: {s}:{d}\r\n", .{ target.host(), target.port });
        }
    }
}

fn parseStrictContentLength(existing: ?usize, raw_value: []const u8) !usize {
    var result: ?usize = existing;
    var parts = std.mem.splitScalar(u8, raw_value, ',');
    var saw_any = false;
    while (parts.next()) |part_raw| {
        const part = std.mem.trim(u8, part_raw, " \t");
        if (part.len == 0) return error.InvalidContentLength;
        for (part) |ch| {
            if (!std.ascii.isDigit(ch)) return error.InvalidContentLength;
        }
        const parsed = std.fmt.parseInt(usize, part, 10) catch return error.InvalidContentLength;
        if (result) |prev| {
            if (prev != parsed) return error.InvalidContentLength;
        } else {
            result = parsed;
        }
        saw_any = true;
    }
    if (!saw_any) return error.InvalidContentLength;
    return result.?;
}

fn executeHttp1Exchange(
    allocator: std.mem.Allocator,
    reader: *std.Io.Reader,
    writer: *std.Io.Writer,
    underlying_writer: ?*std.Io.Writer,
    target: *const ParsedUrl,
    method: Method,
    req_body: []const u8,
    req_ct: ?[]const u8,
    is_same_site: bool,
    effective_now_sec: i64,
    opts: RequestOptions,
) !HopResult {
    // Write HTTP/1.1 request line + headers.
    try writer.print("{s} {s} HTTP/1.1\r\n", .{ method.name(), target.path() });
    try writeHostHeader(writer, target);
    try writer.print("User-Agent: {s}\r\n", .{opts.user_agent});
    try writer.writeAll("Accept-Encoding: gzip, deflate\r\n");
    try writer.writeAll("Connection: close\r\n");

    const cookie_path = target.pathWithoutQuery();
    if (opts.cookies) |jar| {
        var cookie_buf: [2048]u8 = undefined;
        const cookie_hdr = jar.buildCookieHeader(
            target.host(),
            cookie_path,
            target.scheme == .https,
            is_same_site,
            method.isSafe(),
            effective_now_sec,
            &cookie_buf,
        );
        if (cookie_hdr.len > 0) {
            try writer.print("Cookie: {s}\r\n", .{cookie_hdr});
        }
    }

    if (req_body.len > 0) {
        if (req_ct) |ct| {
            try writer.print("Content-Type: {s}\r\n", .{ct});
        }
        try writer.print("Content-Length: {d}\r\n", .{req_body.len});
    }
    try writer.writeAll("\r\n");
    if (req_body.len > 0) {
        try writer.writeAll(req_body);
    }
    try writer.flush();
    if (underlying_writer) |uw| try uw.flush();

    var raw_buf: std.ArrayList(u8) = .empty;
    defer raw_buf.deinit(allocator);

    var chunk: [2048]u8 = undefined;
    var hop: HopResult = .{};
    var content_length: ?usize = null;
    var body_start: usize = 0;
    var info_count: u8 = 0;

    // Loop over any 1xx informational response blocks until final response headers arrive.
    while (true) {
        var header_end: ?usize = null;
        while (header_end == null) {
            if (std.mem.indexOf(u8, raw_buf.items, "\r\n\r\n")) |idx| {
                if (idx + 4 > opts.max_header_bytes) return error.ResponseHeadersTooLarge;
                header_end = idx;
                break;
            }
            if (raw_buf.items.len > opts.max_header_bytes) {
                return error.ResponseHeadersTooLarge;
            }
            const n = readSome(reader, &chunk) catch return error.ReadFailed;
            if (n == 0) return error.UnexpectedEof;
            try raw_buf.appendSlice(allocator, chunk[0..n]);
        }

        const hdr_bytes = raw_buf.items[0..header_end.?];
        body_start = header_end.? + 4;

        hop = .{};
        content_length = null;

        var lines = std.mem.splitSequence(u8, hdr_bytes, "\r\n");
        const status_line = lines.next() orelse return error.InvalidHttpResponse;
        hop.status = parseStatusCode(status_line) orelse return error.InvalidHttpResponse;

        if (hop.status >= 100 and hop.status <= 199) {
            if (hop.status == 101) return error.UnsupportedUpgrade;
            info_count += 1;
            if (info_count > max_info_responses) return error.TooManyInformationalResponses;
            const remaining_len = raw_buf.items.len - body_start;
            if (remaining_len > 0) {
                std.mem.copyForwards(u8, raw_buf.items[0..remaining_len], raw_buf.items[body_start..]);
            }
            raw_buf.items.len = remaining_len;
            continue;
        }

        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const k = std.mem.trim(u8, line[0..colon], " \t");
            const v = std.mem.trim(u8, line[colon + 1 ..], " \t");

            if (std.ascii.eqlIgnoreCase(k, "location")) {
                if (v.len > max_url_bytes) return error.UrlTooLong;
                @memcpy(hop.location[0..v.len], v);
                hop.location_len = v.len;
            } else if (std.ascii.eqlIgnoreCase(k, "content-type")) {
                hop.content_type = decode.ContentType.parse(v);
            } else if (std.ascii.eqlIgnoreCase(k, "content-encoding")) {
                hop.content_encoding = decode.ContentEncoding.parse(v);
            } else if (std.ascii.eqlIgnoreCase(k, "transfer-encoding")) {
                if (asciiContainsIgnoreCase(v, "chunked")) {
                    hop.was_chunked = true;
                }
            } else if (std.ascii.eqlIgnoreCase(k, "content-length")) {
                content_length = try parseStrictContentLength(content_length, v);
            } else if (std.ascii.eqlIgnoreCase(k, "set-cookie")) {
                if (opts.cookies) |jar| {
                    _ = jar.storeSetCookie(
                        target.host(),
                        cookie_path,
                        target.scheme == .https,
                        v,
                        effective_now_sec,
                    );
                }
            }
        }
        break;
    }

    if (method == .HEAD or hop.status == 204 or hop.status == 304) {
        return hop;
    }

    // Per RFC 9112 §6.3, Transfer-Encoding: chunked overrides Content-Length.
    const effective_content_length: ?usize = if (hop.was_chunked) null else content_length;

    const wire_cap = opts.max_response_bytes + (if (hop.was_chunked) @as(usize, 16 * 1024) else 0);
    if (effective_content_length) |cl| {
        if (cl > opts.max_response_bytes) return error.ResponseBodyTooLarge;
    }

    var wire_body: std.ArrayList(u8) = .empty;
    defer wire_body.deinit(allocator);
    if (body_start < raw_buf.items.len) {
        const leftover = raw_buf.items[body_start..];
        if (leftover.len > wire_cap) return error.ResponseBodyTooLarge;
        try wire_body.appendSlice(allocator, leftover);
    }

    while (true) {
        if (hop.was_chunked) {
            if (try decode.isChunkedComplete(wire_body.items, opts.max_response_bytes)) break;
        } else if (effective_content_length) |cl| {
            if (wire_body.items.len >= cl) break;
        }

        const n = readSome(reader, &chunk) catch return error.ReadFailed;
        if (n == 0) {
            if (hop.was_chunked) {
                if (!try decode.isChunkedComplete(wire_body.items, opts.max_response_bytes)) {
                    return error.IncompleteResponse;
                }
            } else if (effective_content_length) |cl| {
                if (wire_body.items.len < cl) return error.IncompleteResponse;
            }
            break;
        }
        if (wire_body.items.len + n > wire_cap) return error.ResponseBodyTooLarge;
        try wire_body.appendSlice(allocator, chunk[0..n]);
    }

    const raw_payload = if (effective_content_length) |cl|
        wire_body.items[0..cl]
    else
        wire_body.items;

    // Step 1: Transfer-Encoding: chunked decoding.
    var unchunked_buf: ?[]u8 = null;
    defer if (unchunked_buf) |b| allocator.free(b);

    const transfer_decoded: []const u8 = if (hop.was_chunked) blk: {
        const tmp = try allocator.alloc(u8, opts.max_response_bytes);
        unchunked_buf = tmp;
        break :blk try decode.decodeChunked(raw_payload, opts.max_response_bytes, tmp);
    } else raw_payload;

    // Step 2: Content-Encoding: gzip / deflate bounded decompression (anti-zip-bomb).
    const final_buf = try allocator.alloc(u8, opts.max_response_bytes);
    errdefer allocator.free(final_buf);

    const decoded = try decode.decompressBounded(
        hop.content_encoding,
        transfer_decoded,
        opts.max_response_bytes,
        final_buf,
    );

    if (decoded.len == 0) {
        allocator.free(final_buf);
        hop.body = &.{};
    } else {
        const exact = try allocator.alloc(u8, decoded.len);
        @memcpy(exact, decoded);
        allocator.free(final_buf);
        hop.body = exact;
    }
    return hop;
}

fn readSome(r: *std.Io.Reader, dst: []u8) !usize {
    if (r.bufferedLen() == 0) {
        r.fillMore() catch |err| switch (err) {
            error.EndOfStream => return 0,
            else => return err,
        };
    }
    const avail = r.buffered();
    const n = @min(avail.len, dst.len);
    @memcpy(dst[0..n], avail[0..n]);
    r.toss(n);
    return n;
}

fn parseStatusCode(status_line: []const u8) ?u16 {
    var it = std.mem.tokenizeScalar(u8, status_line, ' ');
    const version = it.next() orelse return null;
    if (!std.mem.startsWith(u8, version, "HTTP/1.")) return null;
    const code_str = it.next() orelse return null;
    const code = std.fmt.parseInt(u16, code_str, 10) catch return null;
    if (code < 100 or code > 599) return null;
    return code;
}

fn asciiContainsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (haystack.len < needle.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) {
            return true;
        }
    }
    return false;
}

// --- Loopback HTTP/1.1 test server ---

const TestServer = struct {
    server: std.Io.net.Server,
    io: std.Io,
    port: u16,
    handler: *const fn (req: []const u8, writer: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void,
    max_requests: usize,
    stop: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    thread: ?std.Thread = null,

    fn start(
        io: std.Io,
        handler: *const fn (req: []const u8, writer: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void,
        max_requests: usize,
    ) !TestServer {
        const bind_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
        const srv = try bind_addr.listen(io, .{ .reuse_address = true });
        return .{
            .server = srv,
            .io = io,
            .port = srv.socket.address.getPort(),
            .handler = handler,
            .max_requests = max_requests,
        };
    }

    fn spawn(self: *TestServer) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    fn finish(self: *TestServer) void {
        self.stop.store(true, .release);
        // Unblock any pending accept() on the server thread before joining.
        const wake_addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(self.port) };
        if (wake_addr.connect(self.io, .{ .mode = .stream })) |s| {
            var stream = s;
            stream.close(self.io);
        } else |_| {}

        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
        self.server.deinit(self.io);
    }

    fn run(self: *TestServer) void {
        var served: usize = 0;
        while (served < self.max_requests and !self.stop.load(.acquire)) : (served += 1) {
            var stream = self.server.accept(self.io) catch return;
            defer stream.close(self.io);
            if (self.stop.load(.acquire)) return;

            var rbuf: [4096]u8 = undefined;
            var wbuf: [16384]u8 = undefined;
            var reader = stream.reader(self.io, &rbuf);
            var writer = stream.writer(self.io, &wbuf);

            var req_bytes: [4096]u8 = undefined;
            var req_len: usize = 0;
            while (req_len < req_bytes.len) {
                const n = readSome(&reader.interface, req_bytes[req_len..]) catch break;
                if (n == 0) break;
                req_len += n;
                if (std.mem.indexOf(u8, req_bytes[0..req_len], "\r\n\r\n") != null) break;
            }
            if (req_len == 0 or self.stop.load(.acquire)) continue;
            self.handler(req_bytes[0..req_len], &writer.interface, &self.stop);
            writer.interface.flush() catch {};
        }
    }
};

fn testHandlerChunkedAndGzip(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    _ = stop_flag;
    if (std.mem.startsWith(u8, req, "GET /chunked ")) {
        w.writeAll(
            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n" ++
                "6\r\n<h1>Hi\r\n5\r\n</h1>\r\n0\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /gzip ")) {
        var gz_buf: [2048]u8 = undefined;
        var gz_w: std.Io.Writer = .fixed(&gz_buf);
        var comp_buf: [std.compress.flate.max_window_len]u8 = undefined;
        var comp = std.compress.flate.Compress.Huffman.init(&gz_w, &comp_buf, .gzip) catch return;
        comp.writer.writeAll("compressed-body-ok") catch return;
        comp.finish() catch return;
        const gz = gz_w.buffered();
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Encoding: gzip\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
            .{gz.len},
        ) catch return;
        w.writeAll(gz) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /bomb ")) {
        var big: [8192]u8 = undefined;
        @memset(&big, 'Z');
        var gz_buf: [2048]u8 = undefined;
        var gz_w: std.Io.Writer = .fixed(&gz_buf);
        var comp_buf: [std.compress.flate.max_window_len]u8 = undefined;
        var comp = std.compress.flate.Compress.Huffman.init(&gz_w, &comp_buf, .gzip) catch return;
        comp.writer.writeAll(&big) catch return;
        comp.finish() catch return;
        const gz = gz_w.buffered();
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n",
            .{gz.len},
        ) catch return;
        w.writeAll(gz) catch {};
    }
}

fn testHandlerRedirectsAndCookies(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    _ = stop_flag;
    if (std.mem.startsWith(u8, req, "POST /login ")) {
        w.writeAll(
            "HTTP/1.1 302 Found\r\nLocation: /welcome\r\n" ++
                "Set-Cookie: sid=xyz789; Path=/; HttpOnly; SameSite=Lax\r\n" ++
                "Set-Cookie: sec_only=secret; Path=/; Secure\r\n" ++
                "Content-Length: 0\r\nConnection: close\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /welcome ")) {
        const has_sid = std.mem.indexOf(u8, req, "Cookie: sid=xyz789") != null;
        const has_sec = std.mem.indexOf(u8, req, "sec_only=") != null;
        const body = if (has_sid and !has_sec) "COOKIE_OK_GET" else "COOKIE_BAD";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "POST /preserve ")) {
        w.writeAll(
            "HTTP/1.1 307 Temporary Redirect\r\nLocation: /preserve-dest\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "POST /preserve-dest ")) {
        const body = "POST_PRESERVED";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /account?tab=profile ")) {
        const ok = std.mem.indexOf(u8, req, "Cookie: acct=yes") != null;
        const body = if (ok) "ACCT_OK" else "ACCT_MISS";
        w.print(
            "HTTP/1.1 200 OK\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ body.len, body },
        ) catch {};
    }
}

fn testHandlerEdgeCases(req: []const u8, w: *std.Io.Writer, stop_flag: *std.atomic.Value(bool)) void {
    if (std.mem.startsWith(u8, req, "GET /truncated ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\nabc") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /early-hints ")) {
        w.writeAll(
            "HTTP/1.1 103 Early Hints\r\nLink: </style.css>; rel=preload\r\n\r\n" ++
                "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /big-header ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nX-Pad: ") catch {};
        var pad: [1400]u8 = undefined;
        @memset(&pad, 'a');
        w.writeAll(&pad) catch {};
        w.writeAll("\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /bad-cl ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: invalid\r\nConnection: close\r\n\r\nhello") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /dup-cl ")) {
        w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Length: 6\r\nConnection: close\r\n\r\nhello") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /chunked-and-cl ")) {
        w.writeAll(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\nConnection: close\r\n\r\n" ++
                "5\r\nhello\r\n0\r\n\r\n",
        ) catch {};
    } else if (std.mem.startsWith(u8, req, "GET /chunked-keepalive ")) {
        w.writeAll(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" ++
                "5\r\nhello\r\n0\r\n\r\n",
        ) catch {};
        w.flush() catch {};
        // Hold the socket open until the test finishes; client must return immediately.
        var spins: usize = 0;
        while (!stop_flag.load(.acquire) and spins < 200) : (spins += 1) {
            std.Io.sleep(std.testing.io, std.Io.Duration.fromMilliseconds(10), .awake) catch break;
        }
    } else if (std.mem.startsWith(u8, req, "GET /long-loc ")) {
        w.writeAll("HTTP/1.1 302 Found\r\nLocation: /") catch {};
        var pad: [max_url_bytes + 64]u8 = undefined;
        @memset(&pad, 'x');
        w.writeAll(&pad) catch {};
        w.writeAll("\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") catch {};
    } else if (std.mem.startsWith(u8, req, "GET /stall ")) {
        var spins: usize = 0;
        while (!stop_flag.load(.acquire) and spins < 200) : (spins += 1) {
            std.Io.sleep(std.testing.io, std.Io.Duration.fromMilliseconds(10), .awake) catch break;
        }
    }
}

test "url parsing handles query without slash ipv6 host brackets and query-only redirects" {
    const u_query = try ParsedUrl.parse("http://127.0.0.1:8080?x=1");
    try std.testing.expectEqualStrings("127.0.0.1", u_query.host());
    try std.testing.expectEqual(@as(u16, 8080), u_query.port);
    try std.testing.expectEqualStrings("/?x=1", u_query.path());
    try std.testing.expectEqualStrings("/", u_query.pathWithoutQuery());

    const base = try ParsedUrl.parse("http://127.0.0.1/catalog/items?page=1");
    const q_redir = try base.resolveLocation("?page=2");
    try std.testing.expectEqualStrings("/catalog/items?page=2", q_redir.path());

    const dot_redir = try base.resolveLocation("../other/./list?sort=asc");
    try std.testing.expectEqualStrings("/other/list?sort=asc", dot_redir.path());

    // IPv6 Host header brackets
    const u_v6_port = try ParsedUrl.parse("http://[::1]:8080/");
    var hbuf: [64]u8 = undefined;
    var hw: std.Io.Writer = .fixed(&hbuf);
    try writeHostHeader(&hw, &u_v6_port);
    try std.testing.expectEqualStrings("Host: [::1]:8080\r\n", hw.buffered());

    const u_v6_def = try ParsedUrl.parse("https://[::1]/");
    var hw2: std.Io.Writer = .fixed(&hbuf);
    try writeHostHeader(&hw2, &u_v6_def);
    try std.testing.expectEqualStrings("Host: [::1]\r\n", hw2.buffered());
}

test "live loopback chunked transfer gzip decompression and zip-bomb rejection" {
    var srv = try TestServer.start(std.testing.io, testHandlerChunkedAndGzip, 3);
    try srv.spawn();
    defer srv.finish();

    var url_buf: [128]u8 = undefined;

    const url1 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/chunked", .{srv.port});
    var r1 = try fetch(std.testing.allocator, std.testing.io, url1, .{});
    defer r1.deinit();
    try std.testing.expectEqual(@as(u16, 200), r1.status);
    try std.testing.expect(r1.was_chunked);
    try std.testing.expectEqual(decode.MediaKind.html, r1.content_type.kind);
    try std.testing.expectEqualStrings("<h1>Hi</h1>", r1.body);

    const url2 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/gzip", .{srv.port});
    var r2 = try fetch(std.testing.allocator, std.testing.io, url2, .{});
    defer r2.deinit();
    try std.testing.expectEqual(@as(u16, 200), r2.status);
    try std.testing.expectEqual(decode.ContentEncoding.gzip, r2.content_encoding);
    try std.testing.expectEqualStrings("compressed-body-ok", r2.body);

    const url3 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/bomb", .{srv.port});
    try std.testing.expectError(
        error.DecompressionOverflow,
        fetch(std.testing.allocator, std.testing.io, url3, .{ .max_response_bytes = 2048 }),
    );
}

test "live loopback redirect method downgrade 307 preservation and cookie query path matching" {
    var srv = try TestServer.start(std.testing.io, testHandlerRedirectsAndCookies, 5);
    try srv.spawn();
    defer srv.finish();

    var jar = cookies.CookieJar.init();
    var url_buf: [128]u8 = undefined;

    const url1 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/login", .{srv.port});
    var r1 = try fetch(std.testing.allocator, std.testing.io, url1, .{
        .method = .POST,
        .body = "user=alice",
        .content_type = "application/x-www-form-urlencoded",
        .cookies = &jar,
    });
    defer r1.deinit();
    try std.testing.expectEqual(@as(u16, 200), r1.status);
    try std.testing.expectEqual(@as(u8, 1), r1.redirects_followed);
    try std.testing.expectEqualStrings("COOKIE_OK_GET", r1.body);

    const url2 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/preserve", .{srv.port});
    var r2 = try fetch(std.testing.allocator, std.testing.io, url2, .{
        .method = .POST,
        .body = "payload=1",
        .cookies = &jar,
    });
    defer r2.deinit();
    try std.testing.expectEqual(@as(u16, 200), r2.status);
    try std.testing.expectEqualStrings("POST_PRESERVED", r2.body);

    // Cookie with Path=/account must match /account?tab=profile
    var jar2 = cookies.CookieJar.init();
    try std.testing.expect(jar2.storeSetCookie("127.0.0.1", "/", false, "acct=yes; Path=/account", 0));
    const url3 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/account?tab=profile", .{srv.port});
    var r3 = try fetch(std.testing.allocator, std.testing.io, url3, .{ .cookies = &jar2 });
    defer r3.deinit();
    try std.testing.expectEqualStrings("ACCT_OK", r3.body);
}

test "live loopback framing edge cases 1xx early hints headers cap chunked keepalive and timeout" {
    var srv = try TestServer.start(std.testing.io, testHandlerEdgeCases, 10);
    try srv.spawn();
    defer srv.finish();

    var url_buf: [128]u8 = undefined;

    // 1. Truncated Content-Length body -> IncompleteResponse
    const u_trunc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/truncated", .{srv.port});
    try std.testing.expectError(error.IncompleteResponse, fetch(std.testing.allocator, std.testing.io, u_trunc, .{}));

    // 2. 103 Early Hints followed by 200 OK
    const u_103 = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/early-hints", .{srv.port});
    var r_103 = try fetch(std.testing.allocator, std.testing.io, u_103, .{});
    defer r_103.deinit();
    try std.testing.expectEqual(@as(u16, 200), r_103.status);
    try std.testing.expectEqualStrings("OK", r_103.body);

    // 3. Completed header block exceeding max_header_bytes in one read
    const u_big = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/big-header", .{srv.port});
    try std.testing.expectError(
        error.ResponseHeadersTooLarge,
        fetch(std.testing.allocator, std.testing.io, u_big, .{ .max_header_bytes = 1024 }),
    );

    // 4. Invalid and conflicting Content-Length headers
    const u_bad_cl = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/bad-cl", .{srv.port});
    try std.testing.expectError(error.InvalidContentLength, fetch(std.testing.allocator, std.testing.io, u_bad_cl, .{}));

    const u_dup_cl = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/dup-cl", .{srv.port});
    try std.testing.expectError(error.InvalidContentLength, fetch(std.testing.allocator, std.testing.io, u_dup_cl, .{}));

    // 5. Transfer-Encoding: chunked overrides Content-Length
    const u_cc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/chunked-and-cl", .{srv.port});
    var r_cc = try fetch(std.testing.allocator, std.testing.io, u_cc, .{});
    defer r_cc.deinit();
    try std.testing.expectEqualStrings("hello", r_cc.body);

    // 6. Overlong Location header -> UrlTooLong
    const u_loc = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/long-loc", .{srv.port});
    try std.testing.expectError(error.UrlTooLong, fetch(std.testing.allocator, std.testing.io, u_loc, .{}));

    // 7. Chunked response completes immediately without waiting for peer socket close
    const u_ka = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/chunked-keepalive", .{srv.port});
    var r_ka = try fetch(std.testing.allocator, std.testing.io, u_ka, .{ .timeout_ms = 500 });
    defer r_ka.deinit();
    try std.testing.expectEqualStrings("hello", r_ka.body);

    // 8. Stalled peer triggers configured timeout_ms cleanly
    const u_stall = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/stall", .{srv.port});
    try std.testing.expectError(
        error.Timeout,
        fetch(std.testing.allocator, std.testing.io, u_stall, .{ .timeout_ms = 100 }),
    );
    // Note: srv configured for 10 requests, only 9 sent -> tests early finish() without hanging!
}

test "network policy blocks public ip by default and blocks ssrf ips in public_web mode" {
    try std.testing.expectError(
        error.NonLoopbackBlocked,
        fetch(std.testing.allocator, std.testing.io, "https://93.184.216.34/", .{}),
    );
    try std.testing.expectError(
        error.PrivateIpBlocked,
        fetch(std.testing.allocator, std.testing.io, "http://169.254.169.254/latest/meta-data/", .{ .policy = .public_web }),
    );
    try std.testing.expectError(
        error.PrivateIpBlocked,
        fetch(std.testing.allocator, std.testing.io, "http://127.0.0.1:8080/", .{ .policy = .public_web }),
    );
}
