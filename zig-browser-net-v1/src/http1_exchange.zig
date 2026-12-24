const std = @import("std");
const decode = @import("decode.zig");
const request_url = @import("request_url.zig");
const request = @import("request.zig");
const connection = @import("connection.zig");

const max_url_bytes = request_url.max_url_bytes;
const ParsedUrl = request_url.ParsedUrl;
const Method = request.Method;
const RequestOptions = request.RequestOptions;
const HopResult = connection.HopResult;

pub const max_info_responses: u8 = 8;

pub fn writeHostHeader(writer: *std.Io.Writer, target: *const ParsedUrl) !void {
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

fn appendVaryHeader(hop: *HopResult, v: []const u8) void {
    hop.has_vary = true;
    if (v.len == 0) return;
    if (hop.vary_len == 0) {
        const n = @min(v.len, hop.vary.len);
        @memcpy(hop.vary[0..n], v[0..n]);
        hop.vary_len = n;
        return;
    }
    if (hop.vary_len + 2 + v.len <= hop.vary.len) {
        hop.vary[hop.vary_len] = ',';
        hop.vary[hop.vary_len + 1] = ' ';
        @memcpy(hop.vary[hop.vary_len + 2 .. hop.vary_len + 2 + v.len], v);
        hop.vary_len += 2 + v.len;
    }
}

fn appendSecurityPolicy(allocator: std.mem.Allocator, hop: *HopResult, v: []const u8) !void {
    if (v.len == 0) return;
    const earlier = hop.content_security_policy orelse {
        hop.content_security_policy = try allocator.dupe(u8, v);
        return;
    };
    hop.content_security_policy = try std.mem.concat(allocator, u8, &.{ earlier, ", ", v });
    allocator.free(earlier);
}

pub fn executeHttp1Exchange(
    allocator: std.mem.Allocator,
    reader: *std.Io.Reader,
    writer: *std.Io.Writer,
    underlying_writer: ?*std.Io.Writer,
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
    opts: RequestOptions,
) !HopResult {
    // Write HTTP/1.1 request line + headers.
    try writer.print("{s} {s} HTTP/1.1\r\n", .{ method.name(), target.path() });
    try writeHostHeader(writer, target);
    try writer.print("User-Agent: {s}\r\n", .{opts.user_agent});
    try writer.writeAll("Accept-Encoding: gzip, deflate\r\n");
    if (opts.accept_language) |al| {
        if (al.len > 0) try writer.print("Accept-Language: {s}\r\n", .{al});
    }
    if (opts.origin_header) |oh| {
        if (oh.len > 0) try writer.print("Origin: {s}\r\n", .{oh});
    }
    if (referer) |ref_val| {
        if (ref_val.len > 0) try writer.print("Referer: {s}\r\n", .{ref_val});
    }
    if (authorization) |auth_val| {
        if (auth_val.len > 0) try writer.print("Authorization: {s}\r\n", .{auth_val});
    }
    if (proxy_authorization) |pauth_val| {
        if (pauth_val.len > 0) try writer.print("Proxy-Authorization: {s}\r\n", .{pauth_val});
    }
    if (if_none_match) |etag_val| {
        if (etag_val.len > 0) try writer.print("If-None-Match: {s}\r\n", .{etag_val});
    }
    try writer.writeAll("Connection: close\r\n");

    const cookie_path = target.pathWithoutQuery();
    if (send_cookies) {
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
    errdefer if (hop.content_security_policy) |csp| allocator.free(csp);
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

        var header_count: usize = 0;
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            header_count += 1;
            if (header_count > opts.max_header_count) return error.TooManyHeaders;
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.InvalidHeaderName;
            const k = line[0..colon];
            if (k.len == 0 or k[0] == ' ' or k[0] == '\t' or k[k.len - 1] == ' ' or k[k.len - 1] == '\t') {
                return error.InvalidHeaderName;
            }
            const v = std.mem.trim(u8, line[colon + 1 ..], " \t");

            if (std.ascii.eqlIgnoreCase(k, "location")) {
                if (v.len > max_url_bytes) return error.UrlTooLong;
                @memcpy(hop.location[0..v.len], v);
                hop.location_len = v.len;
            } else if (std.ascii.eqlIgnoreCase(k, "content-type")) {
                hop.has_content_type = true;
                hop.content_type = decode.ContentType.parse(v);
            } else if (std.ascii.eqlIgnoreCase(k, "content-encoding")) {
                hop.content_encoding = decode.ContentEncoding.parse(v);
            } else if (std.ascii.eqlIgnoreCase(k, "transfer-encoding")) {
                if (asciiContainsIgnoreCase(v, "chunked")) {
                    hop.was_chunked = true;
                }
            } else if (std.ascii.eqlIgnoreCase(k, "content-length")) {
                content_length = try parseStrictContentLength(content_length, v);
            } else if (std.ascii.eqlIgnoreCase(k, "cache-control")) {
                hop.has_cache_control = true;
                hop.cache_control.merge(v);
            } else if (std.ascii.eqlIgnoreCase(k, "etag")) {
                if (v.len > 0 and v.len <= hop.etag.len) {
                    @memcpy(hop.etag[0..v.len], v);
                    hop.etag_len = v.len;
                }
            } else if (std.ascii.eqlIgnoreCase(k, "vary")) {
                appendVaryHeader(&hop, v);
            } else if (std.ascii.eqlIgnoreCase(k, "content-security-policy")) {
                try appendSecurityPolicy(allocator, &hop, v);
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

    if (opts.strict_framing and hop.was_chunked and content_length != null) {
        return error.ConflictingFraming;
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

    const decoded = try decode.decompressBoundedWithRatio(
        hop.content_encoding,
        transfer_decoded,
        opts.max_response_bytes,
        opts.max_decompression_ratio,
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

pub fn readSome(r: *std.Io.Reader, dst: []u8) !usize {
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
