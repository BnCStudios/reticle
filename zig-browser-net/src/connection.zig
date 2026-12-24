const std = @import("std");
const policy = @import("policy.zig");
const decode = @import("decode.zig");
const cache_mod = @import("cache.zig");
const request_url = @import("request_url.zig");
const request = @import("request.zig");
const http1_exchange = @import("http1_exchange.zig");

const max_url_bytes = request_url.max_url_bytes;
const ParsedUrl = request_url.ParsedUrl;
const Method = request.Method;
const RequestOptions = request.RequestOptions;
const executeHttp1Exchange = http1_exchange.executeHttp1Exchange;

pub const HopResult = struct {
    status: u16 = 0,
    location: [max_url_bytes]u8 = @splat(0),
    location_len: usize = 0,
    has_content_type: bool = false,
    content_type: decode.ContentType = .{},
    content_encoding: decode.ContentEncoding = .identity,
    was_chunked: bool = false,
    has_cache_control: bool = false,
    cache_control: cache_mod.CacheControl = .{},
    etag: [cache_mod.max_etag_bytes]u8 = @splat(0),
    etag_len: usize = 0,
    has_vary: bool = false,
    vary: [cache_mod.max_vary_header_bytes]u8 = @splat(0),
    vary_len: usize = 0,
    content_security_policy: ?[]u8 = null,
    body: []u8 = &.{},

    pub fn deinit(self: HopResult, allocator: std.mem.Allocator) void {
        if (self.content_security_policy) |csp| allocator.free(csp);
        if (self.body.len > 0) allocator.free(self.body);
    }
};

pub fn fetchSingleHopWithDeadline(
    allocator: std.mem.Allocator,
    io: std.Io,
    target: *const ParsedUrl,
    method: Method,
    req_body: []const u8,
    req_ct: ?[]const u8,
    referer: ?[]const u8,
    authorization: ?[]const u8,
    proxy_authorization: ?[]const u8,
    send_cookies: bool,
    if_none_match: ?[]const u8,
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
                    if (res) |hop| hop.deinit(allocator) else |_| {}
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
        referer,
        authorization,
        proxy_authorization,
        send_cookies,
        if_none_match,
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
    referer: ?[]const u8,
    authorization: ?[]const u8,
    proxy_authorization: ?[]const u8,
    send_cookies: bool,
    if_none_match: ?[]const u8,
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
            referer,
            authorization,
            proxy_authorization,
            send_cookies,
            if_none_match,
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
        referer,
        authorization,
        proxy_authorization,
        send_cookies,
        if_none_match,
        is_same_site,
        effective_now_sec,
        opts,
    );
}
