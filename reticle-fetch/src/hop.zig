//! One request and its answer, over the transport of sluice. It looks up the
//! name, connects, speaks TLS and HTTP/1.1 and removes content codings. What a
//! request may reach, say and take in is decided here.

const std = @import("std");
const sluice = @import("sluice");
const net = @import("net");
const dialing = @import("dialing.zig");
const headers_mod = @import("headers.zig");
const request_mod = @import("request.zig");
const request_url = @import("request_url.zig");
const Network = @import("network.zig").Network;

const WireHeader = std.meta.Elem(@FieldType(sluice.FetchOptions, "headers"));
const Header = headers_mod.Header;
const HeaderBlock = headers_mod.HeaderBlock;
const RequestOptions = request_mod.RequestOptions;
const ContentEncoding = request_mod.ContentEncoding;
const ParsedUrl = request_url.ParsedUrl;

/// What changes from one hop to the next.
pub const Hop = struct {
    url: *const ParsedUrl,
    method: request_mod.Method,
    body: []const u8,
    content_type: ?[]const u8,
    referer: ?[]const u8,
    authorization: ?[]const u8,
    proxy_authorization: ?[]const u8,
    if_none_match: ?[]const u8,
    /// Whether the cookie jar and the caller's own credentials take part.
    send_cookies: bool,
    is_same_site: bool,
    now_sec: i64,
    deadline: std.Io.Timestamp,
};

pub const Answer = struct {
    status: u16,
    headers: HeaderBlock,
    content_encoding: ContentEncoding,
    was_chunked: bool,
    peer: ?std.Io.net.IpAddress,
    body: []u8,

    pub fn deinit(self: *Answer, gpa: std.mem.Allocator) void {
        self.headers.deinit(gpa);
        gpa.free(self.body);
    }

    pub fn location(self: *const Answer) ?[]const u8 {
        const value = self.headers.last("location") orelse return null;
        return if (value.len == 0) null else value;
    }
};

/// The codings that a request offers. Browsers offer `br` over TLS only,
/// because old proxies damage it.
pub fn acceptEncoding(scheme: request_url.Scheme) []const u8 {
    return switch (scheme) {
        .http => "gzip, deflate",
        .https => "gzip, deflate, br",
    };
}

pub fn run(gpa: std.mem.Allocator, io: std.Io, network: *Network, hop: *const Hop, opts: *const RequestOptions) !Answer {
    var url_buf: [request_url.max_url_bytes]u8 = undefined;
    const url = hop.url.formatCanonicalUrl(&url_buf) catch return error.UrlTooLong;

    const cookie = try cookiesFor(gpa, url, hop, opts);
    defer gpa.free(cookie);
    var headers: std.ArrayList(WireHeader) = .empty;
    defer headers.deinit(gpa);
    try collectHeaders(gpa, hop, opts, cookie, &headers);

    const roots = if (hop.url.scheme == .https) try network.trustedRoots(io) else null;
    const left = std.Io.Clock.awake.now(io).durationTo(hop.deadline).nanoseconds;
    if (left <= 0) return error.Timeout;

    const head_buf = try gpa.alloc(u8, request_mod.max_header_bytes_cap);
    defer gpa.free(head_buf);
    var receiver: Receiver = .{ .gpa = gpa, .opts = opts, .head_text = head_buf, .body = .init(gpa) };
    defer receiver.body.deinit();
    const max_body_bytes = if (opts.body_target) |target| @max(target.max_bytes, opts.max_response_bytes) else opts.max_response_bytes;
    const reply = sluice.fetch(dialing.over(io), gpa, url, .{
        .method = switch (hop.method) {
            inline else => |method| @field(@FieldType(sluice.FetchOptions, "method"), @tagName(method)),
        },
        .headers = headers.items,
        .body = hop.body,
        .response_sink = .{ .ctx = &receiver, .selectWriter = Receiver.begin },
        .max_body_bytes = max_body_bytes,
        .content_decoding = .{
            .max_output_bytes = max_body_bytes,
            .max_expansion = opts.max_decompression_ratio,
            .expansion_floor_bytes = 4096,
            .trailing_data = .ignore,
        },
        // Not read for `http`.
        .trust = if (roots) |shared| .{ .roots = shared } else .system,
        .ssrf_policy = switch (opts.policy) {
            .loopback_only => .{ .allow_loopback = true },
            .public_web => .{},
            // `checkAddress` decides.
            .not_loopback, .any => .{ .allow_loopback = true, .allow_rfc1918 = true },
        },
        .address_check = .{ .ctx = @constCast(&opts.policy), .check = checkAddress },
        .head_repair = .{ .ctx = &receiver, .repair = Receiver.repair },
        // Sluice bypasses the connection pool for every request in discard mode.
        .surplus = .discard,
        .early_success = .finish_upload,
        .connections = &network.connections,
        .connect_timeout_ms = opts.connect_timeout_ms,
        .read_timeout_ms = opts.idle_timeout_ms,
        // Rounded up, because zero would mean no limit.
        .total_timeout_ms = @intCast(@divFloor(left - 1, std.time.ns_per_ms) + 1),
    }, head_buf);

    // They count even when the body fails.
    if (receiver.head) |*head| try storeCookies(url, hop, opts, head);
    const response = reply catch |err| return translate(err, &receiver);

    var block: HeaderBlock = try .copy(gpa, head_buf[0..response.parsed.body_offset], response.parsed.headers[0..response.parsed.header_count]);
    errdefer block.deinit(gpa);
    return .{
        .status = response.status,
        .headers = block,
        .content_encoding = if (response.decoded) |decoded| encodingOf(decoded.codings.slice()) else .identity,
        .was_chunked = response.parsed.chunked,
        .peer = response.peer,
        .body = try receiver.body.toOwnedSlice(),
    };
}

/// The caller frees it.
fn cookiesFor(gpa: std.mem.Allocator, url: []const u8, hop: *const Hop, opts: *const RequestOptions) ![]u8 {
    if (!hop.send_cookies) return &.{};
    const jar = opts.cookies orelse return &.{};
    return jar.cookieHeaderAlloc(gpa, url, hop.now_sec, .{
        .is_same_site = hop.is_same_site,
        .is_top_level_navigation = true,
        .is_safe_method = hop.method.isSafe(),
    });
}

fn collectHeaders(gpa: std.mem.Allocator, hop: *const Hop, opts: *const RequestOptions, cookie: []const u8, out: *std.ArrayList(WireHeader)) !void {
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "User-Agent", opts.user_agent },
        .{ "Accept-Encoding", acceptEncoding(hop.url.scheme) },
        .{ "Accept-Language", opts.accept_language },
        .{ "Origin", opts.origin_header },
        .{ "Referer", hop.referer },
        .{ "Authorization", hop.authorization },
        .{ "Proxy-Authorization", hop.proxy_authorization },
        .{ "If-None-Match", hop.if_none_match },
        .{ "Cookie", cookie },
        .{ "Content-Type", if (hop.body.len == 0) null else hop.content_type },
    }) |pair| {
        const value = pair[1] orelse continue;
        if (value.len == 0 or named(opts.headers, pair[0])) continue;
        if (!headers_mod.isValue(value)) return error.InvalidHeaderValue;
        try out.append(gpa, .{ .name = pair[0], .value = value });
    }
    for (opts.headers) |header| {
        if (!headers_mod.isOwn(header)) return error.InvalidHeaderValue;
        if (!hop.send_cookies and isCredential(header.name)) continue;
        try out.append(gpa, .{ .name = header.name, .value = header.value });
    }
}

fn named(headers: []const Header, name: []const u8) bool {
    for (headers) |header| if (std.ascii.eqlIgnoreCase(header.name, name)) return true;
    return false;
}

fn isCredential(name: []const u8) bool {
    for ([_][]const u8{ "authorization", "proxy-authorization", "cookie" }) |secret| {
        if (std.ascii.eqlIgnoreCase(name, secret)) return true;
    }
    return false;
}

fn storeCookies(url: []const u8, hop: *const Hop, opts: *const RequestOptions, head: *const sluice.ParsedResponse) !void {
    const jar = opts.cookies orelse return;
    for (head.headers[0..head.header_count]) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "set-cookie")) continue;
        _ = try jar.setCookie(url, header.value, hop.now_sec, true);
    }
}

/// One bad address among several refuses the name.
fn checkAddress(ctx: ?*anyopaque, address: std.Io.net.IpAddress) anyerror!void {
    const policy: *const net.policy.Policy = @ptrCast(@alignCast(ctx.?));
    return net.policy.checkAddress(policy.*, address);
}

fn encodingOf(codings: []const sluice.content_coding.Coding) ContentEncoding {
    if (codings.len > 1) return .several;
    if (codings.len == 0) return .identity;
    return switch (codings[0]) {
        inline else => |coding| @field(ContentEncoding, @tagName(coding)),
    };
}

/// Judges the head of the answer before any of its body is taken in.
const Receiver = struct {
    gpa: std.mem.Allocator,
    opts: *const RequestOptions,
    head_text: []const u8,
    body: std.Io.Writer.Allocating,
    /// In front of `body` when a target raises the limit of the transport.
    limited: Limited = undefined,
    is_elsewhere: bool = false,
    head: ?sluice.ParsedResponse = null,
    decodes: bool = false,
    repair_error: ?anyerror = null,

    /// Sluice offers only a complete, refused head. It reparses the shorter
    /// head itself and spends the connection, even for an interim response.
    fn repair(ctx: ?*anyopaque, refused: sluice.ResponseParseError, head: []u8) ?usize {
        if (refused != error.DuplicateContentLength and refused != error.AmbiguousFraming) return null;
        const self: *Receiver = @ptrCast(@alignCast(ctx.?));
        return shortenHead(head, self.opts) catch |err| {
            self.repair_error = err;
            return null;
        };
    }

    fn begin(ctx: *anyopaque, head: *const sluice.ResponseHead) anyerror!*std.Io.Writer {
        const self: *Receiver = @ptrCast(@alignCast(ctx));
        const parsed = &head.parsed;
        if (parsed.body_offset > self.opts.max_header_bytes) return error.ResponseHeadersTooLarge;
        if (parsed.header_count > self.opts.max_header_count) return error.TooManyHeaders;
        if (head.status == 101) return error.UnsupportedUpgrade;
        for (parsed.headers[0..parsed.header_count]) |header| {
            if (std.ascii.eqlIgnoreCase(header.name, "location") and header.value.len > request_url.max_url_bytes) return error.UrlTooLong;
        }
        self.head = parsed.*;
        self.decodes = head.decodes != null;
        if (head.isBodyless()) return &self.body.writer;
        // Part of an encoded body cannot be decoded, so it is passed on as it is.
        if (!self.decodes and head.status != 206) for (parsed.headers[0..parsed.header_count]) |header| {
            if (!std.ascii.eqlIgnoreCase(header.name, "content-encoding")) continue;
            var codings: sluice.content_coding.Codings = .{};
            try codings.add(header.value);
        };
        const target = self.opts.body_target orelse return &self.body.writer;
        var block: HeaderBlock = try .copy(self.gpa, self.head_text[0..parsed.body_offset], parsed.headers[0..parsed.header_count]);
        defer block.deinit(self.gpa);
        if (try target.choose(target.ctx, head.status, &block)) |writer| {
            self.is_elsewhere = true;
            return writer;
        }
        self.limited = .{ .out = &self.body.writer, .left = self.opts.max_response_bytes };
        return &self.limited.writer;
    }
};

/// Check the original field count and lengths before deleting anything.
/// The first Content-Length has already passed the strict decimal parser.
fn shortenHead(head: []u8, opts: *const RequestOptions) !?usize {
    if (head.len > opts.max_header_bytes) return error.ResponseHeadersTooLarge;
    var lines = std.mem.splitSequence(u8, head, "\r\n");
    const status = lines.first();
    var count: usize = 0;
    var length: ?[]const u8 = null;
    var chunked = false;
    while (lines.next()) |line| {
        if (line.len == 0) break;
        count += 1;
        if (count > @min(opts.max_header_count, sluice.response_headers_max)) return error.TooManyHeaders;
        const name, const raw = std.mem.cutScalar(u8, line, ':') orelse return null;
        const value = std.mem.trim(u8, raw, " \t");
        if (std.ascii.eqlIgnoreCase(name, "Content-Length")) {
            if (length) |first| if (!std.mem.eql(u8, first, value)) return null;
            length = value;
        } else if (std.ascii.eqlIgnoreCase(name, "Transfer-Encoding")) {
            if (chunked or !std.ascii.eqlIgnoreCase(value, "chunked")) return null;
            chunked = true;
        }
    }
    if (length == null) return null;
    if (chunked and opts.strict_framing) return error.ConflictingFraming;

    // Keep only the first length, or none when chunked. Copy whole lines
    // including their CRLF, leaving the final empty line in place.
    var keep_length = !chunked;
    var written = status.len + 2;
    var rest = head[written..];
    while (std.mem.indexOf(u8, rest, "\r\n")) |end| {
        const line = rest[0 .. end + 2];
        rest = rest[line.len..];
        if (std.ascii.startsWithIgnoreCase(line, "Content-Length:")) {
            if (!keep_length) continue;
            keep_length = false;
        }
        std.mem.copyForwards(u8, head[written..][0..line.len], line);
        written += line.len;
    }
    return if (written < head.len) written else null;
}

/// Passes on so many bytes and fails when more come.
const Limited = struct {
    out: *std.Io.Writer,
    left: usize,
    is_full: bool = false,
    writer: std.Io.Writer = .{ .buffer = &.{}, .vtable = &.{ .drain = drain } },

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *Limited = @fieldParentPtr("writer", w);
        const size = std.Io.Writer.countSplat(data, splat);
        if (size > self.left) {
            self.is_full = true;
            return error.WriteFailed;
        }
        for (data[0 .. data.len - 1]) |piece| try self.out.writeAll(piece);
        for (0..splat) |_| try self.out.writeAll(data[data.len - 1]);
        self.left -= size;
        return size;
    }
};

/// Says what failed in this package's words, so that callers need not know the
/// transport. An error without a word here is passed on.
fn translate(err: anyerror, receiver: *const Receiver) anyerror {
    return switch (err) {
        error.TotalTimeout, error.ConnectTimeout, error.ReadTimeout, error.WriteTimeout => error.Timeout,
        error.HeadersTooLarge => error.ResponseHeadersTooLarge,
        error.PayloadTooLarge => if (receiver.decodes) error.DecompressionOverflow else error.ResponseBodyTooLarge,
        error.ContentExpansionTooLarge => error.DecompressionRatioExceeded,
        error.ContentTruncated,
        error.ContentCorrupt,
        error.ContentChecksumMismatch,
        error.ContentTrailingData,
        error.ContentWindowTooLarge,
        => error.DecompressionFailed,
        error.TooManyContentEncodings => error.UnsupportedContentEncoding,
        error.Incomplete, error.TlsConnectionTruncated => if (receiver.head != null) error.IncompleteResponse else error.UnexpectedEof,
        error.DuplicateContentLength => receiver.repair_error orelse error.InvalidContentLength,
        error.AmbiguousFraming => receiver.repair_error orelse error.InvalidTransferEncoding,
        error.InvalidHeader, error.ObsoleteLineFolding => error.InvalidHeaderName,
        error.InvalidStatusLine, error.InvalidStatusCode => error.InvalidHttpResponse,
        error.MalformedChunked, error.ChunkLineTooLong, error.LineTooLong, error.TrailersTooLarge => error.InvalidChunkedEncoding,
        error.SsrfBlocked => error.PrivateIpBlocked,
        // In memory nothing else can stop the writer of the body.
        error.WriteFailed => if (receiver.head == null or receiver.is_elsewhere)
            err
        else if (receiver.opts.body_target != null and receiver.limited.is_full)
            if (receiver.decodes) error.DecompressionOverflow else error.ResponseBodyTooLarge
        else
            error.OutOfMemory,
        else => err,
    };
}
